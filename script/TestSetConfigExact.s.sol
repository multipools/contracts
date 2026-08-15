// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
}
interface ISendUln {
    function getConfig(uint32 _eid, address _oapp, uint32 _configType) external view returns (bytes memory);
}

contract TestSetConfigExact is Script {
    address constant ADAPTER  = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP    = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant SEND_LIB = 0xbB2Ea70C9E858123480642Cf96acbcCE1372dCe1;

    function run() external {
        // Get the EXACT ULN config bytes currently set
        bytes memory currentUlnBytes = ISendUln(SEND_LIB).getConfig(30184, ADAPTER, 2);
        bytes memory currentExecBytes = ISendUln(SEND_LIB).getConfig(30184, ADAPTER, 1);
        
        console.log("ULN config bytes length:", currentUlnBytes.length);
        console.log("Exec config bytes length:", currentExecBytes.length);
        console.logBytes(currentUlnBytes);

        // Try setting ULN config back to EXACT SAME bytes (should succeed if no block)
        SetConfigParam[] memory params = new SetConfigParam[](1);
        params[0] = SetConfigParam({ eid: 30184, configType: 2, config: currentUlnBytes });

        vm.startBroadcast();
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, params) {
            console.log("Set same ULN config: SUCCESS");
        } catch (bytes memory reason) {
            console.log("Set same ULN config: REVERT, reason len:", reason.length);
            if (reason.length >= 4) {
                bytes4 sel;
                assembly { sel := mload(add(reason, 32)) }
                console.logBytes4(sel);
            }
        }
        vm.stopBroadcast();
    }
}
