// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test}          from "forge-std/Test.sol";
import {IPoolManager}  from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

import {MultiPoolsLaunchpadFactory} from "../../src/MultiPoolsLaunchpadFactory.sol";
import {MultiPoolsTokenFactory}     from "../../src/MultiPoolsTokenFactory.sol";
import {MultiPoolsFeeVault}         from "../../src/MultiPoolsFeeVault.sol";
import {MultiPoolsLiquiditySeeder}  from "../../src/MultiPoolsLiquiditySeeder.sol";
import {AutoLPSeeder}               from "../../src/AutoLPSeeder.sol";
import {BuybackBurner}              from "../../src/BuybackBurner.sol";
import {RewardsDistributor}         from "../../src/RewardsDistributor.sol";
import {MultiPoolsToken}            from "../../src/MultiPoolsToken.sol";
import {MockPoolManager}            from "../../mocks/MockPoolManager.sol";

contract MockLZEndpoint {
    function setDelegate(address) external {}
    fallback() external {}
}

contract MockAutoLPSeeder {
    // minimal stub — factory only needs it as an address
}

contract FactoryTest is Test {

    MockPoolManager            pm;
    MultiPoolsTokenFactory     tokenFactory;
    MultiPoolsFeeVault         vault;
    MultiPoolsLiquiditySeeder  seeder;
    MockAutoLPSeeder           autoLP;
    BuybackBurner              buyback;
    RewardsDistributor         rewards;
    MultiPoolsLaunchpadFactory factory;

    address platform = makeAddr("platform");
    address keeper   = makeAddr("keeper");
    address creator  = makeAddr("creator");
    address owner    = address(this);

    address constant RBH_EP = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
    address constant SWAP_HELPER = address(0xAAAA);

    function setUp() public {
        vm.etch(RBH_EP, address(new MockLZEndpoint()).code);

        pm          = new MockPoolManager();
        tokenFactory = new MultiPoolsTokenFactory();
        vault       = new MultiPoolsFeeVault(platform);
        seeder      = new MultiPoolsLiquiditySeeder(IPoolManager(address(pm)));
        autoLP      = new MockAutoLPSeeder();
        buyback     = new BuybackBurner(SWAP_HELPER, platform);
        rewards     = new RewardsDistributor();

        // V2.1: factory is UUPS — deploy impl then initialize via proxy pattern.
        // For unit tests, deploy impl directly and call initialize().
        MultiPoolsLaunchpadFactory impl = new MultiPoolsLaunchpadFactory();
        // ERC1967Proxy not available in test — call initialize directly on impl for simplicity
        impl.initialize(
            IPoolManager(address(pm)),
            tokenFactory,
            vault,
            seeder,
            AutoLPSeeder(payable(address(autoLP))),
            buyback,
            rewards,
            platform,
            address(0) // dvnConfigurator
        );
        factory = impl;

        vault.setFactory(address(factory));
        buyback.setFactory(address(factory));
        factory.setKeeper(keeper);
    }

    // ── Constructor ───────────────────────────────────────────────────────────

    function test_immutables() public view {
        assertEq(address(factory.poolManager()),    address(pm));
        assertEq(address(factory.tokenFactory()),   address(tokenFactory));
        assertEq(address(factory.feeVault()),       address(vault));
        assertEq(address(factory.buybackBurner()),  address(buyback));
        assertEq(address(factory.rewardsDistributor()), address(rewards));
        assertEq(factory.platform(), platform);
    }

    // ── setKeeper ─────────────────────────────────────────────────────────────

    function test_setKeeper_onlyOwner() public {
        vm.prank(creator);
        vm.expectRevert();
        factory.setKeeper(creator);
    }

    function test_setKeeper_updates() public {
        address newKeeper = makeAddr("newKeeper");
        factory.setKeeper(newKeeper);
        assertEq(factory.keeper(), newKeeper);
    }

    // ── setSwapHelper ─────────────────────────────────────────────────────────

    function test_setSwapHelper_onlyOwner() public {
        vm.prank(creator);
        vm.expectRevert();
        factory.setSwapHelper(creator);
    }

    function test_setSwapHelper_zeroReverts() public {
        vm.expectRevert(MultiPoolsLaunchpadFactory.ZeroAddress.selector);
        factory.setSwapHelper(address(0));
    }

    function test_setSwapHelper_updates() public {
        factory.setSwapHelper(SWAP_HELPER);
        assertEq(factory.swapHelper(), SWAP_HELPER);
    }

    // ── setLaunchPrice ────────────────────────────────────────────────────────

    function test_setLaunchPrice_onlyOwner() public {
        vm.prank(creator);
        vm.expectRevert();
        factory.setLaunchPrice(1);
    }

    function test_setLaunchPrice_zeroReverts() public {
        vm.expectRevert(MultiPoolsLaunchpadFactory.ZeroPrice.selector);
        factory.setLaunchPrice(0);
    }

    function test_setLaunchPrice_updates() public {
        factory.setLaunchPrice(1e9);
        assertEq(factory.launchPriceWei(), 1e9);
    }

    // ── setRemoteGasLimit ─────────────────────────────────────────────────────

    function test_setRemoteGasLimit_updates() public {
        factory.setRemoteGasLimit(6_000_000);
        assertEq(factory.remoteGasLimit(), 6_000_000);
    }

    // ── preSeedToken ──────────────────────────────────────────────────────────

    function test_preSeedToken_onlyKeeper() public {
        address token = _deployToken();
        uint256 alloc = factory.ORIGIN_ALLOC();
        vm.prank(creator);
        vm.expectRevert(MultiPoolsLaunchpadFactory.NotKeeper.selector);
        factory.preSeedToken(token, alloc);
    }

    function test_preSeedToken_badAmount_reverts() public {
        address token = _deployToken();
        uint256 bad = 1 ether;
        vm.prank(keeper);
        vm.expectRevert(MultiPoolsLaunchpadFactory.BadAmount.selector);
        factory.preSeedToken(token, bad);
    }

    function test_preSeedToken_origin_mintsToFactory() public {
        address token = _deployToken();
        uint256 alloc = factory.ORIGIN_ALLOC();
        vm.prank(keeper);
        factory.preSeedToken(token, alloc);
        assertEq(MultiPoolsToken(token).balanceOf(address(factory)), alloc);
    }

    function test_preSeedToken_remote_mintsToFactory() public {
        address token = _deployToken();
        uint256 alloc = factory.REMOTE_ALLOC();
        vm.prank(keeper);
        factory.preSeedToken(token, alloc);
        assertEq(MultiPoolsToken(token).balanceOf(address(factory)), alloc);
    }

    function test_preSeedToken_doubleCall_reverts() public {
        address token = _deployToken();
        uint256 originAlloc = factory.ORIGIN_ALLOC();
        uint256 remoteAlloc = factory.REMOTE_ALLOC();
        vm.startPrank(keeper);
        factory.preSeedToken(token, originAlloc);
        vm.expectRevert("MPToken: already pre-seeded");
        factory.preSeedToken(token, remoteAlloc);
        vm.stopPrank();
    }

    // ── buildRemoteMsg ────────────────────────────────────────────────────────

    function test_buildRemoteMsg_nonEmpty() public {
        address token = makeAddr("token");
        bytes32 hookSalt = bytes32(uint256(1));
        MultiPoolsLaunchpadFactory.LaunchParams memory p;
        p.swapFeeBps        = 100;
        p.creatorShareBps   = 5000;
        p.buybackShareBps   = 1500;
        p.rewardsShareBps   = 1500;
        p.platformShareBps  = 1000;
        p.creatorWallet     = creator;
        p.antisniperEnabled = false;
        p.maxWalletEnabled  = false;
        p.autoRenounceHook  = false;

        bytes memory msg_ = factory.buildRemoteMsg(
            token, hookSalt, -887220, 887220, 1 << 96, block.timestamp, p
        );
        assertGt(msg_.length, 0);
    }

    // ── Helper ────────────────────────────────────────────────────────────────

    function _deployToken() internal returns (address) {
        bytes32 salt = keccak256(abi.encode(creator, "Test", "TST", uint256(1)));
        return tokenFactory.createToken("Test", "TST", "gm", creator, address(factory), salt);
    }
}
