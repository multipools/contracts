// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title  RewardsDistributor
 * @notice Distributes ETH swap fee rewards to token holders proportionally (Synthetix-style).
 * @custom:url https://multipools.trade
 */
contract RewardsDistributor {

    mapping(address token => uint256)                            public rewardsPerTokenStored;
    mapping(address token => mapping(address user => uint256))   public userRewardPerTokenPaid;
    mapping(address token => mapping(address user => uint256))   public pendingRewards;

    event RewardsAdded(address indexed token, uint256 amount);
    event RewardsClaimed(address indexed token, address indexed user, uint256 amount);

    function addRewards(address token) external payable {
        require(msg.value > 0, "Rewards: zero value");
        uint256 supply = IERC20(token).totalSupply();
        if (supply > 0) {
            rewardsPerTokenStored[token] += msg.value * 1e18 / supply;
        }
        emit RewardsAdded(token, msg.value);
    }

    function earned(address token, address user) public view returns (uint256) {
        uint256 balance     = IERC20(token).balanceOf(user);
        uint256 rewardDelta = rewardsPerTokenStored[token] - userRewardPerTokenPaid[token][user];
        return (balance * rewardDelta / 1e18) + pendingRewards[token][user];
    }

    function claim(address token) external returns (uint256 amount) {
        _settle(token, msg.sender);
        amount = pendingRewards[token][msg.sender];
        if (amount == 0) return 0;
        pendingRewards[token][msg.sender] = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "Rewards: ETH transfer failed");
        emit RewardsClaimed(token, msg.sender, amount);
    }

    function claimBatch(address[] calldata tokens) external returns (uint256 total) {
        for (uint256 i = 0; i < tokens.length; i++) {
            _settle(tokens[i], msg.sender);
            uint256 amount = pendingRewards[tokens[i]][msg.sender];
            if (amount > 0) {
                pendingRewards[tokens[i]][msg.sender] = 0;
                total += amount;
                emit RewardsClaimed(tokens[i], msg.sender, amount);
            }
        }
        if (total > 0) {
            (bool ok,) = msg.sender.call{value: total}("");
            require(ok, "Rewards: ETH transfer failed");
        }
    }

    function _settle(address token, address user) internal {
        uint256 balance     = IERC20(token).balanceOf(user);
        uint256 rewardDelta = rewardsPerTokenStored[token] - userRewardPerTokenPaid[token][user];
        pendingRewards[token][user]          += balance * rewardDelta / 1e18;
        userRewardPerTokenPaid[token][user]   = rewardsPerTokenStored[token];
    }

    receive() external payable {}
}
