// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import "../src/MultiPoolsTokenLocker.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev Minimal ERC-20 for testing
contract MockToken is ERC20 {
    constructor() ERC20("Mock", "MCK") {
        _mint(msg.sender, 100_000_000 ether);
    }
}

contract TokenLockerTest is Test {
    MultiPoolsTokenLocker locker;
    MockToken             token;

    address alice = makeAddr("alice");
    address bob   = makeAddr("bob");

    uint256 constant WEEK  = 7 days;
    uint256 constant MONTH = 30 days;
    uint256 constant YEAR  = 365 days;

    function setUp() public {
        locker = new MultiPoolsTokenLocker();
        token  = new MockToken();

        // Fund alice with 10M tokens
        token.transfer(alice, 10_000_000 ether);
        vm.prank(alice);
        token.approve(address(locker), type(uint256).max);
    }

    // ── createLock validation ─────────────────────────────────────────────────

    function test_revert_ZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(MultiPoolsTokenLocker.ZeroAmount.selector);
        locker.createLock(address(token), bob, 0, YEAR, 0);
    }

    function test_revert_ZeroDuration() public {
        vm.prank(alice);
        vm.expectRevert(MultiPoolsTokenLocker.ZeroDuration.selector);
        locker.createLock(address(token), bob, 1 ether, 0, 0);
    }

    function test_revert_ZeroAddress_token() public {
        vm.prank(alice);
        vm.expectRevert(MultiPoolsTokenLocker.ZeroAddress.selector);
        locker.createLock(address(0), bob, 1 ether, YEAR, 0);
    }

    function test_revert_ZeroAddress_beneficiary() public {
        vm.prank(alice);
        vm.expectRevert(MultiPoolsTokenLocker.ZeroAddress.selector);
        locker.createLock(address(token), address(0), 1 ether, YEAR, 0);
    }

    function test_revert_BadInterval_greaterThanDuration() public {
        vm.prank(alice);
        vm.expectRevert(MultiPoolsTokenLocker.BadInterval.selector);
        locker.createLock(address(token), bob, 1 ether, WEEK, MONTH);
    }

    function test_revert_NotBeneficiary() public {
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, 1 ether, YEAR, 0);

        vm.warp(block.timestamp + YEAR + 1);
        vm.prank(alice); // wrong caller
        vm.expectRevert(MultiPoolsTokenLocker.NotBeneficiary.selector);
        locker.release(id);
    }

    function test_revert_NothingReleasable_beforeCliff() public {
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, 1 ether, YEAR, 0);

        vm.warp(block.timestamp + YEAR - 1); // 1 second before cliff
        vm.prank(bob);
        vm.expectRevert(MultiPoolsTokenLocker.NothingReleasable.selector);
        locker.release(id);
    }

    // ── Cliff vesting (unlockInterval == 0) ──────────────────────────────────

    function test_cliff_fullReleaseAfterDuration() public {
        uint256 amount = 1_000_000 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, YEAR, 0);

        uint256 balBefore = token.balanceOf(bob);

        // Exactly at cliff end
        vm.warp(block.timestamp + YEAR);
        assertEq(locker.releasable(id), amount);

        vm.prank(bob);
        locker.release(id);

        assertEq(token.balanceOf(bob), balBefore + amount);
        assertEq(locker.releasable(id), 0);

        // Lock should be inactive now
        (,,,,,, uint256 released, bool active) = locker.locks(id);
        assertEq(released, amount);
        assertFalse(active);
    }

    function test_cliff_nothingMidway() public {
        uint256 amount = 1_000_000 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, YEAR, 0);

        vm.warp(block.timestamp + YEAR / 2);
        assertEq(locker.releasable(id), 0);
        assertEq(locker.vestedAt(id, block.timestamp), 0);
    }

    function test_cliff_longAfterDuration() public {
        uint256 amount = 500_000 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, WEEK, 0);

        vm.warp(block.timestamp + 2 * YEAR); // way past cliff
        assertEq(locker.releasable(id), amount);
    }

    // ── Linear / weekly vesting ───────────────────────────────────────────────

    function test_weekly_linearRelease() public {
        // Use an explicit known baseline to avoid block.timestamp re-evaluation quirks in Foundry.
        uint256 T0 = 100_000;
        vm.warp(T0);

        uint256 amount = 520 ether; // 520 / 52 weeks = 10 ether/week
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, 52 * WEEK, WEEK);

        // After 1 week: 10 ether releasable
        vm.warp(T0 + WEEK);
        assertEq(locker.releasable(id), 10 ether);

        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 10 ether);

        // After 2 weeks total: 10 more
        vm.warp(T0 + 2 * WEEK);
        assertEq(locker.releasable(id), 10 ether);

        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 20 ether);
    }

    function test_weekly_partialThenFull() public {
        uint256 amount = 1_000 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, 10 * WEEK, WEEK);

        // Claim at week 3
        vm.warp(block.timestamp + 3 * WEEK);
        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 300 ether);

        // Jump to end — remaining 700 releasable
        vm.warp(block.timestamp + 10 * WEEK);
        assertEq(locker.releasable(id), 700 ether);
        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 1_000 ether);
    }

    function test_weekly_nothingBetweenPeriods() public {
        uint256 amount = 700 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, 7 * WEEK, WEEK);

        // Between week 0 and week 1: nothing
        vm.warp(block.timestamp + WEEK - 1);
        assertEq(locker.releasable(id), 0);

        // Exactly at week 1: 100 ether
        vm.warp(block.timestamp + 1);
        assertEq(locker.releasable(id), 100 ether);
    }

    // ── Monthly vesting (4 weeks = 28 days) ──────────────────────────────────

    function test_monthly_linearRelease() public {
        uint256 amount        = 1_200 ether;
        uint256 monthInterval = 4 * WEEK;
        uint256 dur           = 12 * monthInterval; // 12 months
        uint256 start         = block.timestamp;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, dur, monthInterval);

        // After 3 months: 300 ether releasable — claim it
        vm.warp(start + 3 * monthInterval);
        assertEq(locker.releasable(id), 300 ether);
        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 300 ether);

        // After 12 months: remaining 900 ether releasable
        vm.warp(start + 12 * monthInterval);
        assertEq(locker.releasable(id), 900 ether);
        vm.prank(bob);
        locker.release(id);
        assertEq(token.balanceOf(bob), 1_200 ether);
    }

    // ── Quarterly vesting (13 weeks) ─────────────────────────────────────────

    function test_quarterly_release() public {
        uint256 amount        = 400 ether;
        uint256 qInterval     = 13 * WEEK;
        uint256 dur           = 4 * qInterval; // 4 quarters = 1 year
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, dur, qInterval);

        vm.warp(block.timestamp + qInterval);
        assertEq(locker.releasable(id), 100 ether);

        vm.warp(block.timestamp + qInterval);
        assertEq(locker.releasable(id), 200 ether);
    }

    // ── Index views ───────────────────────────────────────────────────────────

    function test_locksByBeneficiary() public {
        vm.startPrank(alice);
        uint256 id1 = locker.createLock(address(token), bob, 1 ether, WEEK, 0);
        uint256 id2 = locker.createLock(address(token), bob, 2 ether, MONTH, 0);
        uint256 id3 = locker.createLock(address(token), alice, 3 ether, YEAR, 0);
        vm.stopPrank();

        uint256[] memory bobLocks   = locker.locksByBeneficiary(bob);
        uint256[] memory aliceLocks = locker.locksByBeneficiary(alice);

        assertEq(bobLocks.length, 2);
        assertEq(bobLocks[0], id1);
        assertEq(bobLocks[1], id2);
        assertEq(aliceLocks.length, 1);
        assertEq(aliceLocks[0], id3);
    }

    function test_locksByToken() public {
        vm.startPrank(alice);
        uint256 id1 = locker.createLock(address(token), bob,   1 ether, WEEK, 0);
        uint256 id2 = locker.createLock(address(token), alice, 2 ether, MONTH, 0);
        vm.stopPrank();

        uint256[] memory tLocks = locker.locksByToken(address(token));
        assertEq(tLocks.length, 2);
        assertEq(tLocks[0], id1);
        assertEq(tLocks[1], id2);
    }

    function test_getLocks_batch() public {
        vm.startPrank(alice);
        uint256 id1 = locker.createLock(address(token), bob,   1 ether, WEEK, 0);
        uint256 id2 = locker.createLock(address(token), alice, 5 ether, YEAR, WEEK);
        vm.stopPrank();

        uint256[] memory ids = new uint256[](2);
        ids[0] = id1; ids[1] = id2;
        MultiPoolsTokenLocker.LockSchedule[] memory ls = locker.getLocks(ids);

        assertEq(ls[0].totalAmount, 1 ether);
        assertEq(ls[0].unlockInterval, 0);
        assertEq(ls[1].totalAmount, 5 ether);
        assertEq(ls[1].unlockInterval, WEEK);
    }

    // ── Events ────────────────────────────────────────────────────────────────

    function test_emitsLockCreated() public {
        uint256 amount = 100 ether;
        vm.prank(alice);
        vm.expectEmit(true, true, true, true);
        emit MultiPoolsTokenLocker.LockCreated(1, address(token), bob, amount, block.timestamp, YEAR, 0);
        locker.createLock(address(token), bob, amount, YEAR, 0);
    }

    function test_emitsReleased() public {
        uint256 amount = 100 ether;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, WEEK, 0);

        vm.warp(block.timestamp + WEEK);
        vm.prank(bob);
        vm.expectEmit(true, true, true, true);
        emit MultiPoolsTokenLocker.Released(id, address(token), bob, amount, amount);
        locker.release(id);
    }

    // ── lockId monotonic ─────────────────────────────────────────────────────

    function test_lockIdMonotonic() public {
        vm.startPrank(alice);
        uint256 id1 = locker.createLock(address(token), bob, 1 ether, WEEK, 0);
        uint256 id2 = locker.createLock(address(token), bob, 1 ether, WEEK, 0);
        uint256 id3 = locker.createLock(address(token), bob, 1 ether, WEEK, 0);
        vm.stopPrank();
        assertEq(id1, 1);
        assertEq(id2, 2);
        assertEq(id3, 3);
        assertEq(locker.nextLockId(), 4);
    }

    // ── vestedAt ─────────────────────────────────────────────────────────────

    function test_vestedAt_beforeStart() public {
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, 1 ether, YEAR, WEEK);
        assertEq(locker.vestedAt(id, block.timestamp - 1), 0);
    }

    function test_vestedAt_afterEnd() public {
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, 1 ether, YEAR, WEEK);
        assertEq(locker.vestedAt(id, block.timestamp + 2 * YEAR), 1 ether);
    }

    // ── Custom duration (e.g. 2 years) ───────────────────────────────────────

    function test_customDuration_2Years() public {
        uint256 amount = 2_000 ether;
        uint256 dur    = 2 * YEAR;
        vm.prank(alice);
        uint256 id = locker.createLock(address(token), bob, amount, dur, MONTH);

        // After 6 months (180 days ≈ 6 * 30 = 180 days)
        // totalPeriods = 730 days / 30 days = 24 periods
        // periodsElapsed after 180 days = 180/30 = 6
        // vested = 2000 * 6/24 = 500
        vm.warp(block.timestamp + 6 * MONTH);
        assertEq(locker.releasable(id), 500 ether);
    }
}
