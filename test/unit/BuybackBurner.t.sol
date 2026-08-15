// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {BuybackBurner} from "../../src/BuybackBurner.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Mock token that tracks burns (transfers to 0xdead)
contract MockBurnToken {
    mapping(address => uint256) internal _bal;
    uint256 public totalBurned;

    constructor(address recipient, uint256 supply) {
        _bal[recipient] = supply;
    }

    function balanceOf(address a) external view returns (uint256) { return _bal[a]; }
    function totalSupply() external pure returns (uint256) { return 69_000_000_000e18; }

    function mint(address to, uint256 amount) external { _bal[to] += amount; }

    function transfer(address to, uint256 amount) external returns (bool) {
        _bal[msg.sender] -= amount;
        _bal[to] += amount;
        if (to == address(0xdead)) totalBurned += amount;
        return true;
    }
    function transferFrom(address, address, uint256) external pure returns (bool) { return true; }
    function approve(address, uint256) external pure returns (bool) { return true; }
}

/// @notice Mock SwapHelper that mints tokens to the caller when called
contract MockSwapHelper {
    MockBurnToken public token;
    uint256 public tokensOut;

    constructor(MockBurnToken _token, uint256 _tokensOut) {
        token     = _token;
        tokensOut = _tokensOut;
    }

    // Mint tokens to the burner (msg.sender) simulating a swap output
    fallback(bytes calldata) external payable returns (bytes memory) {
        token.mint(msg.sender, tokensOut);
        return abi.encode(tokensOut);
    }

    receive() external payable {}
}

contract BuybackBurnerTest is Test {

    BuybackBurner    burner;
    MockBurnToken    token;
    MockSwapHelper   swapHelper;

    address owner    = makeAddr("owner");
    address stranger = makeAddr("stranger");

    bytes32 constant PID = keccak256("pool1");

    uint256 constant THRESHOLD = 0.01 ether;
    uint256 constant TOKENS_OUT = 1_000_000e18;

    function setUp() public {
        token      = new MockBurnToken(address(this), 1_000_000_000e18);
        swapHelper = new MockSwapHelper(token, TOKENS_OUT);
        burner     = new BuybackBurner(address(swapHelper), owner);
        // Deployer gets one-time right to call setFactory; test contract IS the deployer
        burner.setFactory(address(this));
        burner.registerPool(PID, address(token));
    }

    // ── registerPool ──────────────────────────────────────────────────────────

    function test_registerPool_onlyOnce() public {
        vm.expectRevert("Buyback: already registered");
        burner.registerPool(PID, address(token));
    }

    function test_registerPool_zeroToken_reverts() public {
        vm.expectRevert("Buyback: zero token");
        burner.registerPool(keccak256("pool2"), address(0));
    }

    // ── addFunds ──────────────────────────────────────────────────────────────

    function test_addFunds_accumulates() public {
        burner.addFunds{value: 0.005 ether}(PID);
        burner.addFunds{value: 0.005 ether}(PID);
        assertEq(burner.pendingEth(PID), 0.01 ether);
    }

    function test_addFunds_zeroReverts() public {
        vm.expectRevert("Buyback: zero value");
        burner.addFunds{value: 0}(PID);
    }

    // ── executeBuyback ────────────────────────────────────────────────────────

    function test_executeBuyback_thresholdNotMet_reverts() public {
        burner.addFunds{value: THRESHOLD - 1}(PID);
        vm.expectRevert("Buyback: threshold not met");
        burner.executeBuyback(PID, "", 0);
    }

    function test_executeBuyback_success() public {
        burner.addFunds{value: THRESHOLD}(PID);
        // Give swapHelper some tokens first
        token.mint(address(swapHelper), TOKENS_OUT);

        burner.executeBuyback(PID, abi.encode("swap"), 0);

        // ETH spent
        assertEq(burner.pendingEth(PID), 0);
        // Tokens burned to 0xdead
        assertGt(token.balanceOf(address(0xdead)), 0);
    }

    function test_executeBuyback_permissionless() public {
        // Anyone can trigger if threshold met
        burner.addFunds{value: THRESHOLD}(PID);
        token.mint(address(swapHelper), TOKENS_OUT);
        vm.prank(stranger);
        burner.executeBuyback(PID, abi.encode("swap"), 0);
    }

    // ── setSwapHelper ─────────────────────────────────────────────────────────

    function test_setSwapHelper_onlyOwner() public {
        vm.prank(stranger);
        vm.expectRevert("Buyback: not owner");
        burner.setSwapHelper(address(swapHelper));
    }

    function test_setSwapHelper_success() public {
        address newHelper = makeAddr("newHelper");
        vm.prank(owner);
        burner.setSwapHelper(newHelper);
        assertEq(burner.swapHelper(), newHelper);
    }
}
