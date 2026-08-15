// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import {MultiPoolsExecutor} from "../src/MultiPoolsExecutor.sol";

/**
 * @notice Deploy MultiPoolsExecutor to ETH, Base, and Robinhood Chain.
 *
 *  DEPLOYMENT DETAILS
 *  ──────────────────
 *  Deployer : DEPLOYER_PRIVATE_KEY_EXEC (mined — executor ends 0000)
 *  Nonce    : 0  (first tx from this wallet)
 *  Owner    : deployer wallet 0xAF8fC865Fcdc4Fc2d877377715c97955Fd1F0025
 *
 *  Because the same deployer wallet (nonce 0) is used on all three chains,
 *  and the constructor is empty (Ownable sets owner = msg.sender),
 *  the deployed address will be IDENTICAL on ETH, Base, and RBH:
 *  0x8673aFB1196d09F09957F25BFBC939152b4E0000
 *
 *  REQUIRED ENV VARS
 *  ─────────────────
 *    DEPLOYER_PRIVATE_KEY_EXEC   deployer wallet private key
 *
 *  RUN (after funding wallet 0xAF8fC865...F0025 on all 3 chains)
 *  ─────────────────────────────────────────────────────────────
 *    forge script script/DeployExecutor.s.sol \
 *      --rpc-url $ETH_RPC \
 *      --broadcast --verify
 */
contract DeployExecutor is Script {
    function run() external {
        vm.startBroadcast();

        MultiPoolsExecutor executor = new MultiPoolsExecutor();

        vm.stopBroadcast();

        console.log("=========================================");
        console.log("MultiPoolsExecutor DEPLOYED");
        console.log("Chain ID: ", block.chainid);
        console.log("Address:  ", address(executor));
        console.log("Owner:    ", executor.owner());
        console.log("=========================================");
        console.log("");
        console.log("Set in keeper enforcedOptions config:");
        if (block.chainid == 1) {
            console.log("  ETH_EXECUTOR =", address(executor));
        } else if (block.chainid == 8453) {
            console.log("  BASE_EXECUTOR =", address(executor));
        } else if (block.chainid == 4663) {
            console.log("  RBH_EXECUTOR =", address(executor));
        }
    }
}
