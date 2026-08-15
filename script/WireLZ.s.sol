// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {MultiPoolsLZAdapter} from "../src/MultiPoolsLZAdapter.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";

/**
 * @notice Wire LayerZero peers between the three deployed LZAdapters and set adapter on factory.
 * @custom:url https://multipools.trade
 *
 * Required env vars:
 *   DEPLOYER_PRIVATE_KEY_V8  — factory/adapter owner
 *   FACTORY                  — this chain's MultiPoolsLaunchpadFactory
 *   ADAPTER                  — this chain's MultiPoolsLZAdapter
 *   PEER_ETH_ADAPTER         — adapter address on ETH
 *   PEER_BASE_ADAPTER        — adapter address on Base
 *   PEER_RBH_ADAPTER         — adapter address on RBH
 *
 * Run separately on each chain after all DeployAll + WireAll + adapter deployment.
 */
contract WireLZ is Script {

    uint32 constant ETH_EID  = 30101;
    uint32 constant BASE_EID = 30184;
    uint32 constant RBH_EID  = 30416;

    function run() external {
        uint256 pk       = vm.envUint("DEPLOYER_PRIVATE_KEY_V8");
        address factory  = vm.envAddress("FACTORY");
        address adp      = vm.envAddress("ADAPTER");
        address ethPeer  = vm.envAddress("PEER_ETH_ADAPTER");
        address basePeer = vm.envAddress("PEER_BASE_ADAPTER");
        address rbhPeer  = vm.envAddress("PEER_RBH_ADAPTER");

        MultiPoolsLZAdapter          a = MultiPoolsLZAdapter(adp);
        MultiPoolsLaunchpadFactory   f = MultiPoolsLaunchpadFactory(payable(factory));

        vm.startBroadcast(pk);

        // Connect adapter peers
        if (block.chainid != 1) {
            a.setPeer(ETH_EID,  _bytes32(ethPeer));
            console.log("setPeer ETH  ->", ethPeer);
        }
        if (block.chainid != 8453) {
            a.setPeer(BASE_EID, _bytes32(basePeer));
            console.log("setPeer Base ->", basePeer);
        }
        if (block.chainid != 4663) {
            a.setPeer(RBH_EID,  _bytes32(rbhPeer));
            console.log("setPeer RBH  ->", rbhPeer);
        }

        // Point factory at adapter
        f.setAdapter(adp);
        console.log("factory.setAdapter ->", adp);

        vm.stopBroadcast();
        console.log("LZ wired on chain", block.chainid);
    }

    function _bytes32(address a) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(a)));
    }
}
