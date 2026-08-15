// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title MockChainlinkFeed
/// @notice Returns a configurable ETH/USD price for testing.
///         Price is in 8-decimal format (e.g. 300000000000 = $3,000.00).
///         updatedAt defaults to block.timestamp so it's never stale.
///         Call setUpdatedAt() to simulate stale data.
contract MockChainlinkFeed {
    int256  public price;
    uint8   public constant decimals = 8;
    string  public constant description = "ETH / USD";
    uint256 public constant version = 4;

    /// @dev 0 = use block.timestamp (default, always fresh)
    uint256 private _updatedAt;

    constructor(int256 price_) {
        price = price_;
    }

    function setPrice(int256 price_) external {
        price = price_;
    }

    /// @dev Set an explicit updatedAt timestamp to simulate stale feeds.
    ///      Pass 0 to go back to always-fresh mode.
    function setUpdatedAt(uint256 updatedAt_) external {
        _updatedAt = updatedAt_;
    }

    function latestRoundData()
        external
        view
        returns (
            uint80  roundId,
            int256  answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80  answeredInRound
        )
    {
        updatedAt = _updatedAt == 0 ? block.timestamp : _updatedAt;
        return (1, price, block.timestamp, updatedAt, 1);
    }
}
