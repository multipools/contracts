// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {OApp, Origin, MessagingFee, MessagingReceipt}
    from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

interface IMultiPoolsFactory {
    function receiveRemote(bytes calldata payload) external;
}

/**
 * @title  MultiPoolsLZAdapter
 * @notice Thin OApp wrapper that sends/receives LayerZero messages on behalf of
 *         MultiPoolsLaunchpadFactory (proxy). Keeper-sovereign: setPeer and other
 *         admin functions callable by owner OR keeper after owner renounces.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsLZAdapter is OApp {

    address private constant _CANONICAL_LZ_ENDPOINT =
        0x1a44076050125825900e736c501f859c50fE728c;
    address private constant _RBH_LZ_ENDPOINT =
        0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;

    address public immutable factory;
    address public keeper;

    event AdapterSent(uint32 indexed eid, bytes32 guid);
    event KeeperSet(address indexed keeper);

    // ── Auth ─────────────────────────────────────────────────────────────────

    modifier onlyAuth() {
        if (msg.sender != owner() && msg.sender != keeper) revert OwnableUnauthorizedAccount(msg.sender);
        _;
    }

    // ── Constructor ───────────────────────────────────────────────────────────

    constructor(address factory_, address keeper_) OApp(
        _CANONICAL_LZ_ENDPOINT.code.length > 0
            ? _CANONICAL_LZ_ENDPOINT
            : _RBH_LZ_ENDPOINT,
        msg.sender
    ) Ownable(msg.sender) {
        require(factory_ != address(0), "Adapter: zero factory");
        require(keeper_  != address(0), "Adapter: zero keeper");
        factory = factory_;
        keeper  = keeper_;
    }

    // ── Admin (owner OR keeper) ───────────────────────────────────────────────

    function setKeeper(address keeper_) external onlyAuth {
        require(keeper_ != address(0), "Adapter: zero keeper");
        keeper = keeper_;
        emit KeeperSet(keeper_);
    }

    /// @notice Override OApp's onlyOwner setPeer to allow keeper after renounce.
    function setPeer(uint32 eid, bytes32 peer) public override onlyAuth {
        super.setPeer(eid, peer);
    }

    // ── Send ──────────────────────────────────────────────────────────────────

    /**
     * @notice Called by factory inside `launch()` to send two remote seed messages.
     */
    function sendBoth(
        uint32        eid1,
        bytes calldata msg1,
        uint32        eid2,
        bytes calldata msg2,
        bytes calldata opts,
        MessagingFee calldata fee1,
        MessagingFee calldata fee2,
        address       refundTo
    ) external payable {
        require(msg.sender == factory, "Adapter: only factory");
        MessagingReceipt memory r1 = _lzSend(
            eid1, msg1, opts, MessagingFee(fee1.nativeFee, 0), payable(refundTo)
        );
        MessagingReceipt memory r2 = _lzSend(
            eid2, msg2, opts, MessagingFee(fee2.nativeFee, 0), payable(refundTo)
        );
        emit AdapterSent(eid1, r1.guid);
        emit AdapterSent(eid2, r2.guid);
    }

    // ── Quote ─────────────────────────────────────────────────────────────────

    function quoteBoth(
        uint32        eid1,
        bytes calldata msg1,
        uint32        eid2,
        bytes calldata msg2,
        bytes calldata opts
    ) external view returns (MessagingFee memory f1, MessagingFee memory f2) {
        f1 = _quote(eid1, msg1, opts, false);
        f2 = _quote(eid2, msg2, opts, false);
    }

    // ── Receive ───────────────────────────────────────────────────────────────

    function _lzReceive(
        Origin calldata /* origin */,
        bytes32        /* guid */,
        bytes calldata  payload,
        address        /* executor */,
        bytes calldata /* extraData */
    ) internal override {
        IMultiPoolsFactory(factory).receiveRemote(payload);
    }
}
