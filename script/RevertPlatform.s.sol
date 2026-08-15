// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  RevertPlatform.s.sol
 * @notice Revert factory.platform back to the original platform wallet so that
 *         hook CREATE2 initcode hashes match all pre-mined hookSalts.
 *
 *   forge script script/RevertPlatform.s.sol:RevertPlatform \
 *     --rpc-url $ETH_RPC_HTTP  --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 1
 *
 *   forge script script/RevertPlatform.s.sol:RevertPlatform \
 *     --rpc-url $BASE_RPC_HTTP --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 8453
 *
 *   forge script script/RevertPlatform.s.sol:RevertPlatform \
 *     --rpc-url $CHAIN_RBH_RPC_HTTP --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 4663 \
 *     --gas-limit 30000000
 */

import {Script, console} from "forge-std/Script.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";

address constant FACTORY_PROXY    = 0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000;
address constant ORIGINAL_PLATFORM = 0x9a49e6ce66a55f4f558Eb1ED650809B10CbB0000;

contract RevertPlatform is Script {
    function run() external {
        vm.startBroadcast();
        MultiPoolsLaunchpadFactory(payable(FACTORY_PROXY)).setPlatform(ORIGINAL_PLATFORM);
        console.log("platform restored to:", ORIGINAL_PLATFORM, "on chain:", block.chainid);
        vm.stopBroadcast();
    }
}
