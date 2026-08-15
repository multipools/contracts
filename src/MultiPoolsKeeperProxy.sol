// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  MultiPoolsKeeperProxy
 * @notice Keeper relay for the MultiPools pre-seed launch architecture.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsKeeperProxy {

    address public immutable owner;
    address public           submitter;

    event SubmitterSet(address indexed submitter);

    modifier onlyOwner()     { require(msg.sender == owner,     "KP: not owner");     _; }
    modifier onlySubmitter() { require(msg.sender == submitter, "KP: not submitter"); _; }

    constructor(address submitter_) {
        require(submitter_ != address(0), "KP: zero submitter");
        owner     = msg.sender;
        submitter = submitter_;
    }

    function setSubmitter(address s) external onlyOwner {
        require(s != address(0), "KP: zero submitter");
        submitter = s;
        emit SubmitterSet(s);
    }

    function preSeedToken(
        address factory,
        address token,
        uint256 amount
    ) external onlySubmitter {
        ILaunchpadFactory(factory).preSeedToken(token, amount);
    }

    function setPeer(
        address token,
        uint32  dstEid,
        bytes32 peer
    ) external onlySubmitter {
        IOFTPeer(token).setPeer(dstEid, peer);
    }

    function transferDelegate(
        address token,
        address multisig
    ) external onlySubmitter {
        require(multisig != address(0), "KP: zero multisig");
        IOFTDelegate(token).setDelegate(multisig);
    }

    function manualSeedPool(
        address factory,
        address token,
        bytes32 hookSalt,
        int24   tickLower,
        int24   tickUpper,
        uint160 sqrtInit,
        address creator,
        address creatorWallet,
        uint256 launchTimestamp,
        uint256 swapFeeBps,
        uint256 creatorShareBps,
        uint256 buybackShareBps,
        uint256 rewardsShareBps,
        uint256 platformShareBps,
        bool    antisniperEnabled,
        bool    maxWalletEnabled,
        bool    autoRenounceHook,
        uint256 seedAmt
    ) external onlySubmitter {
        ILaunchpadFactory(factory).manualSeedPool(
            token, hookSalt,
            tickLower, tickUpper, sqrtInit,
            creator, creatorWallet,
            launchTimestamp,
            swapFeeBps, creatorShareBps, buybackShareBps,
            rewardsShareBps, platformShareBps,
            antisniperEnabled, maxWalletEnabled, autoRenounceHook,
            seedAmt
        );
    }

    function rescueEth() external onlyOwner {
        (bool ok,) = owner.call{value: address(this).balance}("");
        require(ok, "KP: rescue failed");
    }

    receive() external payable {}
}

interface ILaunchpadFactory {
    function preSeedToken(address token, uint256 amount) external;
    function manualSeedPool(
        address token, bytes32 hookSalt,
        int24 tickLower, int24 tickUpper, uint160 sqrtInit,
        address creator, address creatorWallet, uint256 launchTimestamp,
        uint256 swapFeeBps, uint256 creatorShareBps, uint256 buybackShareBps,
        uint256 rewardsShareBps, uint256 platformShareBps,
        bool antisniperEnabled, bool maxWalletEnabled, bool autoRenounceHook,
        uint256 seedAmt
    ) external;
}

interface IOFTPeer {
    function setPeer(uint32 eid, bytes32 peer) external;
}

interface IOFTDelegate {
    function setDelegate(address delegate) external;
}
