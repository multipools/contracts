// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager}    from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}         from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams}      from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta}    from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IERC20}          from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title  SwapHelper
 * @notice Bidirectional ETH↔TOKEN swap helper for Uniswap v4 pools.
 * @custom:url https://multipools.trade
 */
contract SwapHelper is IUnlockCallback {
    using CurrencyLibrary for Currency;

    IPoolManager public immutable poolManager;

    struct CallbackData {
        PoolKey    key;
        SwapParams params;
        address    payer;
        address    recipient;
        bool       isBuy;
        uint256    ethIn;
        uint256    tokenIn;
    }

    constructor(IPoolManager pm_) {
        poolManager = pm_;
    }

    function buy(
        PoolKey calldata key,
        uint160 sqrtLimit,
        uint256 minTokenOut,
        address recipient
    ) external payable returns (uint128 tokenOut) {
        require(msg.value > 0, "SwapHelper: zero ETH");
        SwapParams memory params = SwapParams({
            zeroForOne:        true,
            amountSpecified:   -int256(msg.value),
            sqrtPriceLimitX96: sqrtLimit
        });
        bytes memory result = poolManager.unlock(
            abi.encode(CallbackData(key, params, msg.sender, recipient, true, msg.value, 0))
        );
        tokenOut = abi.decode(result, (uint128));
        require(tokenOut >= minTokenOut, "SwapHelper: insufficient output");
    }

    function sell(
        PoolKey calldata key,
        uint256 tokenAmount,
        uint160 sqrtLimit,
        uint256 minEthOut,
        address recipient
    ) external returns (uint128 ethOut) {
        require(tokenAmount > 0, "SwapHelper: zero tokens");
        SwapParams memory params = SwapParams({
            zeroForOne:        false,
            amountSpecified:   -int256(tokenAmount),
            sqrtPriceLimitX96: sqrtLimit
        });
        bytes memory result = poolManager.unlock(
            abi.encode(CallbackData(key, params, msg.sender, recipient, false, 0, tokenAmount))
        );
        ethOut = abi.decode(result, (uint128));
        require(ethOut >= minEthOut, "SwapHelper: insufficient ETH output");
    }

    function unlockCallback(bytes calldata data)
        external override returns (bytes memory)
    {
        require(msg.sender == address(poolManager), "SwapHelper: not pm");
        CallbackData memory d = abi.decode(data, (CallbackData));
        BalanceDelta delta = poolManager.swap(d.key, d.params, "");

        int128 d0 = delta.amount0();
        int128 d1 = delta.amount1();

        if (d.isBuy) {
            if (d0 < 0) poolManager.settle{value: uint256(uint128(-d0))}();
            uint128 received = 0;
            if (d1 > 0) {
                received = uint128(d1);
                poolManager.take(d.key.currency1, d.recipient, uint256(received));
            }
            uint256 leftover = address(this).balance;
            if (leftover > 0) payable(d.payer).transfer(leftover);
            return abi.encode(received);
        } else {
            if (d1 < 0) {
                uint256 owed = uint256(uint128(-d1));
                poolManager.sync(d.key.currency1);
                IERC20(Currency.unwrap(d.key.currency1))
                    .transferFrom(d.payer, address(poolManager), owed);
                poolManager.settle();
            }
            uint128 ethReceived = 0;
            if (d0 > 0) {
                ethReceived = uint128(d0);
                poolManager.take(CurrencyLibrary.ADDRESS_ZERO, d.recipient, uint256(ethReceived));
            }
            return abi.encode(ethReceived);
        }
    }

    receive() external payable {}
}
