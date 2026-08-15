// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test}             from "forge-std/Test.sol";
import {MultiPoolsToken}  from "../../src/MultiPoolsToken.sol";

/// @dev Minimal mock LZ endpoint — only needs to accept setDelegate() without reverting.
contract MockLZEndpoint {
    function setDelegate(address) external {}
    fallback() external {}
}

/**
 * @title  Token.t.sol
 * @notice Unit tests for MultiPoolsToken (pre-seed OFT architecture).
 *
 *  Covers:
 *    • Basic ERC-20 metadata
 *    • preSeed() — one-time mint, onlyOwner guard
 *    • configureMaxWallet() — protection window enforcement
 *    • setContractURI() / graffiti
 *    • MAX_SUPPLY constant
 */
contract TokenTest is Test {

    MultiPoolsToken token;

    address factory  = makeAddr("factory");   // delegate = owner
    address creator  = makeAddr("creator");
    address alice    = makeAddr("alice");
    address bob      = makeAddr("bob");

    uint256 constant ORIGIN_ALLOC = 42_000_000_000e18;
    uint256 constant REMOTE_ALLOC = 13_500_000_000e18;

    function setUp() public {
        // OAppCore constructor calls endpoint.setDelegate(), so we must etch a mock
        // at the endpoint address that will be resolved by the ternary.
        // In test env (blank chain) neither canonical endpoint has code → ternary picks RBH.
        address RBH_EP = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;
        vm.etch(RBH_EP, address(new MockLZEndpoint()).code);

        // Deploy token — factory is delegate (owner).
        token = new MultiPoolsToken(
            "Alice Token",
            "ALICE",
            "First MultiPools launch",
            creator,
            factory
        );
    }

    // ── Metadata ──────────────────────────────────────────────────────────────

    function test_name() public view {
        assertEq(token.name(), "Alice Token");
    }

    function test_symbol() public view {
        assertEq(token.symbol(), "ALICE");
    }

    function test_graffiti() public view {
        assertEq(token.graffiti(), "First MultiPools launch");
    }

    function test_maxSupply_constant() public view {
        assertEq(token.MAX_SUPPLY(), 69_000_000_000e18);
    }

    function test_sharedDecimals() public view {
        assertEq(token.sharedDecimals(), 6);
    }

    // ── preSeed ───────────────────────────────────────────────────────────────

    function test_preSeed_mintsToFactory() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        assertEq(token.balanceOf(factory), ORIGIN_ALLOC);
        assertEq(token.totalSupply(),      ORIGIN_ALLOC);
    }

    function test_preSeed_remote_amount() public {
        vm.prank(factory);
        token.preSeed(factory, REMOTE_ALLOC);

        assertEq(token.balanceOf(factory), REMOTE_ALLOC);
    }

    function test_preSeed_onlyOnce() public {
        vm.startPrank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        vm.expectRevert("MPToken: already pre-seeded");
        token.preSeed(factory, ORIGIN_ALLOC);
        vm.stopPrank();
    }

    function test_preSeed_onlyOwner_reverts() public {
        vm.prank(alice);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        token.preSeed(factory, ORIGIN_ALLOC);
    }

    function test_preSeed_exceedsMaxSupply_reverts() public {
        uint256 tooMuch = token.MAX_SUPPLY() + 1; // cache before prank (staticcall consumes prank)
        vm.prank(factory);
        vm.expectRevert("MPToken: exceeds max supply");
        token.preSeed(factory, tooMuch);
    }

    // ── Max wallet ────────────────────────────────────────────────────────────

    function test_maxWallet_enforced_during_window() public {
        // Factory pre-seeds and sends tokens to alice
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        // Configure max wallet (window starts now)
        address[] memory exempt = new address[](1);
        exempt[0] = factory;
        vm.prank(factory);
        token.configureMaxWallet(block.timestamp, exempt);

        // Max = 2% of 42B = 840M
        uint256 maxBal = ORIGIN_ALLOC * 200 / 10_000;

        // Transfer exactly at limit — should succeed
        vm.prank(factory);
        token.transfer(alice, maxBal);
        assertEq(token.balanceOf(alice), maxBal);

        // Transfer 1 more to alice — should fail (would exceed limit)
        vm.prank(factory);
        vm.expectRevert("MPToken: max wallet exceeded");
        token.transfer(alice, 1);
    }

    function test_maxWallet_lifted_after_window() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        address[] memory exempt = new address[](1);
        exempt[0] = factory;
        vm.prank(factory);
        token.configureMaxWallet(block.timestamp, exempt);

        // Advance past window
        vm.warp(block.timestamp + token.MAX_WALLET_WINDOW() + 1);

        // Now any amount should transfer freely
        vm.prank(factory);
        token.transfer(alice, ORIGIN_ALLOC / 2);
        assertEq(token.balanceOf(alice), ORIGIN_ALLOC / 2);
    }

    function test_maxWallet_exempt_addresses() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        // Make alice exempt
        address[] memory exempt = new address[](2);
        exempt[0] = factory;
        exempt[1] = alice;
        vm.prank(factory);
        token.configureMaxWallet(block.timestamp, exempt);

        // Alice can receive more than 2%
        vm.prank(factory);
        token.transfer(alice, ORIGIN_ALLOC); // 100% — alice is exempt
        assertEq(token.balanceOf(alice), ORIGIN_ALLOC);
    }

    function test_maxWallet_notConfigured_noLimit() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        // No configureMaxWallet called — transfers should be unrestricted
        vm.prank(factory);
        token.transfer(alice, ORIGIN_ALLOC);
        assertEq(token.balanceOf(alice), ORIGIN_ALLOC);
    }

    // ── contractURI / metadata ────────────────────────────────────────────────

    function test_setContractURI() public {
        vm.prank(factory);
        token.setContractURI("ipfs://Qm1234567890");
        assertEq(token.contractURI(), "ipfs://Qm1234567890");
    }

    function test_setContractURI_onlyOwner() public {
        vm.prank(alice);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        token.setContractURI("ipfs://bad");
    }

    // ── Standard ERC-20 transfers ─────────────────────────────────────────────

    function test_transfer() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        vm.prank(factory);
        token.transfer(alice, 1_000e18);
        assertEq(token.balanceOf(alice), 1_000e18);
    }

    function test_approve_and_transferFrom() public {
        vm.prank(factory);
        token.preSeed(factory, ORIGIN_ALLOC);

        vm.prank(factory);
        token.approve(alice, 500e18);

        vm.prank(alice);
        token.transferFrom(factory, bob, 500e18);

        assertEq(token.balanceOf(bob),     500e18);
        assertEq(token.balanceOf(factory), ORIGIN_ALLOC - 500e18);
    }
}
