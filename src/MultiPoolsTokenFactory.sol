// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MultiPoolsToken} from "./MultiPoolsToken.sol";

/**
 * @title  MultiPoolsTokenFactory
 * @notice CREATE2 deployer for MultiPoolsToken — guarantees identical token addresses on ETH, Base, and RBH.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsTokenFactory {

    event TokenCreated(
        address indexed token,
        string  name,
        string  symbol,
        address indexed creator,
        bytes32 salt
    );

    function createToken(
        string  calldata name_,
        string  calldata symbol_,
        string  calldata graffiti_,
        address          creator_,
        address          delegate_,
        bytes32          salt
    ) external returns (address token) {
        token = address(
            new MultiPoolsToken{salt: salt}(
                name_, symbol_, graffiti_, creator_, delegate_
            )
        );
        emit TokenCreated(token, name_, symbol_, creator_, salt);
    }

    function computeAddress(
        string  calldata name_,
        string  calldata symbol_,
        string  calldata graffiti_,
        address          creator_,
        address          delegate_,
        bytes32          salt
    ) external view returns (address) {
        bytes32 initCodeHash = keccak256(abi.encodePacked(
            type(MultiPoolsToken).creationCode,
            abi.encode(name_, symbol_, graffiti_, creator_, delegate_)
        ));
        return address(uint160(uint256(keccak256(
            abi.encodePacked(bytes1(0xff), address(this), salt, initCodeHash)
        ))));
    }
}
