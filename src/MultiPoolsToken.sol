// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {OFT}     from "@layerzerolabs/oft-evm/contracts/OFT.sol";
import {Origin}  from "@layerzerolabs/oapp-evm/contracts/oapp/OAppReceiver.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title  MultiPoolsToken
 * @notice OFT token for MultiPools — identical address on ETH, Base, and RBH via CREATE2.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsToken is OFT {

    address private constant _CANONICAL_LZ_ENDPOINT = 0x1a44076050125825900e736c501f859c50fE728c;
    address private constant _RBH_LZ_ENDPOINT       = 0x6F475642a6e85809B1c36Fa62763669b1b48DD5B;

    uint256 public constant MAX_SUPPLY        = 69_000_000_000e18;
    uint256 public constant MAX_WALLET_BPS    = 200;
    uint256 public constant MAX_WALLET_WINDOW = 60;

    uint256 public maxWalletExpiry;
    mapping(address => bool) public maxWalletExempt;

    string public graffiti;
    string public contractURI;

    bool private _preSeeded;

    constructor(
        string  memory name_,
        string  memory symbol_,
        string  memory graffiti_,
        address        creator_,
        address        delegate_
    )
        OFT(
            name_,
            symbol_,
            _CANONICAL_LZ_ENDPOINT.code.length > 0
                ? _CANONICAL_LZ_ENDPOINT
                : _RBH_LZ_ENDPOINT,
            delegate_
        )
        Ownable(delegate_)
    {
        require(creator_  != address(0), "MPToken: zero creator");
        require(delegate_ != address(0), "MPToken: zero delegate");
        graffiti = graffiti_;
    }

    function sharedDecimals() public pure override returns (uint8) {
        return 6;
    }

    function preSeed(address to, uint256 amount) external onlyOwner {
        require(!_preSeeded,          "MPToken: already pre-seeded");
        require(amount <= MAX_SUPPLY, "MPToken: exceeds max supply");
        _preSeeded = true;
        _mint(to, amount);
    }

    function configureMaxWallet(
        uint256            launchTimestamp,
        address[] calldata exempt
    ) external onlyOwner {
        maxWalletExpiry = launchTimestamp + MAX_WALLET_WINDOW;
        for (uint256 i = 0; i < exempt.length; i++) {
            if (exempt[i] != address(0)) maxWalletExempt[exempt[i]] = true;
        }
    }

    function setContractURI(string calldata uri_) external onlyOwner {
        contractURI = uri_;
    }

    function _update(address from, address to, uint256 amount) internal override {
        super._update(from, to, amount);
        if (from != address(0) && to != address(0)) {
            uint256 expiry = maxWalletExpiry;
            if (expiry != 0 && block.timestamp < expiry && !maxWalletExempt[to]) {
                uint256 maxBalance = totalSupply() * MAX_WALLET_BPS / 10_000;
                require(balanceOf(to) <= maxBalance, "MPToken: max wallet exceeded");
            }
        }
    }

    function lzReceive(
        Origin calldata  _origin,
        bytes32          _guid,
        bytes calldata   _message,
        address          _executor,
        bytes calldata   _extraData
    ) public payable override {
        address canonEp = _CANONICAL_LZ_ENDPOINT.code.length > 0
            ? _CANONICAL_LZ_ENDPOINT
            : _RBH_LZ_ENDPOINT;
        address altEp = _CANONICAL_LZ_ENDPOINT.code.length > 0
            ? _RBH_LZ_ENDPOINT
            : _CANONICAL_LZ_ENDPOINT;

        if (msg.sender == canonEp) {
            super.lzReceive(_origin, _guid, _message, _executor, _extraData);
        } else if (msg.sender == altEp) {
            address expectedPeer = address(uint160(uint256(peers[_origin.srcEid])));
            require(expectedPeer != address(0), "MPToken: no peer");
            require(
                address(uint160(uint256(_origin.sender))) == expectedPeer,
                "MPToken: wrong peer"
            );
            _lzReceive(_origin, _guid, _message, _executor, _extraData);
        } else {
            revert("MPToken: sender not endpoint");
        }
    }
}
