// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct UlnConfig {
    uint64    confirmations;
    uint8     requiredDVNCount;
    uint8     optionalDVNCount;
    uint8     optionalDVNThreshold;
    address[] requiredDVNs;
    address[] optionalDVNs;
}
struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function getSendLibrary(address sender, uint32 dstEid) external view returns (address lib);
}

contract VerifyFix is Script {
    address constant ADAPTER    = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP      = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant MULTIPOOLS_DVN = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;
    address constant MULTIPOOLS_EXEC = 0x8673aFB1196d09F09957F25BFBC939152b4E0000;

    function run() external {
        address sendLib = ILZEndpoint(LZ_EP).getSendLibrary(ADAPTER, 30184);

        address[] memory dvns = new address[](1);
        dvns[0] = MULTIPOOLS_DVN;
        address[] memory empty = new address[](0);

        bytes memory ulnCfg = abi.encode(UlnConfig({
            confirmations: 1,
            requiredDVNCount: 1,
            optionalDVNCount: 0,
            optionalDVNThreshold: 0,
            requiredDVNs: dvns,
            optionalDVNs: empty
        }));
        bytes memory execCfg = abi.encode(uint32(10000), MULTIPOOLS_EXEC);

        console.log("ULN config bytes length (expect 416):", ulnCfg.length);
        console.log("Exec config bytes length (expect 64):", execCfg.length);

        SetConfigParam[] memory params = new SetConfigParam[](4);
        params[0] = SetConfigParam({eid: 30184, configType: 2, config: ulnCfg});
        params[1] = SetConfigParam({eid: 30184, configType: 1, config: execCfg});
        params[2] = SetConfigParam({eid: 30416, configType: 2, config: ulnCfg});
        params[3] = SetConfigParam({eid: 30416, configType: 1, config: execCfg});

        vm.startBroadcast();
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, sendLib, params) {
            console.log("ALL 4 configs set: SUCCESS");
        } catch (bytes memory reason) {
            console.log("REVERT, reason len:", reason.length);
            if (reason.length >= 4) {
                bytes4 sel; assembly { sel := mload(add(reason, 32)) }
                console.logBytes4(sel);
            }
        }
        vm.stopBroadcast();
    }
}
