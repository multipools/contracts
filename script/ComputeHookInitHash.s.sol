// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";

import {MultiPoolsHook}  from "../src/MultiPoolsHook.sol";
import {MultiPoolsFeeVault}        from "../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}             from "../src/BuybackBurner.sol";
import {RewardsDistributor}        from "../src/RewardsDistributor.sol";
import {AutoLPSeeder}              from "../src/AutoLPSeeder.sol";
import {IPoolManager}              from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

/**
 * @notice Compute the keccak256 initcode hash of MultiPoolsHook for this chain.
 * @custom:url https://multipools.trade
 *
 * Required env vars:
 *   PM_ADDRESS    — PoolManager on this chain
 *   FEE_VAULT     — MultiPoolsFeeVault address
 *   BUYBACK       — BuybackBurner address
 *   REWARDS       — RewardsDistributor address
 *   PLATFORM_WALLET
 *   FACTORY       — MultiPoolsLaunchpadFactory address
 *   AUTO_LP_SEEDER
 *
 * Output: HOOK_INIT_HASH=0x... (set this in keeper env as CHAIN_<X>_HOOK_INIT_HASH)
 *
 * The keeper uses this hash to predict hook CREATE2 addresses and mine valid salts.
 * Run (no broadcast): forge script script/ComputeHookInitHash.s.sol --rpc-url $RPC
 */
contract ComputeHookInitHash is Script {

    function run() external view {
        address pm          = vm.envAddress("PM_ADDRESS");
        address feeVault    = vm.envAddress("FEE_VAULT");
        address buyback     = vm.envAddress("BUYBACK");
        address rewards     = vm.envAddress("REWARDS");
        address platform    = vm.envAddress("PLATFORM_WALLET");
        address factory     = vm.envAddress("FACTORY");
        address autoLp      = vm.envAddress("AUTO_LP_SEEDER");

        bytes memory initcode = abi.encodePacked(
            type(MultiPoolsHook).creationCode,
            abi.encode(
                IPoolManager(pm),
                MultiPoolsFeeVault(payable(feeVault)),
                BuybackBurner(payable(buyback)),
                RewardsDistributor(payable(rewards)),
                platform,
                factory,
                autoLp
            )
        );

        bytes32 initHash = keccak256(initcode);

        console.log("# Hook init hash for chain", block.chainid);
        console.logBytes32(initHash);
        console.log("# Set in keeper:");
        console.log("#   CHAIN_ETH_HOOK_INIT_HASH=  (if chain 1)");
        console.log("#   CHAIN_BASE_HOOK_INIT_HASH= (if chain 8453)");
        console.log("#   CHAIN_RBH_HOOK_INIT_HASH=  (if chain 4663)");
    }
}
