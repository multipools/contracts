// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title FullScenario — E2E test for MultiPools launchpad.
 * @notice Tests the complete lifecycle of a single launch:
 *   1. Register pool, seed LP (locked forever after)
 *   2. Exact-input BUY → 1% fee routed to creator/buyback/rewards/autoLp/platform
 *   3. SELL → 1% fee routed the same way
 *   4. Creator claims accumulated fees
 *   5. LP cannot be added or removed after seed
 *   6. Two independent pools — fees isolated
 * @custom:url https://multipools.trade
 */

import {Test, console}  from "forge-std/Test.sol";
import {IPoolManager}   from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}        from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency}       from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}         from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {toBalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {MultiPoolsHook}        from "../../src/MultiPoolsHook.sol";
import {MultiPoolsFeeVault}    from "../../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}         from "../../src/BuybackBurner.sol";
import {RewardsDistributor}    from "../../src/RewardsDistributor.sol";
import {MockPoolManager}       from "../../mocks/MockPoolManager.sol";

contract FakeToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function transfer(address to, uint256 amt) external returns (bool) {
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt; return true;
    }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        allowance[from][msg.sender] -= amt; balanceOf[from] -= amt; balanceOf[to] += amt; return true;
    }
    function approve(address sp, uint256 amt) external returns (bool) {
        allowance[msg.sender][sp] = amt; return true;
    }
    function totalSupply() external pure returns (uint256) { return 69_000_000_000e18; }
}

