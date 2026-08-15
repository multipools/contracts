// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title MockPoolManager
 * @notice Minimal Uniswap v4 PoolManager mock for Foundry tests.
 *
 * Simulates:
 *   MultiPoolsHook          → take (during beforeSwap / afterSwap)
 *   MultiPoolsLiquiditySeeder → unlock, modifyLiquidity, sync, settle
 *
 * Swap simulations
 * ─────────────────
 *   simulateBuySwap            — ETH → TOKEN (exact-input):  beforeSwap handles fee
 *   simulateSellSwap           — TOKEN → ETH (exact-input or exact-output sell): afterSwap handles fee
 *   simulateExactOutputBuySwap — ETH → TOKEN (exact-output): afterSwap handles fee
 *                                delta.amount0() < 0 = user paid ETH
 *
 * Important: take() is only valid inside an unlock context (_unlocked = true).
 * All swap simulation helpers set _unlocked = true for the duration of the call.
 */

import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks}          from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey}         from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta, toBalanceDelta, BalanceDeltaLibrary} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IERC20}          from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract MockPoolManager {
    using CurrencyLibrary for Currency;
    using PoolIdLibrary   for PoolKey;

    // ── Unlock state ──────────────────────────────────────────────────────────
    bool    private _unlocked;
    Currency private _syncedCurrency;
    uint256  private _syncedBalance;

    // ── Assertions ────────────────────────────────────────────────────────────
    bool    public poolInitialized;
    uint160 public initializedSqrtPrice;
    bool    public liquidityModified;
    bytes32 public lastPoolId;   // PoolId of the most recently initialized pool

    receive() external payable {}

    // ── Pool initialization ───────────────────────────────────────────────────
    function initialize(PoolKey memory key, uint160 sqrtPriceX96)
        external returns (int24 tick)
    {
        poolInitialized      = true;
        initializedSqrtPrice = sqrtPriceX96;
        lastPoolId           = bytes32(PoolId.unwrap(PoolIdLibrary.toId(key)));
        tick                 = 0;
        IHooks(address(key.hooks)).afterInitialize(address(this), key, sqrtPriceX96, 0);
    }

    // ── Unlock ────────────────────────────────────────────────────────────────
    function unlock(bytes calldata data) external returns (bytes memory) {
        _unlocked = true;
        bytes memory result = IUnlockCallback(msg.sender).unlockCallback(data);
        _unlocked = false;
        return result;
    }

    // ── modifyLiquidity ───────────────────────────────────────────────────────
    function modifyLiquidity(
        PoolKey memory key,
        ModifyLiquidityParams memory params,
        bytes calldata hookData
    ) external returns (BalanceDelta callerDelta, BalanceDelta feesAccrued) {
        require(_unlocked, "MockPM: not unlocked");
        liquidityModified = true;

        if (params.liquidityDelta > 0) {
            IHooks(address(key.hooks)).beforeAddLiquidity(msg.sender, key, params, hookData);
        } else {
            IHooks(address(key.hooks)).beforeRemoveLiquidity(msg.sender, key, params, hookData);
        }

        // Return small token debt so seeder's unlockCallback has something to settle
        int128 tokenOwed = params.liquidityDelta > 0 ? -int128(1000) : int128(0);
        callerDelta  = toBalanceDelta(0, tokenOwed);
        feesAccrued  = BalanceDeltaLibrary.ZERO_DELTA;
    }

    // ── sync / settle ─────────────────────────────────────────────────────────
    function sync(Currency currency) external {
        require(_unlocked, "MockPM: not unlocked");
        _syncedCurrency = currency;
        if (!currency.isAddressZero()) {
            _syncedBalance = IERC20(Currency.unwrap(currency)).balanceOf(address(this));
        }
    }

    function settle() external payable returns (uint256 paid) {
        require(_unlocked, "MockPM: not unlocked");
        if (msg.value > 0) return msg.value;
        if (!_syncedCurrency.isAddressZero()) {
            uint256 cur = IERC20(Currency.unwrap(_syncedCurrency)).balanceOf(address(this));
            paid = cur > _syncedBalance ? cur - _syncedBalance : 0;
        }
    }

    // ── take ──────────────────────────────────────────────────────────────────
    function take(Currency currency, address to, uint256 amount) external {
        require(_unlocked, "MockPM: not unlocked");
        if (currency.isAddressZero()) {
            (bool ok,) = to.call{value: amount}("");
            require(ok, "MockPM: ETH take failed");
        } else {
            IERC20(Currency.unwrap(currency)).transfer(to, amount);
        }
    }

    // ── Liquidity simulation (for LP lock tests) ──────────────────────────────
    function simulateAddLiquidity(
        address sender,
        PoolKey memory key,
        ModifyLiquidityParams memory params
    ) external {
        IHooks(address(key.hooks)).beforeAddLiquidity(sender, key, params, "");
    }

    function simulateRemoveLiquidity(
        address sender,
        PoolKey memory key,
        ModifyLiquidityParams memory params
    ) external {
        IHooks(address(key.hooks)).beforeRemoveLiquidity(sender, key, params, "");
    }

    // ── BUY swap simulation (ETH → TOKEN, exact-input) ───────────────────────
    /**
     * @notice Simulate exact-input ETH → TOKEN swap.
     *         beforeSwap takes 1 % fee from the specified ETH amount.
     * @param swapper   Buyer address.
     * @param key       PoolKey (hooks = MultiPoolsHook).
     * @param ethAmount Exact ETH input (msg.value must equal this).
     * @param tokenOut  TOKEN amount to deliver to swapper.
     */
    function simulateBuySwap(
        address swapper,
        PoolKey memory key,
        uint256 ethAmount,
        uint256 tokenOut
    ) external payable {
        require(msg.value == ethAmount, "MockPM: wrong ETH");
        _unlocked = true;

        SwapParams memory params = SwapParams({
            zeroForOne:        true,
            amountSpecified:   -int256(ethAmount),  // negative = exactIn (V4 convention)
            sqrtPriceLimitX96: 4295128739            // MIN_SQRT_PRICE + 1
        });

        // beforeSwap → hook takes fee via take(ETH, hook, fee)
        IHooks(address(key.hooks)).beforeSwap(swapper, key, params, "");

        // Transfer TOKEN out to buyer (best-effort: mock may not hold full LP reserves)
        if (tokenOut > 0 && !key.currency1.isAddressZero()) {
            uint256 bal = IERC20(Currency.unwrap(key.currency1)).balanceOf(address(this));
            if (bal >= tokenOut) IERC20(Currency.unwrap(key.currency1)).transfer(swapper, tokenOut);
        }

        // afterSwap — no-op for exact-input buy (fee already taken in beforeSwap)
        BalanceDelta delta = toBalanceDelta(
            -int128(int256(ethAmount)),
            int128(int256(tokenOut > 0 ? tokenOut : 1))
        );
        IHooks(address(key.hooks)).afterSwap(swapper, key, params, delta, "");

        _unlocked = false;
    }

    // ── EXACT-OUTPUT BUY simulation (ETH → TOKEN, exact-output) ─────────────
    /**
     * @notice Simulate exact-output ETH → TOKEN swap.
     *         afterSwap takes 1 % fee from the ETH paid.
     *         delta.amount0() is NEGATIVE (user paid ETH, convention: negative = user paid).
     * @param swapper   Buyer address.
     * @param key       PoolKey.
     * @param tokenOut  Exact TOKEN output (the "specified" amount).
     * @param ethPaid   ETH paid by user (the "unspecified" amount; msg.value must equal this).
     */
    function simulateExactOutputBuySwap(
        address swapper,
        PoolKey memory key,
        uint256 tokenOut,
        uint256 ethPaid
    ) external payable {
        require(msg.value == ethPaid, "MockPM: wrong ETH");
        _unlocked = true;

        SwapParams memory params = SwapParams({
            zeroForOne:        true,
            amountSpecified:   int256(tokenOut),   // positive = exactOut (V4 convention)
            sqrtPriceLimitX96: 4295128739
        });

        // beforeSwap → no-op for exact-output (amountSpecified > 0, not exactIn)
        IHooks(address(key.hooks)).beforeSwap(swapper, key, params, "");

        // Transfer TOKEN out to buyer (best-effort)
        if (tokenOut > 0 && !key.currency1.isAddressZero()) {
            uint256 bal = IERC20(Currency.unwrap(key.currency1)).balanceOf(address(this));
            if (bal >= tokenOut) IERC20(Currency.unwrap(key.currency1)).transfer(swapper, tokenOut);
        }

        // afterSwap: delta.amount0() < 0 = user paid ethPaid
        BalanceDelta delta = toBalanceDelta(
            -int128(int256(ethPaid)),   // negative → user paid ETH
            int128(int256(tokenOut))    // positive → token out of pool
        );
        IHooks(address(key.hooks)).afterSwap(swapper, key, params, delta, "");

        _unlocked = false;

        // Forward remaining ETH to swapper (hook already took its fee)
        uint256 fee = ethPaid * 100 / 10_000;
        uint256 toSwapper = ethPaid > fee ? ethPaid - fee : 0;
        if (toSwapper > 0) {
            (bool ok,) = swapper.call{value: toSwapper}("");
            require(ok, "MockPM: ETH to swapper failed");
        }
    }

    // ── SELL swap simulation (TOKEN → ETH) ───────────────────────────────────
    /**
     * @notice Simulate TOKEN → ETH swap (exact-input sell).
     *         afterSwap takes 1 % fee from ETH output.
     *         delta.amount0() > 0 = ETH flowing to user.
     * @param swapper     Seller address.
     * @param key         PoolKey.
     * @param tokenAmount TOKEN sold (needs approval to MockPM).
     * @param ethOut      Gross ETH output before 1% hook fee (msg.value must equal this).
     */
    function simulateSellSwap(
        address swapper,
        PoolKey memory key,
        uint256 tokenAmount,
        uint256 ethOut
    ) external payable {
        require(msg.value == ethOut, "MockPM: wrong ETH");
        _unlocked = true;

        // Pull tokens from seller (best-effort: swapper may not have approved mock)
        if (tokenAmount > 0 && !key.currency1.isAddressZero()) {
            IERC20 tok = IERC20(Currency.unwrap(key.currency1));
            uint256 allowance = tok.allowance(swapper, address(this));
            uint256 bal       = tok.balanceOf(swapper);
            if (allowance >= tokenAmount && bal >= tokenAmount) {
                tok.transferFrom(swapper, address(this), tokenAmount);
            }
        }

        SwapParams memory params = SwapParams({
            zeroForOne:        false,
            amountSpecified:   int256(tokenAmount),
            sqrtPriceLimitX96: 1461446703485210103287273052203988822378723970342
        });

        // beforeSwap — no-op for sell direction
        IHooks(address(key.hooks)).beforeSwap(swapper, key, params, "");

        // afterSwap → hook takes fee from ETH output
        BalanceDelta delta = toBalanceDelta(
            int128(int256(ethOut)),        // positive = ETH flowing to swapper
            -int128(int256(tokenAmount))   // TOKEN entering pool
        );
        IHooks(address(key.hooks)).afterSwap(swapper, key, params, delta, "");

        _unlocked = false;

        // Forward remaining ETH to seller
        uint256 fee      = ethOut * 100 / 10_000;
        uint256 toSeller = ethOut > fee ? ethOut - fee : 0;
        if (toSeller > 0) {
            (bool ok,) = swapper.call{value: toSeller}("");
            require(ok, "MockPM: ETH to seller failed");
        }
    }
}
