// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "../src/SwapHelper.sol";

/**
 * Deploy SwapHelper to one chain.
 *
 * Usage (run once per chain):
 *   forge script contracts/script/DeploySwapHelper.s.sol \
 *     --rpc-url $RPC_URL \
 *     --broadcast \
 *     --sig "run(address)" <POOL_MANAGER_ADDRESS>
 */
contract DeploySwapHelper is Script {
    function run(address poolManager) external {
        uint256 pk = vm.envUint("DEPLOYER_PRIVATE_KEY_V4");
        vm.startBroadcast(pk);
        SwapHelper sh = new SwapHelper(IPoolManager(poolManager));
        vm.stopBroadcast();
        console.log("SwapHelper:", address(sh));
    }
}
