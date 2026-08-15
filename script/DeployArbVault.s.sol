// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "../src/ArbVault.sol";

/**
 * Deploy ArbVault to one chain.
 *
 * Usage (run once per chain):
 *
 *   # Ethereum
 *   forge script script/DeployArbVault.s.sol --rpc-url $ETH_RPC --broadcast --verify \
 *     --etherscan-api-key $ETHERSCAN_API_KEY -vvv
 *
 *   # Base
 *   forge script script/DeployArbVault.s.sol --rpc-url $BASE_RPC --broadcast --verify \
 *     --etherscan-api-key $BASESCAN_API_KEY  -vvv
 *
 *   # Robinhood Chain (no verification)
 *   forge script script/DeployArbVault.s.sol --rpc-url $RBH_RPC  --broadcast -vvv
 *
 * Env vars required:
 *   DEPLOYER_PRIVATE_KEY_V4  — deployer wallet
 *   PLATFORM_WALLET          — receives 0.1 % withdrawal fees
 */
contract DeployArbVault is Script {
    function run() external {
        address feeRecipient = vm.envAddress("PLATFORM_WALLET");
        address deployer     = vm.addr(vm.envUint("DEPLOYER_PRIVATE_KEY_V4"));

        console.log("Deploying ArbVault");
        console.log("  deployer      :", deployer);
        console.log("  feeRecipient  :", feeRecipient);

        vm.startBroadcast(vm.envUint("DEPLOYER_PRIVATE_KEY_V4"));
        ArbVault vault = new ArbVault(feeRecipient);
        vm.stopBroadcast();

        console.log("ArbVault deployed at:", address(vault));
        console.log("Set in keeper env  : ARB_VAULT_<CHAIN>=", address(vault));
        console.log("Set in frontend env: VITE_ARB_VAULT_<CHAIN>=", address(vault));
    }
}
