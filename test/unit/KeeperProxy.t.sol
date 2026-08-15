// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title KeeperProxy.t.sol
 * @notice Unit tests for MultiPoolsKeeperProxy — pre-seed architecture.
 *
 *  Tests:
 *    - setSubmitter() only owner can call
 *    - setSubmitter() updates value
 *    - preSeedToken() only submitter can call (forwarded to factory — EOA mock ok)
 *    - setPeer() only submitter can call
 *    - transferDelegate() only submitter, rejects zero multisig
 *    - rescueEth() only owner
 */

import {Test} from "forge-std/Test.sol";
import {MultiPoolsKeeperProxy} from "../../src/MultiPoolsKeeperProxy.sol";

contract KeeperProxyTest is Test {

    MultiPoolsKeeperProxy proxy;
    address owner     = address(this);
    address submitter = makeAddr("submitter");
    address stranger  = makeAddr("stranger");

    function setUp() public {
        proxy = new MultiPoolsKeeperProxy(submitter);
    }

    // ── setSubmitter ──────────────────────────────────────────────────────────

    function test_setSubmitter_onlyOwner() public {
        vm.prank(stranger);
        vm.expectRevert("KP: not owner");
        proxy.setSubmitter(stranger);
    }

    function test_setSubmitter_updates() public {
        address newSub = makeAddr("newSub");
        proxy.setSubmitter(newSub);
        assertEq(proxy.submitter(), newSub);
    }

    function test_setSubmitter_zeroReverts() public {
        vm.expectRevert("KP: zero submitter");
        proxy.setSubmitter(address(0));
    }

    // ── preSeedToken (forwards to factory) ───────────────────────────────────

    function test_preSeedToken_notSubmitter_reverts() public {
        vm.prank(stranger);
        vm.expectRevert("KP: not submitter");
        // factory is an EOA here — call will revert before reaching factory
        proxy.preSeedToken(makeAddr("factory"), makeAddr("token"), 42_000_000_000e18);
    }

    // ── setPeer ───────────────────────────────────────────────────────────────

    function test_setPeer_notSubmitter_reverts() public {
        vm.prank(stranger);
        vm.expectRevert("KP: not submitter");
        proxy.setPeer(makeAddr("token"), 30101, bytes32(0));
    }

    // ── transferDelegate ──────────────────────────────────────────────────────

    function test_transferDelegate_notSubmitter_reverts() public {
        vm.prank(stranger);
        vm.expectRevert("KP: not submitter");
        proxy.transferDelegate(makeAddr("token"), makeAddr("multisig"));
    }

    function test_transferDelegate_zeroMultisig_reverts() public {
        vm.prank(submitter);
        vm.expectRevert("KP: zero multisig");
        proxy.transferDelegate(makeAddr("token"), address(0));
    }

    // ── rescueEth ─────────────────────────────────────────────────────────────

    function test_rescueEth_onlyOwner() public {
        vm.prank(stranger);
        vm.expectRevert("KP: not owner");
        proxy.rescueEth();
    }

    function test_rescueEth_sendsBalance() public {
        // Fund the proxy
        vm.deal(address(proxy), 1 ether);

        // Owner is address(this) — test contract. Give it a receive function via vm.
        // Instead, rescue to a fresh EOA by temporarily changing owner (not possible since immutable).
        // Use a payable address that can receive ETH: owner = address(this), Foundry Test has receive().
        uint256 ownerBefore = address(this).balance;
        proxy.rescueEth();
        assertEq(address(this).balance, ownerBefore + 1 ether);
    }

    receive() external payable {}

    // ── immutables ────────────────────────────────────────────────────────────

    function test_owner_isDeployer() public view {
        assertEq(proxy.owner(), owner);
    }

    function test_submitter_isSet() public view {
        assertEq(proxy.submitter(), submitter);
    }
}
