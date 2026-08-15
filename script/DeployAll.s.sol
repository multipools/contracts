// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";

import {MultiPoolsTokenFactory}    from "../src/MultiPoolsTokenFactory.sol";
import {MultiPoolsFeeVault}        from "../src/MultiPoolsFeeVault.sol";
import {RewardsDistributor}        from "../src/RewardsDistributor.sol";
import {MultiPoolsLiquiditySeeder} from "../src/MultiPoolsLiquiditySeeder.sol";
import {SwapHelper}                from "../src/SwapHelper.sol";
import {AutoLPSeeder}              from "../src/AutoLPSeeder.sol";
import {BuybackBurner}             from "../src/BuybackBurner.sol";
import {MultiPoolsLaunchpadFactory} from "../src/MultiPoolsLaunchpadFactory.sol";
import {MultiPoolsKeeperProxy}     from "../src/MultiPoolsKeeperProxy.sol";
import {MultiPoolsTokenLocker}     from "../src/MultiPoolsTokenLocker.sol";
import {ArbVault}                  from "../src/ArbVault.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

/**
 * @notice Deploy all MultiPools contracts to a single chain.
 * @custom:url https://multipools.trade
 *
 * Required env vars:
 *   DEPLOYER_PRIVATE_KEY_V8  — deployer private key (wallet V8; factory ends in 0000)
 *   PM_ADDRESS               — Uniswap v4 PoolManager address on this chain
 *   PLATFORM_WALLET          — fee recipient / platform address
 *   KEEPER_ADDRESS           — keeper EOA address (submitter for KeeperProxy)
 *
 * Deploy order is fixed so MultiPoolsLaunchpadFactory lands at deployer nonce 7.
 * Run: forge script script/DeployAll.s.sol --rpc-url $RPC --broadcast --verify
 */
contract DeployAll is Script {

    function run() external {
        uint256 pk       = vm.envUint("DEPLOYER_PRIVATE_KEY_V8");
        address deployer = vm.addr(pk);
        address pm       = vm.envAddress("PM_ADDRESS");
        address platform = vm.envAddress("PLATFORM_WALLET");
        address keeper   = vm.envAddress("KEEPER_ADDRESS");

        vm.startBroadcast(pk);

        // ── nonce 0 ──────────────────────────────────────────────────────────
        MultiPoolsTokenFactory tokenFactory = new MultiPoolsTokenFactory();

        // ── nonce 1 ──────────────────────────────────────────────────────────
        MultiPoolsFeeVault feeVault = new MultiPoolsFeeVault(platform);

        // ── nonce 2 ──────────────────────────────────────────────────────────
        RewardsDistributor rewards = new RewardsDistributor();

        // ── nonce 3 ──────────────────────────────────────────────────────────
        MultiPoolsLiquiditySeeder seeder = new MultiPoolsLiquiditySeeder(
            IPoolManager(pm)
        );

        // ── nonce 4 ──────────────────────────────────────────────────────────
        SwapHelper swapHelper = new SwapHelper(IPoolManager(pm));

        // ── nonce 5 ──────────────────────────────────────────────────────────
        AutoLPSeeder autoLpSeeder = new AutoLPSeeder(
            IPoolManager(pm),
            feeVault
        );

        // ── nonce 6 ──────────────────────────────────────────────────────────
        BuybackBurner buyback = new BuybackBurner(
            address(swapHelper),
            platform
        );

        // ── nonce 7 — Factory implementation (UUPS, no constructor args) ───────
        // NOTE: V2.1 uses UUPS proxy pattern. This script deploys the implementation.
        // Factory proxy is deployed separately from V21_PROXY wallet.
        MultiPoolsLaunchpadFactory factoryImpl = new MultiPoolsLaunchpadFactory();

        // ── nonce 8 ──────────────────────────────────────────────────────────
        MultiPoolsKeeperProxy keeperProxy = new MultiPoolsKeeperProxy(keeper);

        // ── nonce 9 ──────────────────────────────────────────────────────────
        MultiPoolsTokenLocker locker = new MultiPoolsTokenLocker();

        // ── nonce 10 ─────────────────────────────────────────────────────────
        ArbVault arbVault = new ArbVault(platform);

        vm.stopBroadcast();

        // ── Output ────────────────────────────────────────────────────────────
        console.log("# Deployed on chain", block.chainid);
        console.log("TOKEN_FACTORY=", address(tokenFactory));
        console.log("FEE_VAULT=",     address(feeVault));
        console.log("REWARDS=",       address(rewards));
        console.log("SEEDER=",        address(seeder));
        console.log("SWAP_HELPER=",   address(swapHelper));
        console.log("AUTO_LP_SEEDER=",address(autoLpSeeder));
        console.log("BUYBACK=",       address(buyback));
        console.log("FACTORY_IMPL=",   address(factoryImpl));
        console.log("KEEPER_PROXY=",  address(keeperProxy));
        console.log("LOCKER=",        address(locker));
        console.log("ARB_VAULT=",     address(arbVault));
        console.log("DEPLOYER=",      deployer);
    }
}
