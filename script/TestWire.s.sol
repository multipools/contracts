// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function getSendLibrary(address sender, uint32 dstEid) external view returns (address lib);
}

contract TestWire is Script {
    address constant ADAPTER    = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP_ETH  = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant LZ_EXEC_ETH = 0x173272739Bd7Aa6e4e214714048a9fE699453059; // LZ standard
    address constant MULTIPOOLS_EXEC = 0x8673aFB1196d09F09957F25BFBC939152b4E0000; // ours
    address constant DVN        = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;

    function run() external {
        address lib = ILZEndpoint(LZ_EP_ETH).getSendLibrary(ADAPTER, 30184);
        console.log("sendLib", lib);

        // Test A: ONLY ULN config (no executor) — check if DVN encoding is ok
        address[] memory dvns = new address[](1); dvns[0] = DVN;
        address[] memory empty = new address[](0);
        bytes memory ulnCfg = abi.encode(uint64(1), uint8(1), uint8(0), uint8(0), dvns, empty);
        SetConfigParam[] memory p1 = new SetConfigParam[](1);
        p1[0] = SetConfigParam({eid: 30184, configType: 2, config: ulnCfg});

        // Test B: ONLY executor config with LZ standard exec
        bytes memory execLZ = abi.encode(uint32(10000), LZ_EXEC_ETH);
        SetConfigParam[] memory p2 = new SetConfigParam[](1);
        p2[0] = SetConfigParam({eid: 30184, configType: 1, config: execLZ});

        // Test C: ONLY executor config with our custom exec
        bytes memory execCustom = abi.encode(uint32(10000), MULTIPOOLS_EXEC);
        SetConfigParam[] memory p3 = new SetConfigParam[](1);
        p3[0] = SetConfigParam({eid: 30184, configType: 1, config: execCustom});

        vm.startBroadcast();
        // Try ULN only
        try ILZEndpoint(LZ_EP_ETH).setConfig(ADAPTER, lib, p1) {
            console.log("ULN config: SUCCESS");
        } catch { console.log("ULN config: REVERT"); }
        // Try LZ standard executor
        try ILZEndpoint(LZ_EP_ETH).setConfig(ADAPTER, lib, p2) {
            console.log("LZ standard executor: SUCCESS");
        } catch { console.log("LZ standard executor: REVERT"); }
        // Try our custom executor
        try ILZEndpoint(LZ_EP_ETH).setConfig(ADAPTER, lib, p3) {
            console.log("Custom executor: SUCCESS");
        } catch { console.log("Custom executor: REVERT"); }
        vm.stopBroadcast();
    }
}
