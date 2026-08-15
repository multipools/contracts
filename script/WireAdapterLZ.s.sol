// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  WireAdapterLZ.s.sol
 * @notice Configure DVN + executor for MultiPoolsLZAdapter on the LZ endpoint.
 *
 * The adapter is an OApp that sends messages on behalf of the factory.
 * For `quoteLaunch` (and actual `launch`) to work, the LZ endpoint must
 * know which DVN(s) and executor to use for the adapter's routes.
 *
 * This script sets:
 *   - ULN config: 1 required DVN = MultiPoolsDVN (0x5C9e...0000), 1 confirmation
 *   - Executor config: LZ standard executor per chain, maxMessageSize=10000
 *
 * Must be run with DEPLOYER_PRIVATE_KEY_V21_PROXY (0xDd8F...3810),
 * which is the adapter owner AND the registered LZ endpoint delegate for
 * the adapter. The LZ endpoint allows msg.sender==delegate to call setConfig.
 *
 * Run on each chain:
 *   forge script script/WireAdapterLZ.s.sol:WireAdapterLZ \
 *     --rpc-url $ETH_RPC_URL  --private-key $DEPLOYER_PRIVATE_KEY_V21_PROXY --broadcast --chain 1
 *
 *   forge script script/WireAdapterLZ.s.sol:WireAdapterLZ \
 *     --rpc-url $BASE_RPC_URL --private-key $DEPLOYER_PRIVATE_KEY_V21_PROXY --broadcast --chain 8453
 *
 *   forge script script/WireAdapterLZ.s.sol:WireAdapterLZ \
 *     --rpc-url $RBH_RPC_URL  --private-key $DEPLOYER_PRIVATE_KEY_V21_PROXY --broadcast --chain 4663
 */

import {Script, console} from "forge-std/Script.sol";

// ── Minimal LZ endpoint interface ────────────────────────────────────────────

struct SetConfigParam {
    uint32 eid;
    uint32 configType;
    bytes  config;
}

interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function getSendLibrary(address sender, uint32 dstEid) external view returns (address lib);
}

interface IOApp {
    /// @dev Inherited from OAppCore — registers delegate so endpoint accepts
    ///      setConfig calls from that address on behalf of this OApp.
    function setDelegate(address delegate) external;
}

// ── Chain constants ───────────────────────────────────────────────────────────

// LZ endpoints
address constant LZ_EP_ETH  = 0x1a44076050125825900e736c501f859c50fE728c;
address constant LZ_EP_BASE = 0x1a44076050125825900e736c501f859c50fE728c;
address constant LZ_EP_RBH  = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;

// MultiPoolsExecutor — our custom executor on ALL chains (same address, CREATE from DEPLOYER_PRIVATE_KEY_EXEC at nonce 0)
// Using custom executor on all chains for consistent fast delivery (not relying on LZ Labs infra)
address constant MULTIPOOLS_EXECUTOR = 0x8673aFB1196d09F09957F25BFBC939152b4E0000;

// Our custom DVN (same address all chains — CREATE from same wallet at nonce 0)
address constant MULTIPOOLS_DVN   = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;

// Adapter (same address all chains — CREATE from same wallet at nonce 1)
address constant ADAPTER          = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;

// EIDs
uint32 constant ETH_EID  = 30101;
uint32 constant BASE_EID = 30184;
uint32 constant RBH_EID  = 30416;

// LZ config types
uint32 constant CONFIG_TYPE_EXECUTOR = 1;
uint32 constant CONFIG_TYPE_ULN      = 2;

// ── ULN config struct (mirrors UlnBase.UlnConfig) ────────────────────────────
// IMPORTANT: must use abi.encode(UlnConfig({...})) — NOT abi.encode(field1, field2, ...)
// Because UlnConfig is a dynamic struct, abi.decode on the receiving end expects
// a leading 0x20 offset pointer, which only abi.encode(struct) generates.
struct UlnConfig {
    uint64    confirmations;
    uint8     requiredDVNCount;
    uint8     optionalDVNCount;
    uint8     optionalDVNThreshold;
    address[] requiredDVNs;
    address[] optionalDVNs;
}

