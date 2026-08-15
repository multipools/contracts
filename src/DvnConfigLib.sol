// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IEpSetCfgLib {
    struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external;
}

/**
 * @title  DvnConfigLib
 * @notice Configures LZ ULN DVN and executor pathways for a newly-deployed OFT token.
 * @custom:url https://multipools.trade
 */
library DvnConfigLib {
    uint32 constant ETH_EID  = 30101;
    uint32 constant BASE_EID = 30184;
    uint32 constant RBH_EID  = 30416;

    uint256 constant ETH_CHAIN_ID  = 1;
    uint256 constant BASE_CHAIN_ID = 8453;
    uint256 constant RBH_CHAIN_ID  = 4663;

    address constant ETH_SEND_ULN  = 0xbB2Ea70C9E858123480642Cf96acbcCE1372dCe1;
    address constant ETH_RECV_ULN  = 0xc02Ab410f0734EFa3F14628780e6e695156024C2;
    address constant BASE_SEND_ULN = 0xB5320B0B3a13cC860893E2Bd79FCd7e13484Dda2;
    address constant BASE_RECV_ULN = 0xc70AB6f32772f59fBfc23889Caf4Ba3376C84bAf;
    address constant RBH_SEND_ULN  = 0xC39161c743D0307EB9BCc9FEF03eeb9Dc4802de7;
    address constant RBH_RECV_ULN  = 0xe1844c5D63a9543023008D332Bd3d2e6f1FE1043;

    /// @dev MultiPoolsDVN V2 — self-hosted, same address on all chains.
    address constant MULTIPOOLS_DVN      = 0x829310352947Cc868c910DD133038Bd837EF0000;

    /// @dev MultiPoolsExecutor — self-hosted, same address on all chains (nonce 0, DEPLOYER_PRIVATE_KEY_EXEC).
    address constant MULTIPOOLS_EXECUTOR = 0x8673aFB1196d09F09957F25BFBC939152b4E0000;

    uint8  constant CONFIG_TYPE_EXECUTOR = 1;
    uint8  constant CONFIG_TYPE_ULN      = 2;

    uint32 constant MAX_MESSAGE_SIZE     = 10_000; // bytes, executor config

    struct UlnConfig {
        uint64    confirmations;
        uint8     requiredDVNCount;
        uint8     optionalDVNCount;
        uint8     optionalDVNThreshold;
        address[] requiredDVNs;
        address[] optionalDVNs;
    }

    struct ExecutorConfig {
        uint32  maxMessageSize;
        address executor;
    }

    function configure(address token, address ep) internal {
        if (block.chainid == ETH_CHAIN_ID)  { _configureEth(token, ep);  return; }
        if (block.chainid == BASE_CHAIN_ID) { _configureBase(token, ep); return; }
        if (block.chainid == RBH_CHAIN_ID)  { _configureRbh(token, ep);  return; }
    }

    // ── ETH ──────────────────────────────────────────────────────────────────

    function _configureEth(address token, address ep) private {
        IEpSetCfgLib iep = IEpSetCfgLib(ep);
        address[] memory dvn = _dvn1();

        // ETH → Base (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendBase = new IEpSetCfgLib.SetConfigParam[](2);
        sendBase[0] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendBase[1] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, ETH_SEND_ULN, sendBase);

        IEpSetCfgLib.SetConfigParam[] memory recvBase = new IEpSetCfgLib.SetConfigParam[](1);
        recvBase[0] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, ETH_RECV_ULN, recvBase);

        // ETH → RBH (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendRbh = new IEpSetCfgLib.SetConfigParam[](2);
        sendRbh[0] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendRbh[1] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, ETH_SEND_ULN, sendRbh);

        IEpSetCfgLib.SetConfigParam[] memory recvRbh = new IEpSetCfgLib.SetConfigParam[](1);
        recvRbh[0] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, ETH_RECV_ULN, recvRbh);
    }

    // ── Base ─────────────────────────────────────────────────────────────────

    function _configureBase(address token, address ep) private {
        IEpSetCfgLib iep = IEpSetCfgLib(ep);
        address[] memory dvn = _dvn1();

        // Base → ETH (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendEth = new IEpSetCfgLib.SetConfigParam[](2);
        sendEth[0] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendEth[1] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, BASE_SEND_ULN, sendEth);

        IEpSetCfgLib.SetConfigParam[] memory recvEth = new IEpSetCfgLib.SetConfigParam[](1);
        recvEth[0] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, BASE_RECV_ULN, recvEth);

        // Base → RBH (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendRbh = new IEpSetCfgLib.SetConfigParam[](2);
        sendRbh[0] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendRbh[1] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, BASE_SEND_ULN, sendRbh);

        IEpSetCfgLib.SetConfigParam[] memory recvRbh = new IEpSetCfgLib.SetConfigParam[](1);
        recvRbh[0] = IEpSetCfgLib.SetConfigParam(RBH_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, BASE_RECV_ULN, recvRbh);
    }

    // ── RBH ──────────────────────────────────────────────────────────────────

    function _configureRbh(address token, address ep) private {
        IEpSetCfgLib iep = IEpSetCfgLib(ep);
        address[] memory dvn = _dvn1();

        // RBH → ETH (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendEth = new IEpSetCfgLib.SetConfigParam[](2);
        sendEth[0] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendEth[1] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, RBH_SEND_ULN, sendEth);

        IEpSetCfgLib.SetConfigParam[] memory recvEth = new IEpSetCfgLib.SetConfigParam[](1);
        recvEth[0] = IEpSetCfgLib.SetConfigParam(ETH_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, RBH_RECV_ULN, recvEth);

        // RBH → Base (send: DVN + executor; recv: DVN)
        IEpSetCfgLib.SetConfigParam[] memory sendBase = new IEpSetCfgLib.SetConfigParam[](2);
        sendBase[0] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_ULN,      _encodeUln(dvn));
        sendBase[1] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_EXECUTOR, _encodeExec());
        iep.setConfig(token, RBH_SEND_ULN, sendBase);

        IEpSetCfgLib.SetConfigParam[] memory recvBase = new IEpSetCfgLib.SetConfigParam[](1);
        recvBase[0] = IEpSetCfgLib.SetConfigParam(BASE_EID, CONFIG_TYPE_ULN, _encodeUln(dvn));
        iep.setConfig(token, RBH_RECV_ULN, recvBase);
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    function _dvn1() private pure returns (address[] memory dvns) {
        dvns = new address[](1);
        dvns[0] = MULTIPOOLS_DVN;
    }

    function _encodeUln(address[] memory dvns) private pure returns (bytes memory) {
        // Must encode as a struct, not flat fields.
        // LZ endpoint decodes via abi.decode(config, (UlnConfig)) which expects
        // a leading 0x20 struct-pointer offset — flat field encoding silently reverts.
        return abi.encode(UlnConfig({
            confirmations:        1,
            requiredDVNCount:     uint8(dvns.length),
            optionalDVNCount:     0,
            optionalDVNThreshold: 0,
            requiredDVNs:         dvns,
            optionalDVNs:         new address[](0)
        }));
    }

    function _encodeExec() private pure returns (bytes memory) {
        return abi.encode(
            uint32(MAX_MESSAGE_SIZE),
            address(MULTIPOOLS_EXECUTOR)
        );
    }
}
