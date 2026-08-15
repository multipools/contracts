// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title Bridge.t.sol
 * @notice Unit tests for MultiPoolsBridge (V1 bridge — legacy).
 *
 *  Uses an inline MockTokenV1 instead of importing MultiPoolsToken so that
 *  the bridge tests remain valid independently of the current token implementation.
 *
 *  Tests:
 *    - bridge() burns tokens and emits BridgeOut
 *    - bridge() requires approval
 *    - bridge() zero amount reverts
 *    - bridge() zero recipient reverts
 *    - deliver() mints tokens and emits BridgeIn
 *    - deliver() only callable by keeper
 *    - deliver() nonce replay reverts
 *    - setKeeper() only owner
 */

import {Test}            from "forge-std/Test.sol";
import {MultiPoolsBridge} from "../../src/MultiPoolsBridge.sol";
import {ERC20}           from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @dev Minimal V1-style token for bridge tests — not the current MultiPoolsToken.
contract MockTokenV1 is ERC20 {
    address public bridge;

    constructor(address bridge_, address mintTo, uint256 supply) ERC20("Mock", "MCK") {
        bridge = bridge_;
        _mint(mintTo, supply);
    }

    function crosschainBurn(address from, uint256 amount) external {
        require(msg.sender == bridge, "only bridge");
        _burn(from, amount);
    }

    function crosschainMint(address to, uint256 amount) external {
        require(msg.sender == bridge, "only bridge");
        _mint(to, amount);
    }
}

contract BridgeTest is Test {

    MultiPoolsBridge bridge;
    MockTokenV1      token;

    address owner    = address(this);
    address keeper   = makeAddr("keeper");
    address alice    = makeAddr("alice");
    address bob      = makeAddr("bob");
    address stranger = makeAddr("stranger");

    uint256 constant INITIAL = 23_000_000_000e18;

    function setUp() public {
        bridge = new MultiPoolsBridge();
        bridge.setKeeper(keeper);

        token = new MockTokenV1(address(bridge), alice, INITIAL);
    }

    // ── bridge() ──────────────────────────────────────────────────────────────

    function test_bridge_burnsTokens() public {
        uint256 amount = 1_000e18;
        vm.prank(alice);
        token.approve(address(bridge), amount);

        uint256 supplyBefore = token.totalSupply();
        vm.prank(alice);
        bridge.bridge(address(token), amount, 8453, bob);

        assertEq(token.totalSupply(), supplyBefore - amount, "Tokens must be burned");
        assertEq(token.balanceOf(alice), INITIAL - amount,   "Alice balance reduced");
    }

    function test_bridge_emitsBridgeOut() public {
        uint256 amount = 500e18;
        vm.prank(alice);
        token.approve(address(bridge), amount);

        vm.expectEmit(true, true, true, true);
        emit MultiPoolsBridge.BridgeOut(1, address(token), amount, 8453, bob); // nonce starts at 1

        vm.prank(alice);
        bridge.bridge(address(token), amount, 8453, bob);
    }

    function test_bridge_requiresApproval() public {
        vm.prank(alice);
        vm.expectRevert();
        bridge.bridge(address(token), 1_000e18, 8453, bob);
    }

    function test_bridge_zeroAmount_reverts() public {
        vm.prank(alice);
        token.approve(address(bridge), 1_000e18);

        vm.prank(alice);
        vm.expectRevert("Bridge: zero amount");
        bridge.bridge(address(token), 0, 8453, bob);
    }

    function test_bridge_zeroRecipient_reverts() public {
        vm.prank(alice);
        token.approve(address(bridge), 1_000e18);

        vm.prank(alice);
        vm.expectRevert("Bridge: zero recipient");
        bridge.bridge(address(token), 1_000e18, 8453, address(0));
    }

    // ── deliver() ─────────────────────────────────────────────────────────────

    // deliver(srcChainId, nonce, token, amount, recipient)

    function test_deliver_mintsTokens() public {
        uint256 amount = 1_500e18;
        uint256 nonce  = 42;

        vm.prank(keeper);
        bridge.deliver(1, nonce, address(token), amount, alice);

        assertEq(token.balanceOf(alice), INITIAL + amount);
    }

    function test_deliver_emitsBridgeIn() public {
        vm.expectEmit(true, true, true, true);
        emit MultiPoolsBridge.BridgeIn(7, 1, address(token), 1_000e18, alice);

        vm.prank(keeper);
        bridge.deliver(1, 7, address(token), 1_000e18, alice);
    }

    function test_deliver_onlyKeeper() public {
        vm.prank(stranger);
        vm.expectRevert("Bridge: not keeper");
        bridge.deliver(1, 1, address(token), 1e18, alice);
    }

    function test_deliver_nonceReplay_reverts() public {
        vm.startPrank(keeper);
        bridge.deliver(1, 99, address(token), 1e18, alice);

        vm.expectRevert("Bridge: already delivered");
        bridge.deliver(1, 99, address(token), 1e18, alice);
        vm.stopPrank();
    }

    // ── setKeeper() ───────────────────────────────────────────────────────────

    function test_setKeeper_onlyOwner() public {
        vm.prank(stranger);
        vm.expectRevert("Bridge: not owner");
        bridge.setKeeper(stranger);
    }

    function test_setKeeper_success() public {
        address newKeeper = makeAddr("newKeeper");
        bridge.setKeeper(newKeeper);
        assertEq(bridge.keeper(), newKeeper);
    }
}
