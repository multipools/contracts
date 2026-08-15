// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {DvnConfigLib} from "./DvnConfigLib.sol";

/**
 * @title  DvnConfigurator
 * @notice Standalone contract that configures LZ DVN routes for a token.
 *
 * Flow:
 *   1. Factory.configureTokenDvn(token) — factory calls token.setDelegate(dvnConfigurator)
 *   2. Keeper calls dvnConfigurator.configure(token) — this contract (now the token's LZ delegate)
 *      calls ep.setConfig(token, lib, params) for all 6 routes.
 *
 * @custom:url https://multipools.trade
 */
contract DvnConfigurator {
    // Chain-specific LZ endpoint
    address public immutable lzEndpoint;

    constructor(address lzEndpoint_) {
        require(lzEndpoint_ != address(0), "DvnConfigurator: zero endpoint");
        lzEndpoint = lzEndpoint_;
    }

    /// @notice Configure DVN routes for a token.
    ///         Callable by anyone — authorization is enforced by the LZ endpoint
    ///         (requires this contract to be the token's LZ delegate).
    function configure(address token) external {
        DvnConfigLib.configure(token, lzEndpoint);
    }
}
