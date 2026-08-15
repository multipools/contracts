// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function getSendLibrary(address sender, uint32 dstEid) external view returns (address lib);
}

contract TestWireDefault is Script {
    address constant ADAPTER = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP   = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant OUR_DVN = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;
    address constant OUR_EXEC= 0x8673aFB1196d09F09957F25BFBC939152b4E0000;

    function run() external {
        address lib = ILZEndpoint(LZ_EP).getSendLibrary(ADAPTER, 30184);

        // Test A: ULN with requiredDVNCount=0 (DEFAULT — use chain default DVN)
        address[] memory empty = new address[](0);
        bytes memory ulnDefault = abi.encode(uint64(1), uint8(0), uint8(0), uint8(0), empty, empty);
        SetConfigParam[] memory pA = new SetConfigParam[](1);
        pA[0] = SetConfigParam({eid: 30184, configType: 2, config: ulnDefault});

        // Test B: ULN with our DVN (requiredDVNCount=1)
        address[] memory dvns = new address[](1); dvns[0] = OUR_DVN;
        bytes memory ulnOurs = abi.encode(uint64(1), uint8(1), uint8(0), uint8(0), dvns, empty);
        SetConfigParam[] memory pB = new SetConfigParam[](1);
        pB[0] = SetConfigParam({eid: 30184, configType: 2, config: ulnOurs});

        // Test C: executor only (our exec)
        bytes memory execCfg = abi.encode(uint32(10000), OUR_EXEC);
        SetConfigParam[] memory pC = new SetConfigParam[](1);
        pC[0] = SetConfigParam({eid: 30184, configType: 1, config: execCfg});

        vm.startBroadcast();
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, lib, pA) {
            console.log("A: ULN default (requiredDVNCount=0): SUCCESS");
        } catch { console.log("A: ULN default (requiredDVNCount=0): REVERT"); }

        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, lib, pB) {
            console.log("B: ULN our DVN (requiredDVNCount=1): SUCCESS");
        } catch { console.log("B: ULN our DVN (requiredDVNCount=1): REVERT"); }

        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, lib, pC) {
            console.log("C: executor our custom: SUCCESS");
        } catch { console.log("C: executor our custom: REVERT"); }
        vm.stopBroadcast();
    }
}
