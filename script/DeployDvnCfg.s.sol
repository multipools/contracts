// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "../src/DvnConfigurator.sol";

/**
 * @notice Deploy a fresh DvnConfigurator with the corrected DvnConfigLib
 *         (MULTIPOOLS_DVN = V2.1 address 0x5C9e...0000 instead of old V8 0x5dB1...).
 *
 * Run once per chain:
 *   forge script script/DeployDvnCfg.s.sol --rpc-url $ETH_RPC   --broadcast --private-key $KEEPER_PRIVATE_KEY
 *   forge script script/DeployDvnCfg.s.sol --rpc-url $BASE_RPC  --broadcast --private-key $KEEPER_PRIVATE_KEY
 *   forge script script/DeployDvnCfg.s.sol --rpc-url $RBH_RPC   --broadcast --private-key $KEEPER_PRIVATE_KEY --gas-limit 30000000
 */
contract DeployDvnCfg is Script {
    function lzEndpoint() internal view returns (address) {
        if (block.chainid == 1 || block.chainid == 8453) return 0x1a44076050125825900e736c501f859c50fE728c;
        if (block.chainid == 4663)                       return 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
        revert("DeployDvnCfg: unknown chain");
    }

    function run() external {
        vm.startBroadcast();
        DvnConfigurator cfg = new DvnConfigurator(lzEndpoint());
        vm.stopBroadcast();

        console.log("chain   :", block.chainid);
        console.log("DVN_CFG :", address(cfg));
    }
}
