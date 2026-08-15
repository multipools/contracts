// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

// ── Minimal DVN interface (subset of ILayerZeroDVN) ──────────────────────────

interface ILayerZeroDVN {
    struct AssignJobParam {
        uint32  dstEid;
        bytes   packetHeader;
        bytes32 payloadHash;
        uint64  confirmations;
        address sender;
    }

    function assignJob(AssignJobParam calldata _param, bytes calldata _options)
        external payable returns (uint256 fee);

    function getFee(
        uint32  _dstEid,
        uint64  _confirmations,
        address _sender,
        bytes calldata _options
    ) external view returns (uint256 fee);
}

// ── Minimal IReceiveUlnE2 ────────────────────────────────────────────────────

interface IReceiveUlnE2 {
    function verify(
        bytes calldata _packetHeader,
        bytes32        _payloadHash,
        uint64         _confirmations
    ) external;

    /// @notice Finalise DVN vote — write payloadHash into EndpointV2 so lzReceive can execute.
    /// Permissionless once the DVN threshold is met.
    function commitVerification(
        bytes calldata _packetHeader,
        bytes32        _payloadHash
    ) external;
}

/**
 * @title  MultiPoolsDVN
 * @notice Custom LayerZero DVN for MultiPools OFT tokens.
 *
 * V2: replaces single dvnSigner with isValidSigner mapping (one wallet per route direction).
 *     Adds verifyAndCommit() — atomic verify + commitVerification in one tx on ALL chains,
 *     eliminating the extra nonce and 2-15 min "ULN still verifying" polling loop.
 *
 * Per-chain signer assignment (2 wallets per chain = the 2 routes that land on that chain):
 *   ETH:  KEEPER_PK_RBH_ETH  + KEEPER_PK_BASE_ETH
 *   Base: KEEPER_PK_ETH_BASE + KEEPER_PK_RBH_BASE
 *   RBH:  KEEPER_PK_ETH_RBH  + KEEPER_PK_BASE_RBH
 *
 * Keeper-sovereign: all admin functions callable by owner OR keeper.
 * After owner renounces, keeper manages signer rotation permanently.
 *
 * @custom:url https://multipools.trade
 */
