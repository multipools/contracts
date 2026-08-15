// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface IMultiPoolsTokenV1 {
    function crosschainBurn(address from, uint256 amount) external;
    function crosschainMint(address to, uint256 amount) external;
}

/**
 * @title  MultiPoolsBridge
 * @notice Cross-chain bridge for V1 MultiPools tokens — burn on source, mint on destination.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsBridge {

    address public immutable owner;
    address public keeper;
    uint256 public bridgeNonce;

    mapping(uint256 srcChainId => mapping(uint256 nonce => bool)) public delivered;

    event BridgeOut(uint256 indexed nonce, address indexed token, uint256 amount, uint32 destChain, address recipient);
    event BridgeIn(uint256 indexed nonce, uint256 indexed srcChainId, address indexed token, uint256 amount, address recipient);
    event KeeperSet(address indexed keeper);

    modifier onlyOwner()  { require(msg.sender == owner,  "Bridge: not owner");  _; }
    modifier onlyKeeper() { require(msg.sender == keeper, "Bridge: not keeper"); _; }

    constructor() {
        owner = msg.sender;
    }

    function setKeeper(address k) external onlyOwner {
        keeper = k;
        emit KeeperSet(k);
    }

    function bridge(
        address token,
        uint256 amount,
        uint32  destChain,
        address recipient
    ) external {
        require(amount    > 0,           "Bridge: zero amount");
        require(recipient != address(0), "Bridge: zero recipient");
        require(
            IERC20(token).transferFrom(msg.sender, address(this), amount),
            "Bridge: transferFrom failed"
        );
        IMultiPoolsTokenV1(token).crosschainBurn(address(this), amount);
        uint256 nonce = ++bridgeNonce;
        emit BridgeOut(nonce, token, amount, destChain, recipient);
    }

    function deliver(
        uint256 srcChainId,
        uint256 nonce,
        address token,
        uint256 amount,
        address recipient
    ) external onlyKeeper {
        require(!delivered[srcChainId][nonce], "Bridge: already delivered");
        delivered[srcChainId][nonce] = true;
        IMultiPoolsTokenV1(token).crosschainMint(recipient, amount);
        emit BridgeIn(nonce, srcChainId, token, amount, recipient);
    }
}
