// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "@openzeppelin/contracts/access/Ownable.sol";

// ── ILayerZeroExecutor interface ──────────────────────────────────────────────
//
// Every LZ Executor must implement these two functions.
// assignJob() is called by SendUln302 on the SOURCE chain when a packet is sent.
// getFee()    is called by OApp to quote the executor fee before sending.
//
// Both are registered in the LZ config via setConfig() → enforcedOptions.
// Once registered, LZ sends all jobs to us instead of the LZ Labs executor.

interface ILayerZeroExecutor {
    struct ExecutionState {
        uint8 notExecutable; // 0
        uint8 verifying;     // 1
        uint8 executable;    // 2
        uint8 executed;      // 3
    }

    function assignJob(
        uint32         _dstEid,
        address        _sender,
        uint256        _calldataSize,
        bytes calldata _options
    ) external payable returns (uint256 price);

    function getFee(
        uint32         _dstEid,
        address        _sender,
        uint256        _calldataSize,
        bytes calldata _options
    ) external view returns (uint256 price);
}

/**
 * @title  MultiPoolsExecutor
 * @notice Self-hosted LayerZero executor for MultiPools token launches.
 *
 *  Role in the delivery pipeline:
 *
 *    SOURCE CHAIN
 *    ────────────
 *    1. LZ SendUln302 calls MultiPoolsExecutor.assignJob() → emits JobAssigned
 *    2. Fee = 0: executor is fully subsidised by the keeper wallet
 *
 *    KEEPER (off-chain, selfExecutor.ts)
 *    ─────────────────────────────────────
 *    3. selfExecutor.ts watches JobAssigned (or PacketSent) on source chain
 *    4. dvnWorker.ts calls verify() + commitVerification() on dest chain
 *    5. selfExecutor.ts polls inboundPayloadHash() until non-NIL
 *    6. selfExecutor.ts calls EndpointV2.lzReceive() → delivery complete
 *
 *  By registering this contract as the executor in factory enforcedOptions,
 *  LZ Labs' executor never receives the job — we control the full pipeline
 *  and deliver within ~60 seconds instead of 2-5 minutes.
 *
 *  Fee model: always 0.  MultiPools subsidises all cross-chain launch costs.
 *  If third-party OFT tokens somehow route through us, assignJob still returns 0
 *  (not our problem — we just ignore non-MultiPools jobs silently).
 *
 * @custom:url https://multipools.trade
 */
contract MultiPoolsExecutor is ILayerZeroExecutor, Ownable {

    // ── Events ────────────────────────────────────────────────────────────────

    /**
     * @notice Emitted by assignJob() on the source chain.
     *         selfExecutor.ts can optionally listen to this for faster detection
     *         (vs PacketSent which comes from the send library, not this contract).
     */
    event JobAssigned(
        uint32  indexed dstEid,
        address indexed sender,
        uint256         calldataSize
    );

    // ── Constructor ───────────────────────────────────────────────────────────

    constructor() Ownable(msg.sender) {}

    // ── ILayerZeroExecutor — source-chain side ────────────────────────────────

    /**
     * @notice Called by LZ SendUln302 on the source chain when a packet is sent.
     *         Emits JobAssigned so our off-chain bot knows to watch for this packet.
     * @return price Always 0 — MultiPools subsidises executor gas costs.
     */
    function assignJob(
        uint32         _dstEid,
        address        _sender,
        uint256        _calldataSize,
        bytes calldata /*_options*/
    ) external payable override returns (uint256 price) {
        emit JobAssigned(_dstEid, _sender, _calldataSize);
        return 0;
    }

    /**
     * @notice Fee quote called by OApp before sending.
     * @return price Always 0.
     */
    function getFee(
        uint32         /*_dstEid*/,
        address        /*_sender*/,
        uint256        /*_calldataSize*/,
        bytes calldata /*_options*/
    ) external pure override returns (uint256 price) {
        return 0;
    }

    // ── Admin ─────────────────────────────────────────────────────────────────

    /**
     * @notice Withdraw any ETH accidentally sent to this contract.
     *         assignJob() is payable because the interface requires it,
     *         but we never charge a fee — ETH should never accumulate here.
     */
    function withdraw() external onlyOwner {
        uint256 bal = address(this).balance;
        require(bal > 0, "Executor: nothing to withdraw");
        (bool ok,) = owner().call{value: bal}("");
        require(ok, "Executor: transfer failed");
    }

    receive() external payable {}
}
