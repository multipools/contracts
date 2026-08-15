// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "../src/MultiPoolsDVN.sol";

/**
 * @notice Deploy MultiPoolsDVN V2 — per-route signer isolation.
 *
 * Each chain registers exactly the 2 route-keeper wallets that send verifyAndCommit()
 * txs TO that chain.  One wallet per route direction; zero wallet sharing.
 *
 *   ETH  dest ← RBH→ETH (KEEPER_PK_RBH_ETH)  + Base→ETH (KEEPER_PK_BASE_ETH)
 *   Base dest ← ETH→Base (KEEPER_PK_ETH_BASE) + RBH→Base (KEEPER_PK_RBH_BASE)
 *   RBH  dest ← ETH→RBH (KEEPER_PK_ETH_RBH)  + Base→RBH (KEEPER_PK_BASE_RBH)
 *
 * Run once per chain (set MULTIPOOLS_DVN_ADDR env var to output after each deploy):
 *
 *   forge script script/DeployDvnV2.s.sol \
 *     --rpc-url $ETH_RPC  --broadcast --private-key $DEPLOYER_PRIVATE_KEY_V4
 *
 *   forge script script/DeployDvnV2.s.sol \
 *     --rpc-url $BASE_RPC --broadcast --private-key $DEPLOYER_PRIVATE_KEY_V4
 *
 *   forge script script/DeployDvnV2.s.sol \
 *     --rpc-url $RBH_RPC  --broadcast --private-key $DEPLOYER_PRIVATE_KEY_V4 \
 *     --gas-limit 30000000
 */
contract DeployDvnV2 is Script {

    // Platform / keeper admin wallet — LAUNCH_PRIVATE_KEY (same address all chains)
    address constant PLATFORM_KEEPER = 0x60D28f3b05F84aA7b01AA866b87F7414a4110000;

    // ── ETH dest: packets arriving at ETH mainnet ────────────────────────────
    // Route RBH→ETH:  KEEPER_PK_RBH_ETH
    // Route Base→ETH: KEEPER_PK_BASE_ETH
    function ethSigners() internal pure returns (address[] memory s) {
        s = new address[](2);
        s[0] = 0x935C568ecfc37CFb449c06F59A99671BcC720000; // KEEPER_PK_RBH_ETH
        s[1] = 0xD251f0a8Add55EB91251E3c887855c88f2A10000; // KEEPER_PK_BASE_ETH
    }

    // ── Base dest: packets arriving at Base ──────────────────────────────────
    // Route ETH→Base: KEEPER_PK_ETH_BASE
    // Route RBH→Base: KEEPER_PK_RBH_BASE
    function baseSigners() internal pure returns (address[] memory s) {
        s = new address[](2);
        s[0] = 0xB4904933304f9180b5797E1A08f6ED8F7BD80000; // KEEPER_PK_ETH_BASE
        s[1] = 0x525Af557724F1aEa7F153F2eA23CEd4d73bD0000; // KEEPER_PK_RBH_BASE
    }

    // ── RBH dest: packets arriving at Robinhood Chain ────────────────────────
    // Route ETH→RBH:  KEEPER_PK_ETH_RBH
    // Route Base→RBH: KEEPER_PK_BASE_RBH
    function rbhSigners() internal pure returns (address[] memory s) {
        s = new address[](2);
        s[0] = 0x806797cF2458800351f6eA5568D555fD6ecf0000; // KEEPER_PK_ETH_RBH
        s[1] = 0x26b5DFE4F3c9C3C631eb326e428a44eAcbE50000; // KEEPER_PK_BASE_RBH
    }

    function chainSigners() internal view returns (address[] memory) {
        uint256 cid = block.chainid;
        if (cid == 1)    return ethSigners();
        if (cid == 8453) return baseSigners();
        if (cid == 4663) return rbhSigners();
        revert("DeployDvnV2: unknown chain");
    }

    function run() external {
        address[] memory signers = chainSigners();

        vm.startBroadcast();
        MultiPoolsDVN dvn = new MultiPoolsDVN(signers, PLATFORM_KEEPER);
        vm.stopBroadcast();

        console.log("=== MultiPoolsDVN V2 deployed ===");
        console.log("chain         :", block.chainid);
        console.log("DVN address   :", address(dvn));
        console.log("keeper        :", PLATFORM_KEEPER);
        for (uint256 i = 0; i < signers.length; i++) {
            console.log("signer[%d]    :", i, signers[i]);
        }
        console.log("");
        console.log("Next: set MULTIPOOLS_DVN_ADDR=<above address> in Replit Secrets");
        console.log("Then: run scripts/migrate-dvn-config.mjs to update all 35 token ULN configs");
    }
}
