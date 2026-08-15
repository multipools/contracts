// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager}  from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks}        from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey}       from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta}  from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {
    BeforeSwapDelta,
    toBeforeSwapDelta,
    BeforeSwapDeltaLibrary
} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {MultiPoolsFeeVault}    from "./MultiPoolsFeeVault.sol";
import {BuybackBurner}         from "./BuybackBurner.sol";
import {RewardsDistributor}    from "./RewardsDistributor.sol";

/**
 * @title  MultiPoolsHook
 * @notice Uniswap v4 hook — configurable swap fee, LP lock, antisniper, and fee routing.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsHook is IHooks {
    using PoolIdLibrary   for PoolKey;
    using CurrencyLibrary for Currency;

    uint256 public constant BPS_DENOM        = 10_000;
    uint256 public constant MIN_FEE_BPS      = 30;
    uint256 public constant MAX_FEE_BPS      = 500;
    uint256 public constant AUTO_LP_BPS      = 1_000;
    uint256 public constant ANTISNIPER_FEE   = 3_000;
    uint256 public constant LAUNCH_WINDOW    = 60;
    uint16  public constant HOOK_BITS        = 0x0ACC;

    Currency internal constant ETH = Currency.wrap(address(0));

    struct PoolConfig {
        uint256 swapFeeBps;
        uint256 creatorShareBps;
        uint256 buybackShareBps;
        uint256 rewardsShareBps;
        uint256 platformShareBps;
        address creatorWallet;
        address token;
    }

    struct PoolProtection {
        uint256 launchTimestamp;
        bool    antisniperEnabled;
    }

    IPoolManager         public immutable poolManager;
    MultiPoolsFeeVault   public immutable feeVault;
    BuybackBurner        public immutable buybackBurner;
    RewardsDistributor   public immutable rewardsDistributor;
    address              public immutable platform;
    address              public immutable factory;
    address              public immutable autoLpSeeder;

    mapping(bytes32 poolId => bool)             public registered;
    mapping(bytes32 poolId => bool)             public lpSeeded;
    mapping(bytes32 poolId => PoolConfig)       public configs;
    mapping(bytes32 poolId => PoolProtection)   public protections;

    bool    public locked;
    /// @notice Accumulated platform fees — claimed via claimPlatformFees().
    /// Swap path never calls platform externally, so swaps can never revert due to
    /// platform-side issues (avoids honeypot false-positive from audit tools).
    uint256 public pendingPlatformFees;

    /// @notice Emitted on pool registration so scanners can detect antisniper window.
    event PoolRegistered(
        bytes32 indexed poolId,
        address indexed creatorWallet,
        bool    antisniperEnabled,
        uint256 antisniperEndTimestamp   // 0 if antisniper disabled
    );
    event FeesCollected(bytes32 indexed poolId, uint256 total, bool antisniper);
    event PlatformFeesAccumulated(uint256 amount, uint256 totalPending);
    event PlatformFeesClaimed(address indexed by, uint256 amount);
    event Locked();

    constructor(
        IPoolManager       poolManager_,
        MultiPoolsFeeVault feeVault_,
        BuybackBurner      buybackBurner_,
        RewardsDistributor rewardsDistributor_,
        address            platform_,
        address            factory_,
        address            autoLpSeeder_
    ) {
        require(address(poolManager_)        != address(0), "Hook: zero poolManager");
        require(address(feeVault_)           != address(0), "Hook: zero feeVault");
        require(address(buybackBurner_)      != address(0), "Hook: zero buybackBurner");
        require(address(rewardsDistributor_) != address(0), "Hook: zero rewardsDistributor");
        require(platform_                    != address(0), "Hook: zero platform");
        require(factory_                     != address(0), "Hook: zero factory");
        poolManager        = poolManager_;
        feeVault           = feeVault_;
        buybackBurner      = buybackBurner_;
        rewardsDistributor = rewardsDistributor_;
        platform           = platform_;
        factory            = factory_;
        autoLpSeeder       = autoLpSeeder_;
    }

    modifier onlyPoolManager() {
        require(msg.sender == address(poolManager), "Hook: not poolManager");
        _;
    }

    modifier onlyFactory() {
        require(msg.sender == factory, "Hook: not factory");
        _;
    }

    function registerPool(
        bytes32 poolId,
        address creatorWallet,
        address token,
        uint256 swapFeeBps,
        uint256 creatorShareBps,
        uint256 buybackShareBps,
        uint256 rewardsShareBps,
        uint256 platformShareBps,
        uint256 launchTimestamp,
        bool    antisniperEnabled
    ) external onlyFactory {
        require(!registered[poolId],                          "Hook: already registered");
        require(swapFeeBps >= MIN_FEE_BPS,                    "Hook: fee too low");
        require(swapFeeBps <= MAX_FEE_BPS,                    "Hook: fee too high");
        require(creatorWallet != address(0),                  "Hook: zero creatorWallet");
        require(
            creatorShareBps + buybackShareBps + rewardsShareBps + platformShareBps == 9_000,
            "Hook: shares must sum to 9000"
        );

        registered[poolId] = true;
        configs[poolId] = PoolConfig({
            swapFeeBps:       swapFeeBps,
            creatorShareBps:  creatorShareBps,
            buybackShareBps:  buybackShareBps,
            rewardsShareBps:  rewardsShareBps,
            platformShareBps: platformShareBps,
            creatorWallet:    creatorWallet,
            token:            token
        });
        protections[poolId] = PoolProtection({
            launchTimestamp:   launchTimestamp,
            antisniperEnabled: antisniperEnabled
        });

        // Emit end-timestamp so audit tools & scanners can read antisniper window on-chain
        uint256 antisniperEnd = antisniperEnabled ? launchTimestamp + LAUNCH_WINDOW : 0;
        emit PoolRegistered(poolId, creatorWallet, antisniperEnabled, antisniperEnd);
    }

    // ── Public fee reader ──────────────────────────────────────────────────────

    /// @notice Current effective swap fee for a pool (bps). Returns ANTISNIPER_FEE
    ///         during the launch window if antisniper is enabled, otherwise the
    ///         configured swapFeeBps. Unregistered pools return 0.
    /// @dev    Audit tools can call this to show the live fee transparently.
    function currentFee(bytes32 poolId) external view returns (uint256) {
        if (!registered[poolId]) return 0;
        return _effectiveFee(poolId);
    }

    // ── Platform fee claim ─────────────────────────────────────────────────────

    /// @notice Transfer all accumulated platform fees to the platform wallet.
    ///         Only the platform address can call this. Keeper automates this
    ///         periodically so fees are never stuck.
    function claimPlatformFees() external {
        require(msg.sender == platform, "Hook: not platform");
        uint256 amt = pendingPlatformFees;
        require(amt > 0, "Hook: nothing to claim");
        pendingPlatformFees = 0;
        (bool ok,) = platform.call{value: amt}("");
        require(ok, "Hook: claim transfer failed");
        emit PlatformFeesClaimed(platform, amt);
    }

    function lockForever() external onlyFactory {
        locked = true;
        emit Locked();
    }

    // ── LP management ─────────────────────────────────────────────────────────

    function beforeAddLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4) {
        bytes32 pid = PoolId.unwrap(key.toId());
        require(registered[pid], "Hook: pool not registered");
        if (!lpSeeded[pid]) {
            lpSeeded[pid] = true;
            return IHooks.beforeAddLiquidity.selector;
        }
        require(sender == autoLpSeeder, "Hook: LP locked");
        return IHooks.beforeAddLiquidity.selector;
    }

    function beforeRemoveLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        bytes calldata
    ) external pure override returns (bytes4) {
        revert("MultiPools: LP locked forever");
    }

    // ── Swap hooks ────────────────────────────────────────────────────────────

    function beforeSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata params,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4, BeforeSwapDelta, uint24) {
        bytes32 pid = PoolId.unwrap(key.toId());
        require(registered[pid], "Hook: unregistered pool");

        if (params.zeroForOne && params.amountSpecified < 0) {
            uint256 ethIn  = uint256(-params.amountSpecified);
            uint256 feeBps = _effectiveFee(pid);
            uint256 fee    = ethIn * feeBps / BPS_DENOM;
            if (fee > 0) {
                poolManager.take(ETH, address(this), fee);
                _routeFee(pid, fee);
                return (
                    IHooks.beforeSwap.selector,
                    toBeforeSwapDelta(int128(int256(fee)), 0),
                    0
                );
            }
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function afterSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata
    ) external override onlyPoolManager returns (bytes4, int128) {
        bytes32 pid = PoolId.unwrap(key.toId());
        require(registered[pid], "Hook: unregistered pool");

        uint256 feeBps = _effectiveFee(pid);

        if (!params.zeroForOne && delta.amount0() > 0) {
            uint256 fee = uint256(int256(delta.amount0())) * feeBps / BPS_DENOM;
            if (fee > 0) {
                poolManager.take(ETH, address(this), fee);
                _routeFee(pid, fee);
                return (IHooks.afterSwap.selector, int128(int256(fee)));
            }
        }

        if (params.zeroForOne && params.amountSpecified > 0 && delta.amount0() < 0) {
            uint256 ethPaid = uint256(uint128(-delta.amount0()));
            uint256 fee     = ethPaid * feeBps / BPS_DENOM;
            if (fee > 0) {
                poolManager.take(ETH, address(this), fee);
                _routeFee(pid, fee);
                return (IHooks.afterSwap.selector, int128(int256(fee)));
            }
        }

        return (IHooks.afterSwap.selector, 0);
    }

    // ── No-op hooks ───────────────────────────────────────────────────────────

    function beforeInitialize(address, PoolKey calldata, uint160)
        external pure override returns (bytes4)
    { return IHooks.beforeInitialize.selector; }

    function afterInitialize(address, PoolKey calldata, uint160, int24)
        external pure override returns (bytes4)
    { return IHooks.afterInitialize.selector; }

    function afterAddLiquidity(
        address, PoolKey calldata, ModifyLiquidityParams calldata,
        BalanceDelta, BalanceDelta, bytes calldata
    ) external pure override returns (bytes4, BalanceDelta) {
        return (IHooks.afterAddLiquidity.selector, BalanceDelta.wrap(0));
    }

    function afterRemoveLiquidity(
        address, PoolKey calldata, ModifyLiquidityParams calldata,
        BalanceDelta, BalanceDelta, bytes calldata
    ) external pure override returns (bytes4, BalanceDelta) {
        return (IHooks.afterRemoveLiquidity.selector, BalanceDelta.wrap(0));
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        external pure override returns (bytes4)
    { return IHooks.beforeDonate.selector; }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        external pure override returns (bytes4)
    { return IHooks.afterDonate.selector; }

    // ── Internal ──────────────────────────────────────────────────────────────

    function _effectiveFee(bytes32 pid) internal view returns (uint256) {
        PoolProtection storage p = protections[pid];
        if (p.antisniperEnabled && block.timestamp < p.launchTimestamp + LAUNCH_WINDOW) {
            return ANTISNIPER_FEE;
        }
        return configs[pid].swapFeeBps;
    }

    function _routeFee(bytes32 pid, uint256 total) internal {
        PoolConfig storage cfg = configs[pid];
        bool isAntisniper = _effectiveFee(pid) == ANTISNIPER_FEE;

        if (isAntisniper) {
            // Antisniper window: 70% to creator (via FeeVault), 30% to platform.
            // Creator can claim from FeeVault same as normal swap fees.
            // Platform share accumulates here — never direct-transfer so swaps cannot revert
            // due to platform-side issues (prevents honeypot false-positive detection).
            uint256 creatorAmt  = total * 7_000 / BPS_DENOM; // 70 %
            uint256 platformAmt = total - creatorAmt;         // 30 %
            if (creatorAmt > 0)
                feeVault.accumulate{value: creatorAmt}(pid, cfg.creatorWallet, creatorAmt);
            pendingPlatformFees += platformAmt;
            emit PlatformFeesAccumulated(platformAmt, pendingPlatformFees);
        } else {
            uint256 autoLpAmt   = total * AUTO_LP_BPS        / BPS_DENOM;
            uint256 creatorAmt  = total * cfg.creatorShareBps / BPS_DENOM;
            uint256 buybackAmt  = total * cfg.buybackShareBps / BPS_DENOM;
            uint256 rewardsAmt  = total * cfg.rewardsShareBps / BPS_DENOM;
            uint256 platformAmt = total - autoLpAmt - creatorAmt - buybackAmt - rewardsAmt;

            if (creatorAmt > 0)
                feeVault.accumulate{value: creatorAmt}(pid, cfg.creatorWallet, creatorAmt);
            if (autoLpAmt > 0)
                feeVault.creditAutoLp{value: autoLpAmt}(pid);
            if (buybackAmt > 0)
                buybackBurner.addFunds{value: buybackAmt}(pid);
            if (rewardsAmt > 0)
                rewardsDistributor.addRewards{value: rewardsAmt}(cfg.token);
            if (platformAmt > 0) {
                pendingPlatformFees += platformAmt;
                emit PlatformFeesAccumulated(platformAmt, pendingPlatformFees);
            }
        }

        emit FeesCollected(pid, total, isAntisniper);
    }

    receive() external payable {}
}
