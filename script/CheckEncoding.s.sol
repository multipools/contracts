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

contract CheckEncoding is Script {
    address constant DVN = 0x5C9e2fBE672D29562A955B7B7cb11c804f460000;

    function run() external view {
        address[] memory dvns = new address[](1);
        dvns[0] = DVN;
        address[] memory empty = new address[](0);

        // OLD: individual fields → 384 bytes (broken)
        bytes memory old_ = abi.encode(uint64(1), uint8(1), uint8(0), uint8(0), dvns, empty);
        // NEW: struct → 416 bytes (correct)
        bytes memory new_ = abi.encode(UlnConfig({
            confirmations: 1, requiredDVNCount: 1, optionalDVNCount: 0,
            optionalDVNThreshold: 0, requiredDVNs: dvns, optionalDVNs: empty
        }));

        console.log("OLD encoding length:", old_.length, "(expect 384, broken)");
        console.log("NEW encoding length:", new_.length, "(expect 416, correct)");
        // First 32 bytes of new should be 0x20
        bytes32 first; assembly { first := mload(add(new_, 32)) }
        console.log("NEW first slot (expect 32):", uint256(first));
    }
}
