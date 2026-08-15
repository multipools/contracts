// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  DeployV21.s.sol
 * @notice V2.1 two-wallet UUPS deploy sequence.
 *
 * Wallet #1  (DEPLOYER_PRIVATE_KEY_V21 — 0x0F70...Df679):
 *   nonce 0 → MultiPoolsDVN         0x5C9e2fBE672D29562A955B7B7cb11c804f460000
 *   nonce 1 → DvnConfigurator       (per-chain lzEndpoint)
 *   nonce 2 → FactoryImpl           (UUPS implementation, same all chains)
 *
 * Wallet #2  (DEPLOYER_PRIVATE_KEY_V21_PROXY — 0xDd8F...3810):
 *   nonce 0 → FactoryProxy          0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000
 *   nonce 1 → MultiPoolsLZAdapter
 *
 * Usage (run on ETH, Base, RBH — 6 total):
 *   forge script script/DeployV21.s.sol:DeployV21Wallet1 \
 *     --rpc-url $ETH_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY_V21 --broadcast --chain 1
 *
 *   forge script script/DeployV21.s.sol:DeployV21Wallet2 \
 *     --rpc-url $ETH_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY_V21_PROXY --broadcast --chain 1
 */

import {Script, console} from "forge-std/Script.sol";
import {ERC1967Proxy}    from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

import {MultiPoolsDVN}              from "../src/MultiPoolsDVN.sol";
import {DvnConfigurator}            from "../src/DvnConfigurator.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";
import {MultiPoolsLZAdapter}        from "../src/MultiPoolsLZAdapter.sol";

import {MultiPoolsTokenFactory}     from "../src/MultiPoolsTokenFactory.sol";
import {MultiPoolsFeeVault}         from "../src/MultiPoolsFeeVault.sol";
import {MultiPoolsLiquiditySeeder}  from "../src/MultiPoolsLiquiditySeeder.sol";
import {AutoLPSeeder}               from "../src/AutoLPSeeder.sol";
import {BuybackBurner}              from "../src/BuybackBurner.sol";
import {RewardsDistributor}         from "../src/RewardsDistributor.sol";
import {IPoolManager}               from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

// ── Chain-specific LZ endpoints ──────────────────────────────────────────────

function lzEndpointForChain(uint256 chainId) pure returns (address) {
    if (chainId == 1 || chainId == 8453) return 0x1a44076050125825900e736c501f859c50fE728c;
    if (chainId == 4663)                 return 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
    revert("DeployV21: unknown chain");
}

// ─────────────────────────────────────────────────────────────────────────────
// WALLET 1: DVN + DvnConfigurator + FactoryImpl
// ─────────────────────────────────────────────────────────────────────────────

contract DeployV21Wallet1 is Script {
    function run() external {
        address keeper    = vm.envAddress("KEEPER_ADDRESS");
        address dvnSigner = vm.envAddress("DVN_SIGNER_ADDRESS");
        address lzEp      = lzEndpointForChain(block.chainid);

        vm.startBroadcast();

        // nonce 0 — MultiPoolsDVN (0x5C9e...0000 on all chains)
        address[] memory dvnSigners = new address[](1);
        dvnSigners[0] = dvnSigner;
        MultiPoolsDVN dvn = new MultiPoolsDVN(dvnSigners, keeper);

        // nonce 1 — DvnConfigurator (same CREATE addr all chains; different state per chain)
        DvnConfigurator dvnCfg = new DvnConfigurator(lzEp);

        // nonce 2 — FactoryImpl (UUPS implementation, no constructor args)
        MultiPoolsLaunchpadFactory factoryImpl = new MultiPoolsLaunchpadFactory();

        vm.stopBroadcast();

        console.log("# chain", block.chainid);
        console.log("DVN=",          address(dvn));
        console.log("DVN_CFG=",      address(dvnCfg));
        console.log("FACTORY_IMPL=", address(factoryImpl));
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// WALLET 2: FactoryProxy + LZAdapter
// ─────────────────────────────────────────────────────────────────────────────

contract DeployV21Wallet2 is Script {
    function run() external {
        address keeper     = vm.envAddress("KEEPER_ADDRESS");
        address platform   = vm.envAddress("PLATFORM_WALLET");
        address factoryImpl       = vm.envAddress("V21_FACTORY_IMPL");
        address dvnConfigurator   = vm.envAddress("V21_DVN_CFG");
        address poolManager       = vm.envAddress("POOL_MANAGER");
        address tokenFactory      = vm.envAddress("TOKEN_FACTORY");
        address feeVault          = vm.envAddress("FEE_VAULT");
        address seeder            = vm.envAddress("SEEDER");
        address autoLpSeeder      = vm.envAddress("AUTO_LP_SEEDER");
        address buybackBurner     = vm.envAddress("BUYBACK_BURNER");
        address rewardsDistributor = vm.envAddress("REWARDS_DISTRIBUTOR");

        bytes memory initData = abi.encodeCall(
            MultiPoolsLaunchpadFactory.initialize,
            (
                IPoolManager(poolManager),
                MultiPoolsTokenFactory(tokenFactory),
                MultiPoolsFeeVault(payable(feeVault)),
                MultiPoolsLiquiditySeeder(seeder),
                AutoLPSeeder(payable(autoLpSeeder)),
                BuybackBurner(payable(buybackBurner)),
                RewardsDistributor(payable(rewardsDistributor)),
                platform,
                dvnConfigurator
            )
        );

        vm.startBroadcast();

        // nonce 0 — FactoryProxy (0x61A4...0000 on all chains)
        ERC1967Proxy proxy = new ERC1967Proxy(factoryImpl, initData);

        // nonce 1 — MultiPoolsLZAdapter
        MultiPoolsLZAdapter adapter = new MultiPoolsLZAdapter(address(proxy), keeper);

        vm.stopBroadcast();

        console.log("# chain", block.chainid);
        console.log("FACTORY_PROXY=", address(proxy));
        console.log("ADAPTER=",       address(adapter));
    }
}
