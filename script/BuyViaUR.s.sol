// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import {IHooks}    from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey}   from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency}  from "@uniswap/v4-core/src/types/Currency.sol";
import {PathKey}   from "@uniswap/v4-periphery/src/libraries/PathKey.sol";
import {IERC20}    from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IUniversalRouter {
    function execute(bytes calldata commands, bytes[] calldata inputs, uint256 deadline)
        external payable;
}

contract BuyViaUR is Script {
    address constant TOKEN = 0x5F07267d67d44FcE4224b9FADC4787eabdBBf680;

    // Chain-specific via env: HOOK_ADDR, CHAIN_UR
    // ETH:  HOOK=0x849A976e878d300bA66bEa41f93dBFE4b50A4aCc  UR=0x66a9893cC07D91D95644AEDD05D03f95e1dBA8Af
    // Base: HOOK=0xEc3d16e72823d68A9B753c9680498c39f74dF1Cc  UR=0x6fF5693b99212Da76ad316178A184AB56D299b43
    // RBH:  HOOK=0x1A6f1B36E53Ab0aa25D46A22D4bab2E5FD098aCc  UR=0x8876789976dEcBfCbBbe364623C63652db8C0904

    // Actions (v4-periphery Actions.sol)
    uint8 constant SWAP_EXACT_IN = 0x07;
    uint8 constant SETTLE        = 0x0b;   // matches RBH tx
    uint8 constant TAKE          = 0x0e;   // matches RBH tx

    // UniversalRouter commands
    uint8 constant V4_SWAP   = 0x10;
    uint8 constant PAY_PART  = 0x07; // pay portion (seen in RBH: 0x07 outer cmd)
    uint8 constant SWEEP     = 0x04;

    function run() external {
        address hook = vm.envAddress("HOOK_ADDR");
        address ur   = vm.envAddress("CHAIN_UR");
        uint256 pk   = vm.envUint("KEEPER_PRIVATE_KEY");
        address signer = vm.addr(pk);

        console.log("Chain UR :", ur);
        console.log("Hook     :", hook);
        console.log("Buyer    :", signer);
        console.log("Token    :", TOKEN);

        uint256 balBefore = IERC20(TOKEN).balanceOf(signer);
        console.log("Token balance before:", balBefore);

        vm.startBroadcast(pk);

        // ── Encode V4 swap actions (matches RBH working tx: 070b0e) ──────────
        bytes memory actions = abi.encodePacked(SWAP_EXACT_IN, SETTLE, TAKE);

        // PathKey: single hop ETH → TOKEN
        PathKey[] memory path = new PathKey[](1);
        path[0] = PathKey({
            intermediateCurrency: Currency.wrap(TOKEN),
            fee:                  0,
            tickSpacing:          60,
            hooks:                IHooks(hook),
            hookData:             new bytes(0)
        });

        // Action[0]: ExactInputParams
        bytes memory swapParam = abi.encode(
            Currency.wrap(address(0)),  // currencyIn = ETH
            path,
            uint128(0.001 ether),       // amountIn
            uint128(0)                  // amountOutMinimum
        );

        // Action[1]: SETTLE (currency, maxAmount, payerIsUser=true)
        bytes memory settleParam = abi.encode(
            Currency.wrap(address(0)),
            uint256(0.001 ether),
            true  // payerIsUser: router pays from msg.value
        );

        // Action[2]: TAKE (currency, recipient, amount=0=take all)
        bytes memory takeParam = abi.encode(
            Currency.wrap(TOKEN),
            signer,
            uint256(0)  // 0 = take max (open delta)
        );

        bytes[] memory actionParams = new bytes[](3);
        actionParams[0] = swapParam;
        actionParams[1] = settleParam;
        actionParams[2] = takeParam;

        bytes memory v4SwapInput = abi.encode(actions, actionParams);

        // SWEEP leftover ETH and TOKEN back to signer
        bytes memory sweepEth   = abi.encode(Currency.wrap(address(0)), signer, uint256(0));
        bytes memory sweepToken = abi.encode(Currency.wrap(TOKEN),       signer, uint256(0));

        // Commands: V4_SWAP + 2× SWEEP
        bytes memory commands = abi.encodePacked(V4_SWAP, SWEEP, SWEEP);
        bytes[] memory inputs = new bytes[](3);
        inputs[0] = v4SwapInput;
        inputs[1] = sweepEth;
        inputs[2] = sweepToken;

        IUniversalRouter(ur).execute{value: 0.001 ether}(
            commands,
            inputs,
            block.timestamp + 300
        );

        vm.stopBroadcast();

        uint256 balAfter = IERC20(TOKEN).balanceOf(signer);
        console.log("Token balance after :", balAfter);
        if (balAfter > balBefore) {
            console.log("Tokens received (raw):", balAfter - balBefore);
            // TOKEN has 18 decimals — divide by 1e9 for display in millions
            console.log("Tokens received (M)  :", (balAfter - balBefore) / 1e24);
        }
    }
}
