// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title ITokenReceiver
/// @notice Interface for contracts that want to be notified when cross-chain tokens arrive.
///         MultiPoolsToken.crosschainMint calls this on the recipient contract (if any)
///         after minting, enabling the receiver to automatically seed liquidity.
interface ITokenReceiver {
    /// @notice Called by MultiPoolsToken after crosschainMint completes.
    /// @param token  The token that was minted.
    /// @param amount The amount minted.
    function onTokensReceived(address token, uint256 amount) external;
}
