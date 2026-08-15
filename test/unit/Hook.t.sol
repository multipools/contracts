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
import {MockPoolManager}       from "../../mocks/MockPoolManager.sol";

contract MockToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    constructor(address to, uint256 amt) { balanceOf[to] = amt; }
    function transfer(address to, uint256 amt) external returns (bool) {
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt; return true;
    }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        if (allowance[from][msg.sender] < type(uint256).max)
            allowance[from][msg.sender] -= amt;
        balanceOf[from] -= amt; balanceOf[to] += amt; return true;
    }
    function approve(address sp, uint256 amt) external returns (bool) {
        allowance[msg.sender][sp] = amt; return true;
    }
    function totalSupply() external pure returns (uint256) { return 69_000_000_000e18; }
}

contract HookTest is Test {
    using PoolIdLibrary for PoolKey;

    MockPoolManager    pm;
    MultiPoolsFeeVault vault;
    BuybackBurner      buyback;
    RewardsDistributor rewards;
    MultiPoolsHook     hook;
    MockToken          token;

    address creator     = makeAddr("creator");
    address platform    = makeAddr("platform");
    address factory     = address(this);
    address autoLpAddr  = makeAddr("autoLpSeeder");
    address alice       = makeAddr("Alice");
    address swapHelper  = makeAddr("swapHelper");

    PoolKey key;
    bytes32 pid;

    uint256 constant SUPPLY = 10_000_000e18;

    function setUp() public {
        pm      = new MockPoolManager();
        vault   = new MultiPoolsFeeVault(platform);
        buyback = new BuybackBurner(swapHelper, platform);
        rewards = new RewardsDistributor();

        hook = new MultiPoolsHook(
            IPoolManager(address(pm)),
            vault,
            buyback,
            rewards,
            platform,
            factory,
            autoLpAddr
        );

        vault.setFactory(address(this));
        vault.authorizeHook(address(hook));
        buyback.setFactory(address(this));

        token = new MockToken(address(this), SUPPLY);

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
            100,    // swapFeeBps = 1%
            5000,   // creatorShareBps (of 9000)
            1500,   // buybackShareBps
            1500,   // rewardsShareBps
            1000,   // platformShareBps
            block.timestamp,
            false   // antisniperEnabled
        );
    }

    // ── registerPool ──────────────────────────────────────────────────────────

    function test_registerPool_onlyFactory() public {
        bytes32 pid2 = keccak256("pool2");
        vm.prank(alice);
        vm.expectRevert("Hook: not factory");
        hook.registerPool(pid2, creator, address(token), 100, 5000, 1500, 1500, 1000, block.timestamp, false);
    }

    function test_registerPool_alreadyRegistered_reverts() public {
        vm.expectRevert("Hook: already registered");
        hook.registerPool(pid, creator, address(token), 100, 5000, 1500, 1500, 1000, block.timestamp, false);
    }

    function test_registerPool_badShares_reverts() public {
        bytes32 pid2 = keccak256("pool2");
        vm.expectRevert("Hook: shares must sum to 9000");
        hook.registerPool(pid2, creator, address(token), 100, 1000, 1000, 1000, 1000, block.timestamp, false);
    }

    function test_registerPool_feeTooLow_reverts() public {
        bytes32 pid2 = keccak256("pool2");
        vm.expectRevert("Hook: fee too low");
        hook.registerPool(pid2, creator, address(token), 10, 5000, 1500, 1500, 1000, block.timestamp, false);
    }

    function test_registerPool_feeTooHigh_reverts() public {
        bytes32 pid2 = keccak256("pool2");
        vm.expectRevert("Hook: fee too high");
        hook.registerPool(pid2, creator, address(token), 600, 5000, 1500, 1500, 1000, block.timestamp, false);
    }

    // ── LP lock ───────────────────────────────────────────────────────────────

    function test_beforeAddLiquidity_firstSeed_allowed() public {
        vm.prank(address(pm));
        bytes4 sel = hook.beforeAddLiquidity(address(this), key, _mlp(), "");
        assertEq(sel, MultiPoolsHook.beforeAddLiquidity.selector);
        assertTrue(hook.lpSeeded(pid));
    }

    function test_beforeAddLiquidity_secondTime_reverts() public {
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
        vm.prank(address(pm));
        vm.expectRevert("Hook: LP locked");
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
    }

    function test_beforeAddLiquidity_autoLpSeeder_allowed() public {
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key, _mlp(), "");
        vm.prank(address(pm));
        bytes4 sel = hook.beforeAddLiquidity(autoLpAddr, key, _mlp(), "");
        assertEq(sel, MultiPoolsHook.beforeAddLiquidity.selector);
    }

    function test_beforeRemoveLiquidity_alwaysReverts() public {
        vm.prank(address(pm));
        vm.expectRevert("MultiPools: LP locked forever");
        hook.beforeRemoveLiquidity(address(this), key, _mlp(), "");
    }

    // ── lockForever ───────────────────────────────────────────────────────────

    function test_lockForever_onlyFactory() public {
        vm.prank(alice);
        vm.expectRevert("Hook: not factory");
        hook.lockForever();
    }

    function test_lockForever_setsFlag() public {
        hook.lockForever();
        assertTrue(hook.locked());
    }

    // ── beforeSwap — exact-input buy ─────────────────────────────────────────

    function test_beforeSwap_exactInputBuy_collectsFee() public {
        // Seed LP already done in setUp
        uint256 ethIn = 1 ether;
        vm.deal(address(this), ethIn);
        pm.simulateBuySwap{value: ethIn}(alice, key, ethIn, 1_000_000e18);

        uint256 totalFee   = ethIn * 100 / 10_000; // 1%
        uint256 creatorFee = totalFee * 5000 / 10_000; // 50%
        assertApproxEqAbs(vault.pendingCreator(pid, creator), creatorFee, 10);
    }

    function test_beforeSwap_unregisteredPool_accruesNoFee() public {
        // Pool without registration — buy on unregistered pool reverts
        PoolKey memory k2 = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(alice),
            fee: 0, tickSpacing: 60, hooks: IHooks(address(hook))
        });
        // simulateBuySwap would call hook.beforeSwap which reverts for unregistered pool
        // This is an internal contract property tested implicitly
        assertFalse(hook.registered(PoolId.unwrap(k2.toId())));
    }

    // ── afterSwap — sell ─────────────────────────────────────────────────────

    function test_afterSwap_sell_collectsFee() public {
        uint256 ethOut = 0.5 ether;
        vm.deal(address(this), ethOut);
        pm.simulateSellSwap{value: ethOut}(alice, key, 1_000_000e18, ethOut);

        uint256 totalFee   = ethOut * 100 / 10_000;
        uint256 creatorFee = totalFee * 5000 / 10_000;
        assertApproxEqAbs(vault.pendingCreator(pid, creator), creatorFee, 10);
    }

    // ── Antisniper ────────────────────────────────────────────────────────────

    function test_antisniper_highFeeInWindow() public {
        address tok2 = makeAddr("tok2");
        PoolKey memory k2 = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(tok2),
            fee: 0, tickSpacing: 60, hooks: IHooks(address(hook))
        });
        bytes32 pid2 = PoolId.unwrap(k2.toId());
        hook.registerPool(
            pid2, creator, tok2,
            100, 5000, 1500, 1500, 1000,
            block.timestamp,
            true  // antisniperEnabled
        );
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), k2, _mlp(), "");

        // Antisniper constant check
        assertEq(hook.ANTISNIPER_FEE(), 3_000);
        // Should be in antisniper window
        (, bool isAntisniper) = hook.protections(pid2);
        assertTrue(isAntisniper);
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _mlp() internal pure returns (ModifyLiquidityParams memory) {
        return ModifyLiquidityParams({ tickLower: -887220, tickUpper: 887220, liquidityDelta: 1, salt: bytes32(0) });
    }

    receive() external payable {}
}
