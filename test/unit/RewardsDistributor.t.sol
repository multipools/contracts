// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {RewardsDistributor} from "../../src/RewardsDistributor.sol";

/// @notice Minimal ERC20 for rewards tests
contract MockRewardToken {
    mapping(address => uint256) private _balances;
    uint256 private _totalSupply;

    constructor(address recipient, uint256 supply) {
        _balances[recipient] = supply;
        _totalSupply = supply;
    }

    function balanceOf(address a) external view returns (uint256) { return _balances[a]; }
    function totalSupply() external view returns (uint256) { return _totalSupply; }

    // Test helper: set balance directly
    function setBalance(address a, uint256 v) external {
        _totalSupply = _totalSupply - _balances[a] + v;
        _balances[a] = v;
    }

    function transfer(address to, uint256 amt) external returns (bool) {
        _balances[msg.sender] -= amt;
        _balances[to] += amt;
        return true;
    }
}

contract RewardsDistributorTest is Test {

    RewardsDistributor dist;
    MockRewardToken    token;

    address alice    = makeAddr("alice");
    address bob      = makeAddr("bob");
    address stranger = makeAddr("stranger");

    uint256 constant SUPPLY      = 1_000_000e18;
    uint256 constant ALICE_BAL   = 300_000e18; // 30%
    uint256 constant BOB_BAL     = 200_000e18; // 20%

    function setUp() public {
        dist  = new RewardsDistributor();
        token = new MockRewardToken(address(this), SUPPLY);

        // Allocate balances
        token.setBalance(alice, ALICE_BAL);
        token.setBalance(bob, BOB_BAL);
        token.setBalance(address(this), SUPPLY - ALICE_BAL - BOB_BAL);
    }

    // ── addRewards ────────────────────────────────────────────────────────────

    function test_addRewards_zeroReverts() public {
        vm.expectRevert("Rewards: zero value");
        dist.addRewards{value: 0}(address(token));
    }

    function test_addRewards_updatesRate() public {
        uint256 reward = 1 ether;
        dist.addRewards{value: reward}(address(token));
        // rewardsPerTokenStored = reward * 1e18 / SUPPLY
        uint256 expected = reward * 1e18 / SUPPLY;
        assertEq(dist.rewardsPerTokenStored(address(token)), expected);
    }

    // ── earned ────────────────────────────────────────────────────────────────

    function test_earned_proportional() public {
        uint256 reward = 1 ether;
        dist.addRewards{value: reward}(address(token));

        // Alice holds 30% → earns 30% of reward
        uint256 aliceEarned = dist.earned(address(token), alice);
        uint256 bobEarned   = dist.earned(address(token), bob);

        assertApproxEqRel(aliceEarned, reward * 30 / 100, 1e14); // 0.01% tolerance
        assertApproxEqRel(bobEarned,   reward * 20 / 100, 1e14);
    }

    function test_earned_zeroForNewUser() public {
        dist.addRewards{value: 1 ether}(address(token));
        // stranger has no tokens → earns nothing
        assertEq(dist.earned(address(token), stranger), 0);
    }

    // ── claim ─────────────────────────────────────────────────────────────────

    function test_claim_basic() public {
        uint256 reward = 1 ether;
        dist.addRewards{value: reward}(address(token));

        uint256 expected = dist.earned(address(token), alice);
        uint256 balBefore = alice.balance;

        vm.prank(alice);
        uint256 claimed = dist.claim(address(token));

        assertEq(claimed, expected);
        assertEq(alice.balance - balBefore, expected);
        assertEq(dist.earned(address(token), alice), 0);
    }

    function test_claim_zeroPending_returnsZero() public {
        vm.prank(stranger);
        uint256 claimed = dist.claim(address(token));
        assertEq(claimed, 0); // no revert
    }

    function test_claim_doesNotAffectOtherUsers() public {
        dist.addRewards{value: 1 ether}(address(token));
        uint256 bobEarned = dist.earned(address(token), bob);

        vm.prank(alice);
        dist.claim(address(token));

        // Bob's pending unchanged
        assertApproxEqRel(dist.earned(address(token), bob), bobEarned, 1e14);
    }

    // ── Multiple reward deposits ───────────────────────────────────────────────

    function test_multiple_rewards_accumulate() public {
        dist.addRewards{value: 1 ether}(address(token));
        dist.addRewards{value: 1 ether}(address(token));

        uint256 aliceEarned = dist.earned(address(token), alice);
        assertApproxEqRel(aliceEarned, 2 ether * 30 / 100, 1e14);
    }

    function test_claim_then_more_rewards() public {
        dist.addRewards{value: 1 ether}(address(token));

        vm.prank(alice);
        dist.claim(address(token));

        // Add more rewards
        dist.addRewards{value: 1 ether}(address(token));

        // Alice earns from second deposit only
        uint256 earned = dist.earned(address(token), alice);
        assertApproxEqRel(earned, 1 ether * 30 / 100, 1e14);
    }

    // ── claimBatch ────────────────────────────────────────────────────────────

    function test_claimBatch() public {
        MockRewardToken token2 = new MockRewardToken(address(this), SUPPLY);
        token2.setBalance(alice, ALICE_BAL);

        dist.addRewards{value: 1 ether}(address(token));
        dist.addRewards{value: 2 ether}(address(token2));

        address[] memory tokens = new address[](2);
        tokens[0] = address(token);
        tokens[1] = address(token2);

        uint256 expected1 = dist.earned(address(token), alice);
        uint256 expected2 = dist.earned(address(token2), alice);
        uint256 balBefore = alice.balance;

        vm.prank(alice);
        uint256 total = dist.claimBatch(tokens);

        assertEq(total, expected1 + expected2);
        assertEq(alice.balance - balBefore, total);
    }
}
