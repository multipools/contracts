// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";

import {MultiPoolsFeeVault}         from "../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}              from "../src/BuybackBurner.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";

/**
 * @notice Wire all post-deploy dependencies on one chain.
 * @custom:url https://multipools.trade
 *
 * Required env vars:
 *   DEPLOYER_PRIVATE_KEY_V8 — must be the deployer (owns FeeVault + BuybackBurner)
 *   FACTORY                 — MultiPoolsLaunchpadFactory address (output of DeployAll)
 *   FEE_VAULT               — MultiPoolsFeeVault address
 *   BUYBACK                 — BuybackBurner address
 *   KEEPER_PROXY            — MultiPoolsKeeperProxy address
 *
 * Run after DeployAll on each chain.
 * Run: forge script script/WireAll.s.sol --rpc-url $RPC --broadcast
 */
contract WireAll is Script {

    function run() external {
        uint256 pk      = vm.envUint("DEPLOYER_PRIVATE_KEY_V8");
        address factory = vm.envAddress("FACTORY");
        address vault   = vm.envAddress("FEE_VAULT");
        address buyback = vm.envAddress("BUYBACK");
        address proxy   = vm.envAddress("KEEPER_PROXY");

        vm.startBroadcast(pk);

        // FeeVault: allow factory to call authorizeHook + accumulate
        MultiPoolsFeeVault(payable(vault)).setFactory(factory);

        // BuybackBurner: allow factory to call registerPool
        BuybackBurner(payable(buyback)).setFactory(factory);

        // LaunchpadFactory: register the keeper proxy as the keeper
        MultiPoolsLaunchpadFactory(payable(factory)).setKeeper(proxy);

        vm.stopBroadcast();

        console.log("Wired on chain", block.chainid);
        console.log("  FeeVault.factory  =", factory);
        console.log("  Buyback.factory   =", factory);
        console.log("  Factory.keeper    =", proxy);
    }
}
