// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import {MultiPoolsDVN, ILayerZeroDVN} from "../../src/MultiPoolsDVN.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

/**
 * @title  MultiPoolsDVN Unit Tests
 * @notice Tests all DVN logic without requiring live LZ endpoint or RecvULN.
 *
 *  Coverage:
 *   - assignJob: emits JobAssigned, returns fee=0, payable
 *   - getFee: always 0
 *   - verify: valid sig succeeds, invalid sig reverts, replay reverts
 *   - setDvnSigner: owner-only, zero-address guard, emits event
 *   - withdraw: owner-only, transfers ETH
 *   - messageHash: pure helper returns correct values
 *   - _recvUln: reverts on unsupported chain (tested via verify on chain 999)
 */
contract MultiPoolsDVNTest is Test {
    using MessageHashUtils for bytes32;

    // ── Fixture ──────────────────────────────────────────────────────────────

    uint256 constant SIGNER_PK  = 0xDEADBEEF_DEADBEEF_DEADBEEF_DEADBEEF_DEADBEEF_DEADBEEF_DEADBEEF_DEAD;
    address         signerAddr;

    address constant OWNER   = address(0xAA01);
    address constant STRANGER = address(0xBB02);

    MultiPoolsDVN dvn;

    // Dummy RecvULN mock — records verify() calls
    RecvUlnMock recvUlnMock;

    function setUp() public {
        signerAddr = vm.addr(SIGNER_PK);

        // Deploy on ETH mainnet fork (chain 1) so _recvUln() returns ETH_RECV_ULN
        vm.chainId(1);

        vm.prank(OWNER);
        address[] memory signers = new address[](1);
        signers[0] = signerAddr;
        dvn = new MultiPoolsDVN(signers, OWNER); // keeper = OWNER for tests

        // Etch our mock at the ETH RecvULN address so verify() / verifyAndCommit() calls succeed
        recvUlnMock = new RecvUlnMock();
        vm.etch(0xc02Ab410f0734EFa3F14628780e6e695156024C2, address(recvUlnMock).code);
    }

    // ── getFee ───────────────────────────────────────────────────────────────

    function test_getFee_alwaysZero() public view {
        assertEq(dvn.getFee(30416, 15, address(0x1), ""), 0);
        assertEq(dvn.getFee(30184, 5,  address(0x2), "opts"), 0);
    }

    // ── assignJob ────────────────────────────────────────────────────────────

    function test_assignJob_emitsJobAssigned() public {
        bytes memory header = _dummyHeader(30101, 30416);
        bytes32 payloadHash = keccak256("payload");
        uint64  confs       = 15;
        address sender      = address(0xCAFE);

        ILayerZeroDVN.AssignJobParam memory param = _mkParam(30416, header, payloadHash, confs, sender);

        vm.expectEmit(true, true, true, true);
        emit MultiPoolsDVN.JobAssigned(30416, header, payloadHash, confs, sender);

        uint256 fee = dvn.assignJob(param, "");
        assertEq(fee, 0);
    }

    function test_assignJob_acceptsEth_returnsZeroFee() public {
        ILayerZeroDVN.AssignJobParam memory param =
            _mkParam(30416, _dummyHeader(30101, 30416), keccak256("p"), 5, address(0x1));

        uint256 fee = dvn.assignJob{value: 1 ether}(param, "");
        assertEq(fee, 0);
        assertEq(address(dvn).balance, 1 ether);
    }

    // ── verify ───────────────────────────────────────────────────────────────

    function test_verify_validSig_succeeds() public {
        bytes memory header = _dummyHeader(30416, 30101); // RBH→ETH, verified on ETH (chainId 1)
        bytes32 payloadHash = keccak256("test payload");
        uint64  confs       = 5;

        bytes memory sig = _sign(header, payloadHash, block.chainid);

        dvn.verify(header, payloadHash, confs, sig);
        // RecvULN mock must have been called — check storage
        assertTrue(RecvUlnMock(0xc02Ab410f0734EFa3F14628780e6e695156024C2).called());
    }

    function test_verify_invalidSig_reverts() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("test");
        uint64  confs       = 5;

        // Sign with wrong key
        uint256 wrongKey = 0x1234;
        bytes32 raw      = keccak256(abi.encodePacked(header, payloadHash, block.chainid));
        bytes32 eth      = raw.toEthSignedMessageHash();
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(wrongKey, eth);
        bytes memory badSig = abi.encodePacked(r, s, v);

        vm.expectRevert("DVN: invalid signature");
        dvn.verify(header, payloadHash, confs, badSig);
    }

    function test_verify_replay_reverts() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("replay test");
        uint64  confs       = 5;
        bytes memory sig    = _sign(header, payloadHash, block.chainid);

        dvn.verify(header, payloadHash, confs, sig);

        vm.expectRevert("DVN: already verified");
        dvn.verify(header, payloadHash, confs, sig);
    }

    function test_verify_crossChainReplay_reverts() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("cross-chain replay");
        uint64  confs       = 5;

        // Sign for chain 1
        bytes memory sigChain1 = _sign(header, payloadHash, 1);

        // Pretend we're on Base (chain 8453) — mock Base RecvULN
        RecvUlnMock baseMock = new RecvUlnMock();
        vm.etch(0xc70AB6f32772f59fBfc23889Caf4Ba3376C84bAf, address(baseMock).code);
        vm.chainId(8453);

        // Sig was for chain 1, not 8453 — must fail
        vm.expectRevert("DVN: invalid signature");
        dvn.verify(header, payloadHash, confs, sigChain1);
    }

    // ── messageHash helper ───────────────────────────────────────────────────

    function test_messageHash_matchesVerifyLogic() public view {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("hash test");
        uint256 dstChainId  = 1;

        (bytes32 raw, bytes32 ethSigned) = dvn.messageHash(header, payloadHash, dstChainId);

        bytes32 expectedRaw = keccak256(abi.encodePacked(header, payloadHash, dstChainId));
        assertEq(raw, expectedRaw);
        assertEq(ethSigned, expectedRaw.toEthSignedMessageHash());
    }

    // ── setSigner ────────────────────────────────────────────────────────────

    function test_setSigner_ownerAdds() public {
        address newSigner = address(0xFAFA);
        vm.prank(OWNER);
        vm.expectEmit(true, true, false, false);
        emit MultiPoolsDVN.SignerUpdated(newSigner, true);
        dvn.setSigner(newSigner, true);
        assertTrue(dvn.isValidSigner(newSigner));
    }

    function test_setSigner_ownerRevokes() public {
        vm.prank(OWNER);
        dvn.setSigner(signerAddr, false);
        assertFalse(dvn.isValidSigner(signerAddr));
    }

    function test_setSigner_strangerReverts() public {
        vm.prank(STRANGER);
        vm.expectRevert();
        dvn.setSigner(address(0xFAFA), true);
    }

    function test_setSigner_zeroReverts() public {
        vm.prank(OWNER);
        vm.expectRevert("DVN: zero signer");
        dvn.setSigner(address(0), true);
    }

    function test_setSignerBatch_ownerSucceeds() public {
        address s1 = address(0xB1B1);
        address s2 = address(0xB2B2);
        address[] memory batch = new address[](2);
        batch[0] = s1; batch[1] = s2;
        vm.prank(OWNER);
        dvn.setSignerBatch(batch, true);
        assertTrue(dvn.isValidSigner(s1));
        assertTrue(dvn.isValidSigner(s2));
    }

    // ── withdraw ─────────────────────────────────────────────────────────────

    function test_withdraw_ownerGetsFunds() public {
        // Send ETH via assignJob
        ILayerZeroDVN.AssignJobParam memory param =
            _mkParam(30416, _dummyHeader(30101, 30416), keccak256("w"), 5, address(0x1));
        dvn.assignJob{value: 2 ether}(param, "");

        uint256 before = OWNER.balance;
        vm.prank(OWNER);
        dvn.withdraw();
        assertEq(OWNER.balance, before + 2 ether);
    }

    function test_withdraw_emptyReverts() public {
        vm.prank(OWNER);
        vm.expectRevert("DVN: nothing to withdraw");
        dvn.withdraw();
    }

    function test_withdraw_strangerReverts() public {
        ILayerZeroDVN.AssignJobParam memory param =
            _mkParam(30416, _dummyHeader(30101, 30416), keccak256("w"), 5, address(0x1));
        dvn.assignJob{value: 1 ether}(param, "");

        vm.prank(STRANGER);
        vm.expectRevert();
        dvn.withdraw();
    }

    // ── unsupported chain ────────────────────────────────────────────────────

    function test_verify_unsupportedChain_reverts() public {
        vm.chainId(999);
        bytes memory header = _dummyHeader(30999, 30101);
        bytes32 payloadHash = keccak256("unsupported");
        bytes memory sig    = _sign(header, payloadHash, 999);

        vm.expectRevert("DVN: unsupported chain");
        dvn.verify(header, payloadHash, 5, sig);
    }

    // ── verifyAndCommit ──────────────────────────────────────────────────────

    function test_verifyAndCommit_validSig_succeeds() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("vc test payload");
        uint64  confs       = 5;
        bytes memory sig    = _sign(header, payloadHash, block.chainid);

        dvn.verifyAndCommit(header, payloadHash, confs, sig);
        assertTrue(RecvUlnMock(0xc02Ab410f0734EFa3F14628780e6e695156024C2).verifyCalled());
        assertTrue(RecvUlnMock(0xc02Ab410f0734EFa3F14628780e6e695156024C2).commitCalled());
    }

    function test_verifyAndCommit_replay_reverts() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("vc replay");
        bytes memory sig    = _sign(header, payloadHash, block.chainid);

        dvn.verifyAndCommit(header, payloadHash, 5, sig);
        vm.expectRevert("DVN: already verified");
        dvn.verifyAndCommit(header, payloadHash, 5, sig);
    }

    function test_verifyAndCommit_invalidSig_reverts() public {
        bytes memory header = _dummyHeader(30416, 30101);
        bytes32 payloadHash = keccak256("vc invalid");
        bytes32 raw = keccak256(abi.encodePacked(header, payloadHash, block.chainid));
        bytes32 eth = raw.toEthSignedMessageHash();
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0x1234, eth);
        bytes memory badSig = abi.encodePacked(r, s, v);

        vm.expectRevert("DVN: invalid signature");
        dvn.verifyAndCommit(header, payloadHash, 5, badSig);
    }

    // ── constructor ──────────────────────────────────────────────────────────

    function test_constructor_zeroSignerReverts() public {
        address[] memory badSigners = new address[](1);
        badSigners[0] = address(0);
        vm.expectRevert("DVN: zero signer");
        new MultiPoolsDVN(badSigners, OWNER);
    }

    function test_constructor_emptySignersReverts() public {
        address[] memory empty = new address[](0);
        vm.expectRevert("DVN: no signers");
        new MultiPoolsDVN(empty, OWNER);
    }

    // ── Helpers ──────────────────────────────────────────────────────────────

    function _sign(
        bytes memory header,
        bytes32 payloadHash,
        uint256 chainId
    ) internal view returns (bytes memory) {
        bytes32 raw = keccak256(abi.encodePacked(header, payloadHash, chainId));
        bytes32 eth = raw.toEthSignedMessageHash();
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER_PK, eth);
        return abi.encodePacked(r, s, v);
    }

    /// @dev Minimal packet header: version(1) + srcEid(4) + ... + dstEid(4)
    ///      Real headers are longer but verify() only reads srcEid at offset 1-4.
    function _dummyHeader(uint32 srcEid, uint32 dstEid) internal pure returns (bytes memory) {
        return abi.encodePacked(
            uint8(1),                // version
            srcEid,                  // bytes 1-4: srcEid
            dstEid,                  // bytes 5-8: dstEid
            bytes32(0),              // sender (padded address)
            bytes32(0),              // nonce
            bytes32(0)               // receiver
        );
    }

    function _mkParam(
        uint32  dstEid,
        bytes memory header,
        bytes32 payloadHash,
        uint64  confs,
        address sender
    ) internal pure returns (ILayerZeroDVN.AssignJobParam memory) {
        return ILayerZeroDVN.AssignJobParam({
            dstEid:       dstEid,
            packetHeader: header,
            payloadHash:  payloadHash,
            confirmations: confs,
            sender:       sender
        });
    }
}

// ── RecvULN mock ─────────────────────────────────────────────────────────────

contract RecvUlnMock {
    bool private _verifyCalled;
    bool private _commitCalled;

    function verify(
        bytes calldata /* _packetHeader */,
        bytes32        /* _payloadHash */,
        uint64         /* _confirmations */
    ) external {
        _verifyCalled = true;
    }

    function commitVerification(
        bytes calldata /* _packetHeader */,
        bytes32        /* _payloadHash */
    ) external {
        _commitCalled = true;
    }

    function verifyCalled() external view returns (bool) { return _verifyCalled; }
    function commitCalled() external view returns (bool) { return _commitCalled; }
    /// @dev Legacy alias kept for existing tests that check called()
    function called() external view returns (bool) { return _verifyCalled; }
}
