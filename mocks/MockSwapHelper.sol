// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title MockSwapHelper
 * @notice Swap helper stub for E2E tests.
 *
 * Handles two call patterns:
 *   1. exactInputSingle(address,address,uint256,uint256) — used by buyback tests
 *   2. buy((address,address,uint24,int24,address),uint160,uint256,address) — used by executeInitialBuy
 *   3. fallback — any other selector; returns abi.encoded uint128(0) so the caller's
 *      decode succeeds and the swap is treated as "0 tokens received"
 *
 * In tests: call executeBuyback with minTokenOut=0 and any valid swapData;
 *           call executeInitialBuy with minTokenOut=0.
 */
contract MockSwapHelper {

    event MockSwapCalled(bytes4 selector, uint256 ethValue);

    // ── exactInputSingle (BuybackBurner pattern) ──────────────────────────────

    function exactInputSingle(
        address, /* tokenIn  */
        address, /* tokenOut */
        uint256, /* amountIn */
        uint256  /* amountOutMin */
    ) external payable returns (uint256 amountOut) {
        emit MockSwapCalled(MockSwapHelper.exactInputSingle.selector, msg.value);
        return 0;
    }

    // ── Fallback: handles buy(PoolKey,...) and any other selector ─────────────
    // Returns abi.encode(uint128(0)) so callers that decode uint128 get a valid result.

    fallback() external payable {
        emit MockSwapCalled(bytes4(msg.data), msg.value);
        bytes memory response = abi.encode(uint128(0));
        uint256 len = response.length;
        assembly {
            return(add(response, 32), len)
        }
    }

    receive() external payable {}
}
