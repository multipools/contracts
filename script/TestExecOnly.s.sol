// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function getSendLibrary(address sender, uint32 dstEid) external view returns (address lib);
}

contract TestExecOnly is Script {
    address constant ADAPTER  = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP    = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant OUR_EXEC = 0x8673aFB1196d09F09957F25BFBC939152b4E0000;

    function run() external {
        address lib184 = ILZEndpoint(LZ_EP).getSendLibrary(ADAPTER, 30184);
        address lib416 = ILZEndpoint(LZ_EP).getSendLibrary(ADAPTER, 30416);
        console.log("lib for Base (30184):", lib184);
        console.log("lib for RBH  (30416):", lib416);

        bytes memory execCfg = abi.encode(uint32(10000), OUR_EXEC);

        // Set executor for EID 30184 (Base) via its send lib
        SetConfigParam[] memory p1 = new SetConfigParam[](1);
        p1[0] = SetConfigParam({eid: 30184, configType: 1, config: execCfg});

        // Set executor for EID 30416 (RBH) via its send lib
        SetConfigParam[] memory p2 = new SetConfigParam[](1);
        p2[0] = SetConfigParam({eid: 30416, configType: 1, config: execCfg});

        vm.startBroadcast();
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, lib184, p1) {
            console.log("exec Base (30184): SUCCESS");
        } catch { console.log("exec Base (30184): REVERT"); }

        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, lib416, p2) {
            console.log("exec RBH (30416): SUCCESS");
        } catch { console.log("exec RBH (30416): REVERT"); }
        vm.stopBroadcast();
    }
}
