// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
    function isSupportedEid(uint32 eid) external view returns (bool);
}
interface ISendUln {
    function getConfig(uint32 _eid, address _oapp, uint32 _configType) external view returns (bytes memory);
    function isSupportedEid(uint32 eid) external view returns (bool);
    function setConfig(address _oapp, SetConfigParam[] calldata params) external;
}

contract TestPrankAdapter is Script {
    address constant ADAPTER  = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP    = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant SEND_LIB = 0xbB2Ea70C9E858123480642Cf96acbcCE1372dCe1;

    address[] dvns;

    function run() external {
        dvns.push(0x380275805876Ff19055EA900CDb2B46a94ecF20D);
        dvns.push(0x589dEDbD617e0CBcB916A9223F4d1300c294236b);
        dvns.push(0xa4fE5A5B9A846458a70Cd0748228aED3bF65c2cd);
        dvns.push(0xa59BA433ac34D2927232918Ef5B2eaAfcF130BA5);
        address[] memory empty;

        // Get the exact bytes getConfig returns
        bytes memory currentBytes = ISendUln(SEND_LIB).getConfig(30184, ADAPTER, 2);
        console.log("getConfig bytes length:", currentBytes.length);
        console.logBytes(currentBytes);

        bytes memory cfg15 = abi.encode(uint64(15), uint8(4), uint8(0), uint8(0), dvns, empty);
        console.log("our abi.encode length:", cfg15.length);
        console.logBytes(cfg15);

        SetConfigParam[] memory p = new SetConfigParam[](1);
        p[0] = SetConfigParam({ eid: 30184, configType: 2, config: cfg15 });

        // Test 1: call via endpoint from ADAPTER itself (vm.prank)
        vm.prank(ADAPTER);
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, p) {
            console.log("prank(adapter) via endpoint: SUCCESS");
        } catch { console.log("prank(adapter) via endpoint: REVERT"); }

        // Test 2: call directly on SEND_LIB from ADAPTER
        // (should revert onlyEndpoint, but confirms encoding)
        vm.prank(LZ_EP); // prank as endpoint
        try ISendUln(SEND_LIB).setConfig(ADAPTER, p) {
            console.log("prank(endpoint) setConfig direct: SUCCESS");
        } catch (bytes memory reason) {
            console.log("prank(endpoint) setConfig direct: REVERT, bytes:", reason.length);
            if (reason.length >= 4) {
                bytes4 sel; assembly { sel := mload(add(reason, 32)) }
                console.logBytes4(sel);
            }
        }

        // Test 3: use getConfig bytes directly
        p[0] = SetConfigParam({ eid: 30184, configType: 2, config: currentBytes });
        vm.prank(LZ_EP);
        try ISendUln(SEND_LIB).setConfig(ADAPTER, p) {
            console.log("prank(endpoint) with getConfig bytes: SUCCESS");
        } catch (bytes memory reason) {
            console.log("prank(endpoint) with getConfig bytes: REVERT");
            if (reason.length >= 4) {
                bytes4 sel; assembly { sel := mload(add(reason, 32)) }
                console.logBytes4(sel);
            }
        }
    }
}