contract FullScenarioTest is Test {
    using PoolIdLibrary for PoolKey;

    address creator    = makeAddr("Creator");
    address platform   = makeAddr("Platform");
    address factory    = address(this);
    address autoLpAddr = makeAddr("autoLpSeeder");
    address swapHelper = makeAddr("swapHelper");
    address alice      = makeAddr("Alice");
    address bob        = makeAddr("Bob");

    MockPoolManager    pm;
    MultiPoolsFeeVault vault;
    BuybackBurner      buyback;
    RewardsDistributor rewards;
    MultiPoolsHook     hook;
    FakeToken          token;

    PoolKey key;
    bytes32 poolId;

    uint256 constant SUPPLY           = 42_000_000_000e18;
    uint256 constant SWAP_FEE_BPS     = 100;    // 1%
    uint256 constant CREATOR_SHARE    = 5_000;  // 50% of fee split (of 9000)
    uint256 constant BUYBACK_SHARE    = 2_000;
    uint256 constant REWARDS_SHARE    = 1_000;
    uint256 constant PLATFORM_SHARE   = 1_000;
    // Platform gets 1000/9000 of fee; autolp gets remaining 0/9000 = 0

    function setUp() public {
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

        token = new FakeToken();
        token.mint(address(pm), SUPPLY);

        key = PoolKey({
            currency0:   Currency.wrap(address(0)),
            currency1:   Currency.wrap(address(token)),
            fee:         0,
            tickSpacing: 60,
            hooks:       IHooks(address(hook))
        });
        poolId = PoolId.unwrap(key.toId());

        buyback.registerPool(poolId, address(token));

        hook.registerPool(
            poolId, creator, address(token),
            SWAP_FEE_BPS,
            CREATOR_SHARE, BUYBACK_SHARE, REWARDS_SHARE, PLATFORM_SHARE,
            block.timestamp, false
        );

        // Seed LP
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
    }

    // ── Full lifecycle ─────────────────────────────────────────────────────────

    function test_lp_locked_after_seed() public {
        vm.prank(address(pm));
        vm.expectRevert("Hook: LP locked");
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
    }

    function test_lp_remove_always_reverts() public {
        vm.prank(address(pm));
        vm.expectRevert("MultiPools: LP locked forever");
        hook.beforeRemoveLiquidity(address(this), key, _mlp(), "");
    }

    function test_buy_accrues_creator_fee() public {
        uint256 ethIn = 1 ether;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 totalFee   = ethIn * SWAP_FEE_BPS / 10_000;
        uint256 creatorFee = totalFee * CREATOR_SHARE / 10_000;
        assertApproxEqAbs(vault.pendingCreator(poolId, creator), creatorFee, 10);
    }

    function test_sell_accrues_creator_fee() public {
        uint256 ethOut = 0.5 ether;
        vm.deal(address(this), ethOut);
        pm.simulateSellSwap{value: ethOut}(alice, key, 1_000_000e18, ethOut);

        uint256 totalFee   = ethOut * SWAP_FEE_BPS / 10_000;
        uint256 creatorFee = totalFee * CREATOR_SHARE / 10_000;
        assertApproxEqAbs(vault.pendingCreator(poolId, creator), creatorFee, 10);
    }

    function test_creator_claim() public {
        uint256 ethIn = 1 ether;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 pending = vault.pendingCreator(poolId, creator);
        assertGt(pending, 0);

        uint256 before = creator.balance;
        vm.prank(creator);
        vault.claimCreator(poolId);
        assertEq(creator.balance - before, pending);
        assertEq(vault.pendingCreator(poolId, creator), 0);
    }

    function test_platform_fee_accumulates_on_swap() public {
        uint256 ethIn = 1 ether;
        uint256 platformBefore = platform.balance;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 totalFee    = ethIn * SWAP_FEE_BPS / 10_000;
        // platform = remainder after autoLp+creator+buyback+rewards deductions
        // with CREATOR_SHARE=5000, BUYBACK_SHARE=2000, REWARDS_SHARE=1000, AUTO_LP=1000 → platform=1000/10000
        uint256 platformFee = totalFee * 1_000 / 10_000;

        // V2.2+: fees accumulate in pendingPlatformFees; platform balance unchanged until claim
        assertEq(platform.balance, platformBefore, "platform balance must not change during swap");
        assertApproxEqAbs(hook.pendingPlatformFees(), platformFee, 10, "pending fees must match expected");

        // Claim: platform calls claimPlatformFees() and receives accumulated fees
        uint256 pending = hook.pendingPlatformFees();
        vm.prank(platform);
        hook.claimPlatformFees();
        assertApproxEqAbs(platform.balance - platformBefore, pending, 10, "platform must receive claimed fees");
        assertEq(hook.pendingPlatformFees(), 0, "pending must reset to 0 after claim");
    }

    // ── Two independent pools ─────────────────────────────────────────────────

    function test_twoPools_fees_are_isolated() public {
        address creator2 = makeAddr("Creator2");
        FakeToken token2 = new FakeToken();
        token2.mint(address(pm), SUPPLY);

        PoolKey memory key2 = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(address(token2)),
            fee: 0, tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        bytes32 poolId2 = PoolId.unwrap(key2.toId());
        buyback.registerPool(poolId2, address(token2));

        hook.registerPool(poolId2, creator2, address(token2),
            SWAP_FEE_BPS, CREATOR_SHARE, BUYBACK_SHARE, REWARDS_SHARE, PLATFORM_SHARE,
            block.timestamp, false
        );
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key2, _mlp(), "");

        vm.deal(address(this), 2 ether);
        pm.simulateBuySwap{value: 1 ether}(alice, key,  1 ether, 1_000_000e18);
        pm.simulateBuySwap{value: 0.5 ether}(bob,  key2, 0.5 ether, 500_000e18);

        assertGt(vault.pendingCreator(poolId,  creator),  0);
        assertGt(vault.pendingCreator(poolId2, creator2), 0);
        assertEq(vault.pendingCreator(poolId,  creator2), 0);
        assertEq(vault.pendingCreator(poolId2, creator),  0);
    }

    function _mlp() internal pure returns (ModifyLiquidityParams memory) {
        return ModifyLiquidityParams({ tickLower: -887220, tickUpper: 887220, liquidityDelta: 1, salt: bytes32(0) });
    }

    receive() external payable {}
}
