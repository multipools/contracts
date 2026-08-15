// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test}          from "forge-std/Test.sol";
import {IPoolManager}  from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}       from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency}      from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}        from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {toBalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {MultiPoolsHook}        from "../../src/MultiPoolsHook.sol";
import {MultiPoolsFeeVault}    from "../../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}         from "../../src/BuybackBurner.sol";
import {RewardsDistributor}    from "../../src/RewardsDistributor.sol";
import {MultiPoolsToken}       from "../../src/MultiPoolsToken.sol";
import {MockPoolManager}       from "../../mocks/MockPoolManager.sol";

contract MockLZEndpoint {
    function setDelegate(address) external {}
    fallback() external {}
}

contract FullScenarioTest is Test {
    using PoolIdLibrary for PoolKey;

    MockPoolManager    pm;
    MultiPoolsFeeVault vault;
    BuybackBurner      buyback;
    RewardsDistributor rewards;
    MultiPoolsHook     hook;
    MultiPoolsToken    token;

    address platform   = makeAddr("platform");
    address creator    = makeAddr("creator");
    address factory    = address(this);
    address autoLpAddr = makeAddr("autoLpSeeder");
    address swapHelper = makeAddr("swapHelper");
    address alice      = makeAddr("alice");

    PoolKey  key;
    bytes32  pid;

    address constant RBH_EP = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;

    uint256 constant SWAP_FEE_BPS      = 100;  // 1%
    uint256 constant CREATOR_SHARE_BPS = 5000; // 50% of fee (of 9000)
    uint256 constant BUYBACK_SHARE_BPS = 1500;
    uint256 constant REWARDS_SHARE_BPS = 1500;
    uint256 constant PLATFORM_SHARE_BPS = 1000;

    function setUp() public {
        vm.etch(RBH_EP, address(new MockLZEndpoint()).code);

        pm      = new MockPoolManager();
        vault   = new MultiPoolsFeeVault(platform);
        buyback = new BuybackBurner(swapHelper, platform);
        rewards = new RewardsDistributor();

        hook = new MultiPoolsHook(
            IPoolManager(address(pm)),
            vault, buyback, rewards,
            platform, factory, autoLpAddr
        );

        vault.setFactory(address(this));
        vault.authorizeHook(address(hook));
        buyback.setFactory(address(this));

        token = new MultiPoolsToken("ScenarioToken", "SCN", "gm", creator, factory);
        token.preSeed(address(this), 42_000_000_000e18);

        key = PoolKey({
            currency0:   Currency.wrap(address(0)),
            currency1:   Currency.wrap(address(token)),
            fee:         0,
            tickSpacing: 60,
            hooks:       IHooks(address(hook))
        });
        pid = PoolId.unwrap(key.toId());

        hook.registerPool(
            pid, creator, address(token),
            SWAP_FEE_BPS,
            CREATOR_SHARE_BPS, BUYBACK_SHARE_BPS,
            REWARDS_SHARE_BPS, PLATFORM_SHARE_BPS,
            block.timestamp, false
        );
        buyback.registerPool(pid, address(token));

        // Seed LP
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
    }

    // ── Full scenario: swap → accrue → claim ─────────────────────────────────

    function test_scenario_buySwap_fee_accrues_to_creator() public {
        uint256 ethIn = 1 ether;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 expectedFee     = ethIn * SWAP_FEE_BPS / 10_000;
        uint256 expectedCreator = expectedFee * CREATOR_SHARE_BPS / 10_000;
        assertApproxEqAbs(vault.pendingCreator(pid, creator), expectedCreator, 10);
    }

    function test_scenario_sellSwap_fee_accrues() public {
        uint256 ethOut = 1 ether;
        vm.deal(address(this), ethOut);
        pm.simulateSellSwap{value: ethOut}(alice, key, 1_000_000e18, ethOut);

        uint256 expected = ethOut * SWAP_FEE_BPS / 10_000 * CREATOR_SHARE_BPS / 10_000;
        assertApproxEqAbs(vault.pendingCreator(pid, creator), expected, 10);
    }

    function test_scenario_creator_claim() public {
        uint256 ethIn = 1 ether;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 pending = vault.pendingCreator(pid, creator);
        assertGt(pending, 0);

        uint256 before = creator.balance;
        vm.prank(creator);
        vault.claimCreator(pid);
        assertEq(creator.balance - before, pending);
    }

    function test_scenario_rewards_accumulate_and_claim() public {
        // Transfer tokens to alice so she has a balance
        uint256 aliceTokens = 1_000_000e18;
        token.transfer(alice, aliceTokens);

        // Settle alice's reward baseline
        vm.prank(alice);
        rewards.claim(address(token));

        // Add rewards
        vm.deal(address(this), 1 ether);
        rewards.addRewards{value: 1 ether}(address(token));

        uint256 earned = rewards.earned(address(token), alice);
        assertGt(earned, 0);

        uint256 before = alice.balance;
        vm.prank(alice);
        rewards.claim(address(token));
        assertApproxEqAbs(alice.balance - before, earned, 10);
    }

    function test_scenario_lp_locked_after_seed() public {
        vm.prank(address(pm));
        vm.expectRevert("Hook: LP locked");
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
    }

    function test_scenario_remove_lp_always_reverts() public {
        vm.prank(address(pm));
        vm.expectRevert("MultiPools: LP locked forever");
        hook.beforeRemoveLiquidity(address(this), key, _mlp(), "");
    }

    function _mlp() internal pure returns (ModifyLiquidityParams memory) {
        return ModifyLiquidityParams({ tickLower: -887220, tickUpper: 887220, liquidityDelta: 1, salt: bytes32(0) });
    }

    receive() external payable {}
}
