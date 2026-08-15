// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager}     from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback}  from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey}          from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta}     from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath}         from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {StateLibrary}     from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

import {MultiPoolsFeeVault} from "./MultiPoolsFeeVault.sol";

/**
 * @title  AutoLPSeeder
 * @notice Adds ETH-only concentrated liquidity using accumulated auto-LP buffers from the FeeVault.
 * @custom:url https://multipools.trade
 */
contract AutoLPSeeder is IUnlockCallback {
    using PoolIdLibrary   for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary    for IPoolManager;

    uint256 public constant TRIGGER_THRESHOLD = 0.1 ether;
    int24   public constant RANGE_TICKS       = 4080;
    int24   public constant TICK_SPACING      = 60;

    Currency internal constant ETH = Currency.wrap(address(0));

    IPoolManager       public immutable poolManager;
    MultiPoolsFeeVault public immutable feeVault;

    event AutoLPAdded(bytes32 indexed poolId, uint256 ethAmount, int24 tickLower, int24 tickUpper, uint128 liquidity);

    error NotPoolManager();
    error BufferInsufficient(uint256 have, uint256 need);
    error UnexpectedTokenDebt();

    struct UnlockData {
        PoolKey key;
        int24   tickLower;
        int24   tickUpper;
        uint256 ethAmount;
        bytes32 poolId;
    }

    constructor(IPoolManager poolManager_, MultiPoolsFeeVault feeVault_) {
        poolManager = poolManager_;
        feeVault    = feeVault_;
    }

    function triggerAutoLP(PoolKey calldata key, int24 currentTick) external {
        bytes32 poolId = PoolId.unwrap(key.toId());
        uint256 buffer = feeVault.autoLpBuffer(poolId);
        if (buffer < TRIGGER_THRESHOLD) revert BufferInsufficient(buffer, TRIGGER_THRESHOLD);

        int24 tickLower = _roundUpToSpacing(currentTick);
        int24 tickUpper = tickLower + RANGE_TICKS;
        if (tickUpper > TickMath.MAX_TICK) tickUpper = (TickMath.MAX_TICK / TICK_SPACING) * TICK_SPACING;

        feeVault.consumeAutoLpBuffer(poolId, buffer);

        bytes memory result = poolManager.unlock(abi.encode(UnlockData({
            key:       key,
            tickLower: tickLower,
            tickUpper: tickUpper,
            ethAmount: buffer,
            poolId:    poolId
        })));

        uint128 liquidity = abi.decode(result, (uint128));
        emit AutoLPAdded(poolId, buffer, tickLower, tickUpper, liquidity);
    }

    function unlockCallback(bytes calldata data)
        external override returns (bytes memory)
    {
        if (msg.sender != address(poolManager)) revert NotPoolManager();

        UnlockData memory d = abi.decode(data, (UnlockData));

        uint160 sqrtA = TickMath.getSqrtPriceAtTick(d.tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(d.tickUpper);
        uint128 liquidity = LiquidityAmounts.getLiquidityForAmount0(sqrtA, sqrtB, d.ethAmount);

        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            d.key,
            ModifyLiquidityParams({
                tickLower:      d.tickLower,
                tickUpper:      d.tickUpper,
                liquidityDelta: int256(uint256(liquidity)),
                salt:           bytes32(0)
            }),
            ""
        );

        int128 d0 = delta.amount0();
        if (d0 < 0) {
            uint256 owed = uint256(uint128(-d0));
            poolManager.settle{value: owed}();
            uint256 dust = d.ethAmount - owed;
            if (dust > 0) feeVault.refundAutoLpDust{value: dust}(d.poolId);
        }

        if (delta.amount1() < 0) revert UnexpectedTokenDebt();

        return abi.encode(liquidity);
    }

    function isReady(PoolKey calldata key) external view returns (bool ready, uint256 buffer) {
        buffer = feeVault.autoLpBuffer(PoolId.unwrap(key.toId()));
        ready  = buffer >= TRIGGER_THRESHOLD;
    }

    function getCurrentTick(PoolKey calldata key) external view returns (int24 tick) {
        (, tick,,) = StateLibrary.getSlot0(poolManager, key.toId());
    }

    function _roundUpToSpacing(int24 tick) internal pure returns (int24) {
        int24 base = (tick / TICK_SPACING) * TICK_SPACING;
        if (base <= tick) base += TICK_SPACING;
        return base;
    }

    receive() external payable {}
}
