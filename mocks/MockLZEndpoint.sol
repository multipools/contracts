// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MessagingParams, MessagingReceipt, MessagingFee}
    from "@layerzerolabs/lz-evm-protocol-v2/contracts/interfaces/ILayerZeroEndpointV2.sol";

/**
 * @title MockLZEndpoint
 * @notice Minimal ILayerZeroEndpointV2 mock for Foundry/Hardhat tests.
 *
 *  - setDelegate()  accepted, stored (OFT constructor calls this)
 *  - send()         no-op, returns an empty MessagingReceipt (no real cross-chain)
 *  - quote()        returns (0, 0) so factory needs lzFeeBuffer = 0 in tests
 *  - setSendLibrary / setReceiveLibrary / setConfig / getConfig  stubbed
 *
 * For Hardhat E2E: deploy this mock once, copy its runtime code via
 *   hardhat_setCode to the real LZ endpoint address (0x1a440...728c)
 * so MultiPoolsTokenFactoryV2 (which hardcodes that address) works unchanged.
 */
contract MockLZEndpoint {
    address public delegate;

    // ── ILayerZeroEndpointV2 ─────────────────────────────────────────────────

    function setDelegate(address d) external {
        delegate = d;
    }

    function send(
        MessagingParams calldata, /* _params */
        address                  /* _refundAddress */
    ) external payable returns (MessagingReceipt memory receipt) {
        // No-op: return zero-value receipt
        receipt.guid  = bytes32(0);
        receipt.nonce = 0;
        receipt.fee   = MessagingFee({ nativeFee: 0, lzTokenFee: 0 });
    }

    function quote(
        MessagingParams calldata, /* _params */
        address                  /* _sender */
    ) external pure returns (MessagingFee memory fee) {
        fee = MessagingFee({ nativeFee: 0, lzTokenFee: 0 });
    }

    // ── IMessageLib stubs ─────────────────────────────────────────────────────

    function setSendLibrary(address, uint32, address) external {}
    function setReceiveLibrary(address, uint32, address, uint256) external {}
    function setConfig(address, address, bytes calldata) external {}
    function getConfig(address, address, uint32, uint32) external pure returns (bytes memory) {
        return "";
    }

    // Accept ETH (factory may refund excess)
    receive() external payable {}
}
