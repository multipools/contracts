// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  WireV21.s.sol
 * @notice Wire the V2.1 factory proxy to all existing shared contracts.
 *         Assumes:
 *           - FeeVault, AutoLPSeeder, BuybackBurner already deployed (shared)
 *           - Factory proxy + adapters are deployed and address known
 *           - PLATFORM_WALLET holds the FeeVault/BuybackBurner admin key
 *
 * Run from each chain separately.
 * Set env vars: FACTORY_PROXY, ADAPTER_ETH, ADAPTER_BASE, ADAPTER_RBH, KEEPER_ADDRESS,
 *               FEE_VAULT, AUTO_LP_SEEDER, BUYBACK_BURNER, PLATFORM_WALLET.
 *
 * Wiring checklist per chain (done by this script):
 *   [1] feeVault.setFactory(proxy)
 *   [2] autoLpSeeder.setFactory(proxy)          (if applicable)
 *   [3] buybackBurner.setFactory(proxy)         (if applicable)
 *   [4] factory.setKeeper(keeper)
 *   [5] factory.setAdapter(localAdapter)
 *   [6] adapter.setPeer(eid1, addr1)  × 2
 *   [7] dvn.addSigner() or dvn.setDvnSigner()  — done separately
 *
 * Usage:
 *   forge script script/WireV21.s.sol:WireV21 \
 *     --rpc-url $ETH_RPC_URL --private-key $PLATFORM_PRIVATE_KEY --broadcast --chain 1
 *
 * NOTE: Steps 1-3 need PLATFORM_WALLET (admin of shared contracts).
 *       Steps 4-6 can be done with the V21 proxy deployer (Wallet #2) as owner.
 *       Run in two passes: first with PLATFORM_PRIVATE_KEY, then with DEPLOYER_PRIVATE_KEY_V21_PROXY.
 */

import {Script, console} from "forge-std/Script.sol";

import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";
import {MultiPoolsLZAdapter}        from "../src/MultiPoolsLZAdapter.sol";
import {MultiPoolsFeeVault}         from "../src/MultiPoolsFeeVault.sol";

// ── Minimal shared-contract interfaces (only setFactory) ─────────────────────

interface IFactoryConsumer {
    function setFactory(address) external;
}

// ── EIDs ─────────────────────────────────────────────────────────────────────

function localEid() view returns (uint32) {
    uint256 cid = block.chainid;
    if (cid == 1)    return 30101;
    if (cid == 8453) return 30184;
    if (cid == 4663) return 30416;
    revert("WireV21: unknown chain");
}

function remoteEids() view returns (uint32 eid1, uint32 eid2) {
    uint256 cid = block.chainid;
    if (cid == 1)    return (30184, 30416);
    if (cid == 8453) return (30101, 30416);
    if (cid == 4663) return (30101, 30184);
    revert("WireV21: unknown chain");
}

// ─────────────────────────────────────────────────────────────────────────────
// Pass 1 — run with PLATFORM_PRIVATE_KEY (admin of shared contracts)
// ─────────────────────────────────────────────────────────────────────────────

contract WireV21Platform is Script {
    function run() external {
        address proxy      = vm.envAddress("V21_FACTORY_PROXY");
        address feeVault   = vm.envAddress("FEE_VAULT");
        address buyback    = vm.envAddress("BUYBACK_BURNER");

        vm.startBroadcast();
        IFactoryConsumer(feeVault).setFactory(proxy);
        // AutoLPSeeder does not have setFactory — keeper calls it directly.
        IFactoryConsumer(buyback).setFactory(proxy);
        vm.stopBroadcast();

        console.log("# Wire Pass 1 done on chain", block.chainid);
        console.log("feeVault.setFactory =>", proxy);
        console.log("buyback.setFactory =>", proxy);
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pass 2 — run with DEPLOYER_PRIVATE_KEY_V21_PROXY (owner of factory proxy)
// ─────────────────────────────────────────────────────────────────────────────

contract WireV21Factory is Script {
    function run() external {
        address proxy       = vm.envAddress("V21_FACTORY_PROXY");
        address keeper      = vm.envAddress("KEEPER_ADDRESS");
        address swapHelper  = vm.envAddress("SWAP_HELPER");
        address localAdapt  = vm.envAddress("V21_ADAPTER");

        // Peer adapters on the other two chains (same nonce, same wallet → same address all chains)
        // If all 3 adapters have the same address, we just need to setPeer twice.
        address adapterAddr = localAdapt; // adapter address is same on all chains (CREATE from same wallet nonce 1)

        MultiPoolsLaunchpadFactory f = MultiPoolsLaunchpadFactory(payable(proxy));
        MultiPoolsLZAdapter adapt    = MultiPoolsLZAdapter(localAdapt);

        (uint32 eid1, uint32 eid2) = remoteEids();

        vm.startBroadcast();

        f.setKeeper(keeper);
        f.setSwapHelper(swapHelper);
        f.setAdapter(localAdapt);

        // setPeer: tell this adapter the address of its counterparts on remote chains.
        // Since adapters are deployed from the same wallet at nonce 1 on all chains,
        // they all share the same address.
        bytes32 peerBytes = bytes32(uint256(uint160(adapterAddr)));
        adapt.setPeer(eid1, peerBytes);
        adapt.setPeer(eid2, peerBytes);

        vm.stopBroadcast();

        console.log("# Wire Pass 2 done on chain", block.chainid);
        console.log("keeper =>", keeper);
        console.log("adapter =>", localAdapt);
        console.log("peers set for eids", eid1, eid2);
    }
}
