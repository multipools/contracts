// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import {SwapHelper} from "../src/SwapHelper.sol";
import {PoolKey}    from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency}   from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}     from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath}   from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20}     from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract DeployAndSwap is Script {
    address constant PM      = 0x8366a39CC670B4001A1121B8F6A443A643e40951;
    address constant TOKEN   = 0x5F07267d67d44FcE4224b9FADC4787eabdBBf680;
    address constant HOOK    = 0x1A6f1Ba58640f30beb6E7C39862e7d3639138aCc;

    function run() external {
        uint256 pk = vm.envUint("KEEPER_PRIVATE_KEY");
        address signer = vm.addr(pk);

        vm.startBroadcast(pk);

        // 1. Deploy SwapHelper
        SwapHelper helper = new SwapHelper(IPoolManager(PM));
        console.log("SwapHelper deployed:", address(helper));

        // 2. Build PoolKey
        PoolKey memory key = PoolKey({
            currency0:   Currency.wrap(address(0)),   // ETH
            currency1:   Currency.wrap(TOKEN),
            fee:         0,
            tickSpacing: 60,
            hooks:       IHooks(HOOK)
        });

        // 3. Price limit: MIN_SQRT_PRICE + 1 (no limit — slide all the way down)
        uint160 sqrtLimit = TickMath.MIN_SQRT_PRICE + 1;

        // 4. Record token balance before
        uint256 balBefore = IERC20(TOKEN).balanceOf(signer);
        console.log("Token balance before:", balBefore);

        // 5. Execute swap: 0.001 ETH in
        uint128 tokenOut = helper.buy{value: 0.001 ether}(key, sqrtLimit, 0, signer);
        console.log("Token out (raw):", uint128(tokenOut));

        // 6. Record token balance after
        uint256 balAfter = IERC20(TOKEN).balanceOf(signer);
        console.log("Token balance after:", balAfter);
        console.log("Tokens received:", balAfter - balBefore);

        vm.stopBroadcast();
    }
}
