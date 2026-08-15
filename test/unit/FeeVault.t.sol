// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MultiPoolsFeeVault} from "../../src/MultiPoolsFeeVault.sol";

contract FeeVaultTest is Test {
    MultiPoolsFeeVault vault;

    address platform   = makeAddr("platform");
    address hookAddr   = makeAddr("hook");
    address seederAddr = makeAddr("seeder");
    address creator    = makeAddr("creator");
    address stranger   = makeAddr("stranger");

    bytes32 constant PID  = keccak256("pool1");
    bytes32 constant PID2 = keccak256("pool2");

    function setUp() public {
        vault = new MultiPoolsFeeVault(platform);
        // deployer (address(this)) sets factory
        vault.setFactory(address(this));
        vault.authorizeHook(hookAddr);
        vault.setAutoLpSeeder(seederAddr);
    }

    // ── setFactory ────────────────────────────────────────────────────────────

    function test_setFactory_zeroReverts() public {
        MultiPoolsFeeVault v2 = new MultiPoolsFeeVault(platform);
        vm.expectRevert("Vault: zero factory");
        v2.setFactory(address(0));
    }

    function test_setFactory_onlyDeployerOrPlatform() public {
        MultiPoolsFeeVault v2 = new MultiPoolsFeeVault(platform);
        vm.prank(stranger);
        vm.expectRevert("Vault: not authorized");
        v2.setFactory(stranger);
    }

    function test_setFactory_platformCanUpdate() public {
        address newFactory = makeAddr("newFactory");
        vm.prank(platform);
        vault.setFactory(newFactory);
        assertEq(vault.factory(), newFactory);
    }

    // ── authorizeHook ─────────────────────────────────────────────────────────

    function test_authorizeHook_notFactory_reverts() public {
        vm.prank(stranger);
        vm.expectRevert("Vault: not factory");
        vault.authorizeHook(stranger);
    }

    function test_authorizeHook_zeroAddr_reverts() public {
        vm.expectRevert("Vault: zero hook");
        vault.authorizeHook(address(0));
    }

    function test_authorizeHook_alreadyAuthorized_reverts() public {
        vm.expectRevert("Vault: already authorized");
        vault.authorizeHook(hookAddr);
    }

    function test_authorizeHook_setsFlag() public {
        address h2 = makeAddr("hook2");
        vault.authorizeHook(h2);
        assertTrue(vault.authorizedHook(h2));
    }

    // ── accumulate ────────────────────────────────────────────────────────────

    function test_accumulate_notHook_reverts() public {
        vm.deal(stranger, 2 ether);
        vm.prank(stranger);
        vm.expectRevert("Vault: not authorized hook");
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);
    }

    function test_accumulate_valueMismatch_reverts() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vm.expectRevert("Vault: value mismatch");
        vault.accumulate{value: 2 ether}(PID, creator, 1 ether);
    }

    function test_accumulate_addsToPendingCreator() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);
        assertEq(vault.pendingCreator(PID, creator), 1 ether);
    }

    function test_accumulate_multipleAdds() public {
        vm.deal(hookAddr, 10 ether);
        vm.startPrank(hookAddr);
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);
        vault.accumulate{value: 0.5 ether}(PID, creator, 0.5 ether);
        vm.stopPrank();
        assertEq(vault.pendingCreator(PID, creator), 1.5 ether);
    }

    // ── creditAutoLp ──────────────────────────────────────────────────────────

    function test_creditAutoLp_notHook_reverts() public {
        vm.deal(stranger, 2 ether);
        vm.prank(stranger);
        vm.expectRevert("Vault: not authorized hook");
        vault.creditAutoLp{value: 1 ether}(PID);
    }

    function test_creditAutoLp_addsToBuffer() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.creditAutoLp{value: 0.5 ether}(PID);
        assertEq(vault.autoLpBuffer(PID), 0.5 ether);
    }

    // ── consumeAutoLpBuffer ───────────────────────────────────────────────────

    function test_consumeAutoLpBuffer_notSeeder_reverts() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.creditAutoLp{value: 0.5 ether}(PID);

        vm.prank(stranger);
        vm.expectRevert("Vault: not autoLpSeeder");
        vault.consumeAutoLpBuffer(PID, 0.5 ether);
    }

    function test_consumeAutoLpBuffer_insufficient_reverts() public {
        vm.prank(seederAddr);
        vm.expectRevert("Vault: buffer insufficient");
        vault.consumeAutoLpBuffer(PID, 1 ether);
    }

    function test_consumeAutoLpBuffer_transfersEth() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.creditAutoLp{value: 1 ether}(PID);

        uint256 before = seederAddr.balance;
        vm.prank(seederAddr);
        vault.consumeAutoLpBuffer(PID, 1 ether);
        assertEq(seederAddr.balance - before, 1 ether);
        assertEq(vault.autoLpBuffer(PID), 0);
    }

    // ── claimCreator ──────────────────────────────────────────────────────────

    function test_claimCreator_nothingToClaim_reverts() public {
        vm.prank(creator);
        vm.expectRevert("Vault: nothing to claim");
        vault.claimCreator(PID);
    }

    function test_claimCreator_transfersEth() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);

        uint256 before = creator.balance;
        vm.prank(creator);
        uint256 claimed = vault.claimCreator(PID);
        assertEq(claimed, 1 ether);
        assertEq(creator.balance - before, 1 ether);
    }

    function test_claimCreator_zerosBalance() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);
        vm.prank(creator);
        vault.claimCreator(PID);
        assertEq(vault.pendingCreator(PID, creator), 0);
    }

    function test_claimCreator_doubleClaim_reverts() public {
        vm.deal(hookAddr, 10 ether);
        vm.prank(hookAddr);
        vault.accumulate{value: 1 ether}(PID, creator, 1 ether);
        vm.prank(creator);
        vault.claimCreator(PID);
        vm.prank(creator);
        vm.expectRevert("Vault: nothing to claim");
        vault.claimCreator(PID);
    }

    // ── setAutoLpSeeder ───────────────────────────────────────────────────────

    function test_setAutoLpSeeder_alreadySet_onlyPlatform() public {
        address newSeeder = makeAddr("newSeeder");
        vm.prank(stranger);
        vm.expectRevert("Vault: not authorized");
        vault.setAutoLpSeeder(newSeeder);
    }

    function test_setAutoLpSeeder_platformCanUpdate() public {
        address newSeeder = makeAddr("newSeeder");
        vm.prank(platform);
        vault.setAutoLpSeeder(newSeeder);
        assertEq(vault.autoLpSeeder(), newSeeder);
    }

    receive() external payable {}
}