contract MultiPoolsDVN is Ownable {
    using ECDSA           for bytes32;
    using MessageHashUtils for bytes32;

    // ── RecvULN per chain ────────────────────────────────────────────────────
    address constant ETH_RECV_ULN  = 0xc02Ab410f0734EFa3F14628780e6e695156024C2;
    address constant BASE_RECV_ULN = 0xc70AB6f32772f59fBfc23889Caf4Ba3376C84bAf;
    address constant RBH_RECV_ULN  = 0xe1844c5D63a9543023008D332Bd3d2e6f1FE1043;

    uint256 constant ETH_CHAIN_ID  = 1;
    uint256 constant BASE_CHAIN_ID = 8453;
    uint256 constant RBH_CHAIN_ID  = 4663;

    // ── State ────────────────────────────────────────────────────────────────

    /// @notice Per-route signing wallets registered as valid DVN signers for this chain.
    mapping(address => bool) public isValidSigner;
    address public keeper;
    mapping(bytes32 => bool) public usedMessageHashes;

    // ── Events ───────────────────────────────────────────────────────────────

    event JobAssigned(
        uint32  indexed dstEid,
        bytes           packetHeader,
        bytes32 indexed payloadHash,
        uint64          confirmations,
        address indexed sender
    );

    event Verified(
        bytes32 indexed messageHash,
        uint32  indexed srcEid,
        bytes32 indexed payloadHash
    );

    event SignerUpdated(address indexed signer, bool valid);
    event KeeperUpdated(address indexed oldKeeper, address indexed newKeeper);

    // ── Auth ─────────────────────────────────────────────────────────────────

    /// @dev Callable by owner OR keeper — survives owner renounce.
    modifier onlyAuth() {
        if (msg.sender != owner() && msg.sender != keeper) revert OwnableUnauthorizedAccount(msg.sender);
        _;
    }

    // ── Constructor ──────────────────────────────────────────────────────────

    /// @param signers_  Initial valid signing wallets (the 2 route wallets for this dest chain).
    /// @param keeper_   Keeper wallet — admin after owner renounce.
    constructor(address[] memory signers_, address keeper_) Ownable(msg.sender) {
        require(keeper_        != address(0), "DVN: zero keeper");
        require(signers_.length > 0,          "DVN: no signers");
        keeper = keeper_;
        for (uint256 i = 0; i < signers_.length; i++) {
            require(signers_[i] != address(0), "DVN: zero signer");
            isValidSigner[signers_[i]] = true;
            emit SignerUpdated(signers_[i], true);
        }
    }

    // ── ILayerZeroDVN — source-chain side ────────────────────────────────────

    function assignJob(
        ILayerZeroDVN.AssignJobParam calldata _param,
        bytes calldata /* _options */
    ) external payable returns (uint256) {
        emit JobAssigned(
            _param.dstEid,
            _param.packetHeader,
            _param.payloadHash,
            _param.confirmations,
            _param.sender
        );
        return 0;
    }

    function getFee(uint32, uint64, address, bytes calldata) external pure returns (uint256) {
        return 0;
    }

    // ── verifyAndCommit — primary path (atomic verify + commit in one tx) ────

    /**
     * @notice Verify a cross-chain packet AND commit it to the ULN in one transaction.
     *
     * Combining verify() + commitVerification() atomically:
     *   - 1 nonce per bridge instead of 2-3
     *   - Eliminates the 2-15 min "ULN still verifying" polling loop
     *   - Works on ETH, Base, and RBH — no Multicall3 dependency
     *
     * The caller (route keeper wallet) MUST be registered in isValidSigner.
     * The signature is EIP-191 over keccak256(packetHeader ++ payloadHash ++ block.chainid).
     */
    function verifyAndCommit(
        bytes calldata  _packetHeader,
        bytes32         _payloadHash,
        uint64          _confirmations,
        bytes calldata  _signature
    ) external {
        bytes32 rawHash = keccak256(abi.encodePacked(_packetHeader, _payloadHash, block.chainid));
        bytes32 ethHash = rawHash.toEthSignedMessageHash();

        require(!usedMessageHashes[ethHash], "DVN: already verified");
        usedMessageHashes[ethHash] = true;

        address recovered = ethHash.recover(_signature);
        require(isValidSigner[recovered], "DVN: invalid signature");

        uint32 srcEid;
        if (_packetHeader.length >= 5) {
            srcEid = uint32(uint8(_packetHeader[1])) << 24
                   | uint32(uint8(_packetHeader[2])) << 16
                   | uint32(uint8(_packetHeader[3])) << 8
                   | uint32(uint8(_packetHeader[4]));
        }

        emit Verified(ethHash, srcEid, _payloadHash);

        IReceiveUlnE2 uln = IReceiveUlnE2(_recvUln());
        uln.verify(_packetHeader, _payloadHash, _confirmations);
        uln.commitVerification(_packetHeader, _payloadHash);
    }

    // ── verify — kept for recovery path only ─────────────────────────────────

    /**
     * @notice Verify only (no commit). Kept for the keeper's recovery path:
     * when usedMessageHashes=true but commitVerification was never called,
     * the keeper calls ReceiveUln302.commitVerification() directly (permissionless).
     *
     * Normal bridges should use verifyAndCommit() instead.
     */
    function verify(
        bytes calldata  _packetHeader,
        bytes32         _payloadHash,
        uint64          _confirmations,
        bytes calldata  _signature
    ) external {
        bytes32 rawHash = keccak256(abi.encodePacked(_packetHeader, _payloadHash, block.chainid));
        bytes32 ethHash = rawHash.toEthSignedMessageHash();

        require(!usedMessageHashes[ethHash], "DVN: already verified");
        usedMessageHashes[ethHash] = true;

        address recovered = ethHash.recover(_signature);
        require(isValidSigner[recovered], "DVN: invalid signature");

        uint32 srcEid;
        if (_packetHeader.length >= 5) {
            srcEid = uint32(uint8(_packetHeader[1])) << 24
                   | uint32(uint8(_packetHeader[2])) << 16
                   | uint32(uint8(_packetHeader[3])) << 8
                   | uint32(uint8(_packetHeader[4]));
        }

        emit Verified(ethHash, srcEid, _payloadHash);
        IReceiveUlnE2(_recvUln()).verify(_packetHeader, _payloadHash, _confirmations);
    }

    // ── Admin (owner OR keeper) ───────────────────────────────────────────────

    function setSigner(address signer, bool valid) external onlyAuth {
        require(signer != address(0), "DVN: zero signer");
        isValidSigner[signer] = valid;
        emit SignerUpdated(signer, valid);
    }

    function setSignerBatch(address[] calldata signers, bool valid) external onlyAuth {
        for (uint256 i = 0; i < signers.length; i++) {
            require(signers[i] != address(0), "DVN: zero signer");
            isValidSigner[signers[i]] = valid;
            emit SignerUpdated(signers[i], valid);
        }
    }

    function setKeeper(address newKeeper) external onlyAuth {
        require(newKeeper != address(0), "DVN: zero keeper");
        emit KeeperUpdated(keeper, newKeeper);
        keeper = newKeeper;
    }

    function withdraw() external onlyAuth {
        uint256 bal = address(this).balance;
        require(bal > 0, "DVN: nothing to withdraw");
        payable(msg.sender).transfer(bal);
    }

    // ── Helpers ──────────────────────────────────────────────────────────────

    function messageHash(
        bytes calldata _packetHeader,
        bytes32        _payloadHash,
        uint256        _dstChainId
    ) external pure returns (bytes32 raw, bytes32 ethSigned) {
        raw       = keccak256(abi.encodePacked(_packetHeader, _payloadHash, _dstChainId));
        ethSigned = raw.toEthSignedMessageHash();
    }

    function _recvUln() internal view returns (address) {
        uint256 cid = block.chainid;
        if (cid == ETH_CHAIN_ID)  return ETH_RECV_ULN;
        if (cid == BASE_CHAIN_ID) return BASE_RECV_ULN;
        if (cid == RBH_CHAIN_ID)  return RBH_RECV_ULN;
        revert("DVN: unsupported chain");
    }
}
