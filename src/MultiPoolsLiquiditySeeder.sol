// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager}    from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}         from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta}    from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {TickMath}        from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {IERC20}          from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title  MultiPoolsLiquiditySeeder
 * @notice Seeds the initial token-only Uniswap v4 liquidity position for a newly launched pool.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsLiquiditySeeder is IUnlockCallback {
    using CurrencyLibrary for Currency;

    IPoolManager public immutable poolManager;

    constructor(IPoolManager pm_) {
        poolManager = pm_;
    }

    function seedLiquidity(
        PoolKey calldata key,
        int24   tickLower,
        int24   tickUpper,
        uint256 tokenAmount
    ) external {
        require(tokenAmount > 0, "Seeder: zero amount");
        poolManager.unlock(abi.encode(msg.sender, key, tickLower, tickUpper, tokenAmount));
    }

    function unlockCallback(bytes calldata data)
        external override returns (bytes memory)
    {
        require(msg.sender == address(poolManager), "Seeder: not poolManager");

        (
            address tokenHolder,
            PoolKey memory key,
            int24   tickLower,
            int24   tickUpper,
            uint256 tokenAmount
        ) = abi.decode(data, (address, PoolKey, int24, int24, uint256));

        address token = Currency.unwrap(key.currency1);

        uint160 sqrtA = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtB = TickMath.getSqrtPriceAtTick(tickUpper);
        uint128 liquidity = LiquidityAmounts.getLiquidityForAmount1(sqrtA, sqrtB, tokenAmount);
        require(liquidity > 0, "Seeder: zero liquidity");

        (BalanceDelta delta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower:      tickLower,
                tickUpper:      tickUpper,
                liquidityDelta: int256(uint256(liquidity)),
                salt:           bytes32(0)
            }),
            ""
        );

        int128 d1 = delta.amount1();
        if (d1 < 0) {
            uint256 owed = uint256(uint128(-d1));
            poolManager.sync(key.currency1);
            IERC20(token).transferFrom(tokenHolder, address(poolManager), owed);
            poolManager.settle();
        }

        return abi.encode(liquidity);
    }
}
