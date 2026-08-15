// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  UpgradeFactory.s.sol
 * @notice Deploy a new MultiPoolsLaunchpadFactory implementation, upgrade
 *         the UUPS proxy, then call setPlatform() so the 0.0025 ETH launch
 *         fee is redirected to the LAUNCH_PRIVATE_KEY wallet.
 *
 * Two separate txs are required because upgradeToAndCall forwards data via
 * address(this).call — msg.sender becomes the proxy, failing onlyAuth on
 * setPlatform. Sending them as sequential broadcast txs from the keeper wallet
 * keeps msg.sender = LAUNCH_PRIVATE_KEY for both.
 *
 * Run on each chain:
 *   forge script script/UpgradeFactory.s.sol:UpgradeFactory \
 *     --rpc-url $ETH_RPC_HTTP  --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 1
 *
 *   forge script script/UpgradeFactory.s.sol:UpgradeFactory \
 *     --rpc-url $BASE_RPC_HTTP --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 8453
 *
 *   forge script script/UpgradeFactory.s.sol:UpgradeFactory \
 *     --rpc-url $CHAIN_RBH_RPC_HTTP --private-key $LAUNCH_PRIVATE_KEY --broadcast --chain 4663 \
 *     --gas-limit 30000000
 */

import {Script, console} from "forge-std/Script.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";

address constant FACTORY_PROXY = 0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000;
/// @dev LAUNCH_PRIVATE_KEY wallet — new platform (launch fee recipient)
address constant LAUNCH_WALLET = 0x60D28f3b05F84aA7b01AA866b87F7414a4110000;

contract UpgradeFactory is Script {
    function run() external {
        vm.startBroadcast();

        // Tx 1: Deploy new factory implementation (constructor sets owner=address(1),
        //        state lives in the proxy storage so this is just bytecode).
        MultiPoolsLaunchpadFactory newImpl = new MultiPoolsLaunchpadFactory();
        console.log("New impl:", address(newImpl));

        // Tx 2: Upgrade proxy to new impl (empty data — no re-initializer needed).
        // onlyAuth passes because msg.sender = LAUNCH_PRIVATE_KEY = factory.keeper.
        MultiPoolsLaunchpadFactory proxy = MultiPoolsLaunchpadFactory(payable(FACTORY_PROXY));
        proxy.upgradeToAndCall(address(newImpl), "");
        console.log("Proxy upgraded. Chain:", block.chainid);

        // Tx 3: Set platform to the LAUNCH_PRIVATE_KEY wallet so the 0.0025 ETH
        // launch fee goes there instead of the old platform wallet.
        // msg.sender = LAUNCH_PRIVATE_KEY = keeper → onlyAuth passes.
        proxy.setPlatform(LAUNCH_WALLET);
        console.log("platform set to LAUNCH_WALLET:", LAUNCH_WALLET);

        vm.stopBroadcast();
    }
}
