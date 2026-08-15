// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console}   from "forge-std/Test.sol";
import {IPoolManager}    from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}         from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency}        from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}          from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {MultiPoolsLiquiditySeeder} from "../../src/MultiPoolsLiquiditySeeder.sol";
import {MultiPoolsHook}            from "../../src/MultiPoolsHook.sol";
import {MultiPoolsFeeVault}        from "../../src/MultiPoolsFeeVault.sol";
import {BuybackBurner}             from "../../src/BuybackBurner.sol";
import {RewardsDistributor}        from "../../src/RewardsDistributor.sol";
import {MockPoolManager}           from "../../mocks/MockPoolManager.sol";

contract SeedToken {
    string  public name     = "SeedToken";
    string  public symbol   = "SEED";
    uint8   public decimals = 18;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function transfer(address to, uint256 amt) external returns (bool) {
        balanceOf[msg.sender] -= amt; balanceOf[to] += amt; return true;
    }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        require(allowance[from][msg.sender] >= amt, "ERC20: allowance");
        allowance[from][msg.sender] -= amt;
        balanceOf[from] -= amt;
        balanceOf[to]   += amt;
        return true;
    }
    function approve(address sp, uint256 amt) external returns (bool) {
        allowance[msg.sender][sp] = amt; return true;
    }
    function totalSupply() external pure returns (uint256) { return 69_000_000_000e18; }
}

contract SeederTest is Test {
    using PoolIdLibrary for PoolKey;

    MockPoolManager            pm;
    MultiPoolsFeeVault         vault;
    BuybackBurner              buyback;
    RewardsDistributor         rewards;
    MultiPoolsHook             hook;
    MultiPoolsLiquiditySeeder  seeder;
    SeedToken                  token;

    address platform   = makeAddr("platform");
    address creator    = makeAddr("creator");
    address factory    = address(this);
    address autoLpAddr = makeAddr("autoLpSeeder");
    address swapHelper = makeAddr("swapHelper");
    address alice      = makeAddr("alice");

    PoolKey  key;
    bytes32  poolId;

    uint256 constant TOKEN_AMOUNT = 42_000_000_000e18;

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

        seeder = new MultiPoolsLiquiditySeeder(IPoolManager(address(pm)));
        token  = new SeedToken();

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
            100, 5000, 1500, 1500, 1000,
            block.timestamp, false
        );

        pm.initialize(key, 79228162514264337593543950336);
    }

    // ── seedLiquidity ─────────────────────────────────────────────────────────

    function test_seedLiquidity_addsPosition() public {
        token.mint(alice, TOKEN_AMOUNT);
        vm.prank(alice);
        token.approve(address(seeder), TOKEN_AMOUNT);
        vm.prank(alice);
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
        assertTrue(pm.liquidityModified(), "liquidity must be modified");
    }

    function test_seedLiquidity_setsLpSeeded() public {
        token.mint(alice, TOKEN_AMOUNT);
        vm.prank(alice);
        token.approve(address(seeder), TOKEN_AMOUNT);
        vm.prank(alice);
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
        assertTrue(hook.lpSeeded(poolId), "lpSeeded must be true after seeding");
    }

    function test_seedLiquidity_transfersTokensFromCaller() public {
        token.mint(alice, TOKEN_AMOUNT);
        vm.prank(alice);
        token.approve(address(seeder), TOKEN_AMOUNT);
        uint256 before = token.balanceOf(alice);
        vm.prank(alice);
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
        assertLt(token.balanceOf(alice), before, "tokens transferred from alice");
    }

    function test_seedLiquidity_zeroAmount_reverts() public {
        vm.prank(alice);
        vm.expectRevert("Seeder: zero amount");
        seeder.seedLiquidity(key, -887220, 0, 0);
    }

    function test_seedLiquidity_secondSeed_reverts() public {
        token.mint(alice, TOKEN_AMOUNT * 2);
        vm.prank(alice);
        token.approve(address(seeder), TOKEN_AMOUNT * 2);
        vm.prank(alice);
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
        vm.prank(alice);
        vm.expectRevert("Hook: LP locked");
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
    }

    function test_seedLiquidity_noApproval_reverts() public {
        token.mint(alice, TOKEN_AMOUNT);
        vm.prank(alice);
        vm.expectRevert();
        seeder.seedLiquidity(key, -887220, 0, TOKEN_AMOUNT);
    }

    function test_seedLiquidity_onlyPoolManagerCanCallback() public {
        vm.prank(alice);
        vm.expectRevert("Seeder: not poolManager");
        seeder.unlockCallback(abi.encode(alice, key, int24(-887220), int24(0), TOKEN_AMOUNT));
    }

    receive() external payable {}
}
