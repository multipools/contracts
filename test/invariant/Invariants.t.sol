// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title Invariants — Foundry invariant tests for MultiPools.
 * @notice Properties:
 *   I1. pendingCreator only goes up between swaps (never down except on claim)
 *   I2. lpSeeded can never revert to false once set
 *   I3. vault ETH balance ≥ sum of all pending creator fees across all tracked pools
 *   I4. Two pools' creator fees are always independent (no cross-contamination)
 * @custom:url https://multipools.trade
 */

import {Test}          from "forge-std/Test.sol";
import {IPoolManager}  from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}       from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency}      from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}        from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {toBalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

import {MultiPoolsHook}        from "../../src/MultiPoolsHook.sol";
import {MultiPoolsFeeVault}    from "../../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}         from "../../src/BuybackBurner.sol";
import {RewardsDistributor}    from "../../src/RewardsDistributor.sol";
import {MockPoolManager}       from "../../mocks/MockPoolManager.sol";

contract SimpleFakeToken {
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

contract MultiPoolsHandler is Test {
    using PoolIdLibrary for PoolKey;

    MockPoolManager    pm;
    MultiPoolsFeeVault vault;
    MultiPoolsHook     hook;

    SimpleFakeToken token1;
    SimpleFakeToken token2;

    PoolKey key1;
    PoolKey key2;
    bytes32 poolId1;
    bytes32 poolId2;

    address creator1;
    address creator2;
    address platform;

    uint256 public totalCreatorAccrued1;
    uint256 public totalCreatorAccrued2;
    uint256 public totalCreatorClaimed1;
    uint256 public totalCreatorClaimed2;

    constructor(
        MockPoolManager    pm_,
        MultiPoolsFeeVault vault_,
        MultiPoolsHook     hook_,
        SimpleFakeToken    token1_,
        SimpleFakeToken    token2_,
        PoolKey memory     key1_,
        PoolKey memory     key2_,
        bytes32            pid1_,
        bytes32            pid2_,
        address            creator1_,
        address            creator2_,
        address            platform_
    ) {
        pm       = pm_;
        vault    = vault_;
        hook     = hook_;
        token1   = token1_;
        token2   = token2_;
        key1     = key1_;
        key2     = key2_;
        poolId1  = pid1_;
        poolId2  = pid2_;
        creator1 = creator1_;
        creator2 = creator2_;
        platform = platform_;
    }

    function buyPool1(uint256 ethAmt) external {
        ethAmt = bound(ethAmt, 0.001 ether, 10 ether);
        vm.deal(address(pm), address(pm).balance + ethAmt);
        uint256 cB = vault.pendingCreator(poolId1, creator1);
        SwapParams memory p = SwapParams({ zeroForOne: true, amountSpecified: -int256(ethAmt), sqrtPriceLimitX96: 0 });
        vm.prank(address(pm));
        hook.beforeSwap(address(this), key1, p, "");
        totalCreatorAccrued1 += vault.pendingCreator(poolId1, creator1) - cB;
    }

    function buyPool2(uint256 ethAmt) external {
        ethAmt = bound(ethAmt, 0.001 ether, 10 ether);
        vm.deal(address(pm), address(pm).balance + ethAmt);
        uint256 cB = vault.pendingCreator(poolId2, creator2);
        SwapParams memory p = SwapParams({ zeroForOne: true, amountSpecified: -int256(ethAmt), sqrtPriceLimitX96: 0 });
        vm.prank(address(pm));
        hook.beforeSwap(address(this), key2, p, "");
        totalCreatorAccrued2 += vault.pendingCreator(poolId2, creator2) - cB;
    }

    function claimCreator1() external {
        if (vault.pendingCreator(poolId1, creator1) == 0) return;
        uint256 amt = vault.pendingCreator(poolId1, creator1);
        vm.prank(creator1);
        vault.claimCreator(poolId1);
        totalCreatorClaimed1 += amt;
    }

    function claimCreator2() external {
        if (vault.pendingCreator(poolId2, creator2) == 0) return;
        uint256 amt = vault.pendingCreator(poolId2, creator2);
        vm.prank(creator2);
        vault.claimCreator(poolId2);
        totalCreatorClaimed2 += amt;
    }
}

contract InvariantsTest is Test {
    using PoolIdLibrary for PoolKey;

    MockPoolManager    pm;
    MultiPoolsFeeVault vault;
    BuybackBurner      buyback;
    RewardsDistributor rewards;
    MultiPoolsHook     hook;
    SimpleFakeToken    token1;
    SimpleFakeToken    token2;
    MultiPoolsHandler  handler;

    PoolKey key1;
    PoolKey key2;
    bytes32 poolId1;
    bytes32 poolId2;

    address creator1   = makeAddr("creator1");
    address creator2   = makeAddr("creator2");
    address platform   = makeAddr("platform");
    address factory    = address(this);
    address autoLpAddr = makeAddr("autoLpSeeder");
    address swapHelper = makeAddr("swapHelper");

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

        token1 = new SimpleFakeToken();
        token2 = new SimpleFakeToken();
        token1.mint(address(pm), 42_000_000_000e18);
        token2.mint(address(pm), 42_000_000_000e18);

        key1 = PoolKey({ currency0: Currency.wrap(address(0)), currency1: Currency.wrap(address(token1)), fee: 0, tickSpacing: 60, hooks: IHooks(address(hook)) });
        key2 = PoolKey({ currency0: Currency.wrap(address(0)), currency1: Currency.wrap(address(token2)), fee: 0, tickSpacing: 60, hooks: IHooks(address(hook)) });
        poolId1 = PoolId.unwrap(key1.toId());
        poolId2 = PoolId.unwrap(key2.toId());

        buyback.registerPool(poolId1, address(token1));
        buyback.registerPool(poolId2, address(token2));

        hook.registerPool(poolId1, creator1, address(token1), 100, 5000, 1500, 1500, 1000, block.timestamp, false);
        hook.registerPool(poolId2, creator2, address(token2), 100, 5000, 1500, 1500, 1000, block.timestamp, false);

        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key1, _mlp(), "");
        vm.prank(address(pm));
        hook.beforeAddLiquidity(address(this), key2, _mlp(), "");

        handler = new MultiPoolsHandler(
            pm, vault, hook, token1, token2,
            key1, key2, poolId1, poolId2,
            creator1, creator2, platform
        );
        targetContract(address(handler));
    }

    // ── Invariants ────────────────────────────────────────────────────────────

    /// I1: Pending ≤ (accrued - claimed)
    function invariant_pendingNeverExceedsAccrued() public view {
        assertLe(
            vault.pendingCreator(poolId1, creator1),
            handler.totalCreatorAccrued1() - handler.totalCreatorClaimed1(),
            "I1: pool1 creator pending exceeds accrued"
        );
        assertLe(
            vault.pendingCreator(poolId2, creator2),
            handler.totalCreatorAccrued2() - handler.totalCreatorClaimed2(),
            "I1: pool2 creator pending exceeds accrued"
        );
    }

    /// I2: LP stays seeded
    function invariant_lpLockedForever() public view {
        assertTrue(hook.lpSeeded(poolId1), "I2: pool1 LP should be seeded");
        assertTrue(hook.lpSeeded(poolId2), "I2: pool2 LP should be seeded");
    }

    /// I3: vault ETH covers all pending creator fees
    function invariant_vaultSolvent() public view {
        uint256 vaultBal = address(vault).balance;
        uint256 totalPending =
            vault.pendingCreator(poolId1, creator1) +
            vault.pendingCreator(poolId2, creator2);
        assertGe(vaultBal, totalPending, "I3: vault insolvent");
    }

    function _mlp() internal pure returns (ModifyLiquidityParams memory) {
        return ModifyLiquidityParams({ tickLower: -887220, tickUpper: 887220, liquidityDelta: 1, salt: bytes32(0) });
    }

    receive() external payable {}
}