// ── Executor config struct ────────────────────────────────────────────────────
struct ExecutorConfig {
    uint32  maxMessageSize;
    address executor;
}

// ─────────────────────────────────────────────────────────────────────────────

contract WireAdapterLZ is Script {

    function run() external {
        uint256 cid = block.chainid;

        (address lzEp, address executor, uint32 eid1, uint32 eid2) = _chainParams(cid);
        address sendLib = ILZEndpoint(lzEp).getSendLibrary(ADAPTER, eid1);
        console.log("chain", cid, "sendLib", sendLib);

        // Build configs for eid1 and eid2
        SetConfigParam[] memory params = new SetConfigParam[](4);

        params[0] = SetConfigParam({
            eid:        eid1,
            configType: CONFIG_TYPE_ULN,
            config:     _encodeUlnConfig(1)
        });
        params[1] = SetConfigParam({
            eid:        eid1,
            configType: CONFIG_TYPE_EXECUTOR,
            config:     _encodeExecutorConfig(executor)
        });
        params[2] = SetConfigParam({
            eid:        eid2,
            configType: CONFIG_TYPE_ULN,
            config:     _encodeUlnConfig(1)
        });
        params[3] = SetConfigParam({
            eid:        eid2,
            configType: CONFIG_TYPE_EXECUTOR,
            config:     _encodeExecutorConfig(executor)
        });

        vm.startBroadcast();
        // Register broadcaster as delegate so endpoint accepts setConfig from this EOA
        IOApp(ADAPTER).setDelegate(msg.sender);
        ILZEndpoint(lzEp).setConfig(ADAPTER, sendLib, params);
        vm.stopBroadcast();

        console.log("WireAdapterLZ: done on chain", cid);
        console.log("  eid1=", eid1, "eid2=", eid2);
        console.log("  DVN=", MULTIPOOLS_DVN);
        console.log("  executor=", executor);
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _chainParams(uint256 cid)
        internal
        pure
        returns (address ep, address executor, uint32 eid1, uint32 eid2)
    {
        executor = MULTIPOOLS_EXECUTOR; // same address all chains
        if (cid == 1)    return (LZ_EP_ETH,  executor, BASE_EID, RBH_EID);
        if (cid == 8453) return (LZ_EP_BASE, executor, ETH_EID,  RBH_EID);
        if (cid == 4663) return (LZ_EP_RBH,  executor, ETH_EID,  BASE_EID);
        revert("WireAdapterLZ: unknown chain");
    }

    /// @dev Encode UlnConfig with 1 required DVN (our MultiPoolsDVN).
    /// MUST use abi.encode(UlnConfig struct) — NOT individual fields — so the
    /// ABI encoder emits the 0x20 leading offset pointer that abi.decode expects
    /// for a dynamic struct. Using individual fields produces 384 bytes without
    /// the offset; using the struct produces 416 bytes with it. setConfig reverts
    /// (silently, ~4500 gas) when the offset is missing.
    function _encodeUlnConfig(uint64 confirmations) internal pure returns (bytes memory) {
        address[] memory requiredDVNs = new address[](1);
        requiredDVNs[0] = MULTIPOOLS_DVN;
        address[] memory optionalDVNs = new address[](0);

        return abi.encode(UlnConfig({
            confirmations:      confirmations,
            requiredDVNCount:   1,
            optionalDVNCount:   0,
            optionalDVNThreshold: 0,
            requiredDVNs:       requiredDVNs,
            optionalDVNs:       optionalDVNs
        }));
    }

    /// @dev Encode ExecutorConfig. Static struct — abi.encode(struct) vs
    /// abi.encode(fields) produces identical output, no issue here.
    function _encodeExecutorConfig(address executor) internal pure returns (bytes memory) {
        return abi.encode(ExecutorConfig({
            maxMessageSize: 10_000,
            executor:       executor
        }));
    }
}
