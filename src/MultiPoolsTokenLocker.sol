// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20}          from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20}       from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title  MultiPoolsTokenLocker
 * @notice Vesting vault for any ERC-20 token — cliff, linear weekly, monthly, or quarterly.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsTokenLocker is ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct LockSchedule {
        address token;
        address beneficiary;
        uint256 totalAmount;
        uint256 startTime;
        uint256 duration;
        uint256 unlockInterval;
        uint256 released;
        bool    active;
    }

    uint256 public nextLockId = 1;
    mapping(uint256 => LockSchedule)    public locks;
    mapping(address => uint256[])       private _locksByBeneficiary;
    mapping(address => uint256[])       private _locksByToken;

    error ZeroAmount();
    error ZeroAddress();
    error ZeroDuration();
    error BadInterval();
    error NotBeneficiary();
    error LockNotActive();
    error NothingReleasable();

    event LockCreated(
        uint256 indexed lockId,
        address indexed token,
        address indexed beneficiary,
        uint256 totalAmount,
        uint256 startTime,
        uint256 duration,
        uint256 unlockInterval
    );

    event Released(
        uint256 indexed lockId,
        address indexed token,
        address indexed beneficiary,
        uint256 amount,
        uint256 totalReleased
    );

    function createLock(
        address token,
        address beneficiary,
        uint256 amount,
        uint256 duration,
        uint256 unlockInterval
    ) external nonReentrant returns (uint256 lockId) {
        if (amount          == 0)          revert ZeroAmount();
        if (token           == address(0)) revert ZeroAddress();
        if (beneficiary     == address(0)) revert ZeroAddress();
        if (duration        == 0)          revert ZeroDuration();
        if (unlockInterval > duration) revert BadInterval();

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        lockId = nextLockId++;
        locks[lockId] = LockSchedule({
            token:          token,
            beneficiary:    beneficiary,
            totalAmount:    amount,
            startTime:      block.timestamp,
            duration:       duration,
            unlockInterval: unlockInterval,
            released:       0,
            active:         true
        });

        _locksByBeneficiary[beneficiary].push(lockId);
        _locksByToken[token].push(lockId);

        emit LockCreated(lockId, token, beneficiary, amount, block.timestamp, duration, unlockInterval);
    }

    function vestedAt(uint256 lockId, uint256 timestamp) public view returns (uint256) {
        LockSchedule storage s = locks[lockId];
        if (!s.active || timestamp < s.startTime) return 0;

        uint256 elapsed = timestamp - s.startTime;
        if (s.unlockInterval == 0) {
            return elapsed >= s.duration ? s.totalAmount : 0;
        } else {
            uint256 intervals      = elapsed / s.unlockInterval;
            uint256 totalIntervals = s.duration / s.unlockInterval;
            if (intervals > totalIntervals) intervals = totalIntervals;
            return s.totalAmount * intervals / totalIntervals;
        }
    }

    function releasable(uint256 lockId) public view returns (uint256) {
        LockSchedule storage s = locks[lockId];
        if (!s.active) return 0;
        uint256 vested = vestedAt(lockId, block.timestamp);
        return vested > s.released ? vested - s.released : 0;
    }

    function release(uint256 lockId) external nonReentrant {
        LockSchedule storage s = locks[lockId];
        if (!s.active)                   revert LockNotActive();
        if (msg.sender != s.beneficiary) revert NotBeneficiary();

        uint256 amount = releasable(lockId);
        if (amount == 0) revert NothingReleasable();

        s.released += amount;
        if (s.released >= s.totalAmount) s.active = false;

        IERC20(s.token).safeTransfer(s.beneficiary, amount);
        emit Released(lockId, s.token, s.beneficiary, amount, s.released);
    }

    function locksByBeneficiary(address beneficiary) external view returns (uint256[] memory) {
        return _locksByBeneficiary[beneficiary];
    }

    function locksByToken(address token) external view returns (uint256[] memory) {
        return _locksByToken[token];
    }

    function getLocks(uint256[] calldata ids) external view returns (LockSchedule[] memory out) {
        out = new LockSchedule[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            out[i] = locks[ids[i]];
        }
    }

    function getLocksForBeneficiary(address beneficiary) external view returns (LockSchedule[] memory out) {
        uint256[] storage ids = _locksByBeneficiary[beneficiary];
        out = new LockSchedule[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            out[i] = locks[ids[i]];
        }
    }
}
