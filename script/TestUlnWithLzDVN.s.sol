// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;
import {Script, console} from "forge-std/Script.sol";

struct SetConfigParam { uint32 eid; uint32 configType; bytes config; }
interface ILZEndpoint {
    function setConfig(address oapp, address lib, SetConfigParam[] calldata params) external payable;
}

contract TestUlnWithLzDVN is Script {
    address constant ADAPTER  = 0x0fc53A7E94d0d92df70462c91819e808f127FD01;
    address constant LZ_EP    = 0x1a44076050125825900e736c501f859c50fE728c;
    address constant SEND_LIB = 0xbB2Ea70C9E858123480642Cf96acbcCE1372dCe1;

    // 4 LZ standard DVNs (sorted ascending)
    address constant DVN1 = 0x380275805876Ff19055EA900CDb2B46a94ecF20D;
    address constant DVN2 = 0x589dEDbD617e0CBcB916A9223F4d1300c294236b;
    address constant DVN3 = 0xa4fE5A5B9A846458a70Cd0748228aED3bF65c2cd;
    address constant DVN4 = 0xa59BA433ac34D2927232918Ef5B2eaAfcF130BA5;
    
    address constant OUR_DVN = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;

    function run() external {
        address[] memory dvns = new address[](4);
        dvns[0] = DVN1; dvns[1] = DVN2; dvns[2] = DVN3; dvns[3] = DVN4;
        
        address[] memory empty = new address[](0);
        address[] memory ourDvn = new address[](1);
        ourDvn[0] = OUR_DVN;

        // Test A: 4 LZ standard DVNs + confirmations=1
        bytes memory cfgA = abi.encode(uint64(1), uint8(4), uint8(0), uint8(0), dvns, empty);
        // Test B: 4 LZ standard DVNs + confirmations=15 (same as default, explicit)
        bytes memory cfgB = abi.encode(uint64(15), uint8(4), uint8(0), uint8(0), dvns, empty);
        // Test C: 1 optional DVN (our DVN as optional, threshold=0)
        bytes memory cfgC = abi.encode(uint64(1), uint8(4), uint8(1), uint8(0), dvns, ourDvn);
        // Test D: our DVN only, 1 conf
        bytes memory cfgD = abi.encode(uint64(1), uint8(1), uint8(0), uint8(0), ourDvn, empty);

        SetConfigParam[] memory p = new SetConfigParam[](1);

        vm.startBroadcast();
        // Test A
        p[0] = SetConfigParam({eid: 30184, configType: 2, config: cfgA});
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, p) {
            console.log("A: 4 LZ DVNs + conf=1: SUCCESS");
        } catch { console.log("A: 4 LZ DVNs + conf=1: REVERT"); }

        // Test B
        p[0] = SetConfigParam({eid: 30184, configType: 2, config: cfgB});
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, p) {
            console.log("B: 4 LZ DVNs + conf=15: SUCCESS");
        } catch { console.log("B: 4 LZ DVNs + conf=15: REVERT"); }

        // Test C
        p[0] = SetConfigParam({eid: 30184, configType: 2, config: cfgC});
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, p) {
            console.log("C: 4 LZ DVNs + our DVN optional: SUCCESS");
        } catch { console.log("C: 4 LZ DVNs + our DVN optional: REVERT"); }

        // Test D
        p[0] = SetConfigParam({eid: 30184, configType: 2, config: cfgD});
        try ILZEndpoint(LZ_EP).setConfig(ADAPTER, SEND_LIB, p) {
            console.log("D: only our DVN: SUCCESS");
        } catch { console.log("D: only our DVN: REVERT"); }
        vm.stopBroadcast();
    }
}
