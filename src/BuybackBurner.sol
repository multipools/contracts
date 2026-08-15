// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title  BuybackBurner
 * @notice Accumulates ETH from swap fees and executes permissionless buyback-and-burn.
 * @custom:url https://multipools.trade
 */
contract BuybackBurner {

    uint256 public constant BUYBACK_THRESHOLD = 0.01 ether;

    address public immutable owner;
    address public           swapHelper;
    address public           factory;

    address private _deployer;

    mapping(bytes32 poolId => uint256) public pendingEth;
    mapping(bytes32 poolId => address) public tokenOf;

    event FundsAdded(bytes32 indexed poolId, uint256 amount);
    event BuybackExecuted(bytes32 indexed poolId, uint256 ethSpent, uint256 tokenBurned);
    event SwapHelperUpdated(address indexed swapHelper);
    event FactorySet(address indexed factory);
    event PoolRegistered(bytes32 indexed poolId, address indexed token);

    constructor(address swapHelper_, address owner_) {
        require(swapHelper_ != address(0), "Buyback: zero swapHelper");
        require(owner_      != address(0), "Buyback: zero owner");
        swapHelper = swapHelper_;
        owner      = owner_;
        _deployer  = msg.sender;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Buyback: not owner");
        _;
    }

    modifier onlyFactory() {
        require(msg.sender == factory, "Buyback: not factory");
        _;
    }

    function setSwapHelper(address swapHelper_) external onlyOwner {
        require(swapHelper_ != address(0), "Buyback: zero swapHelper");
        swapHelper = swapHelper_;
        emit SwapHelperUpdated(swapHelper_);
    }

    function setFactory(address factory_) external {
        require(
            msg.sender == owner || (factory == address(0) && msg.sender == _deployer),
            "Buyback: not authorized"
        );
        require(factory_ != address(0), "Buyback: zero factory");
        factory   = factory_;
        _deployer = address(0);
        emit FactorySet(factory_);
    }

    function registerPool(bytes32 poolId, address token) external onlyFactory {
        require(token != address(0),          "Buyback: zero token");
        require(tokenOf[poolId] == address(0), "Buyback: already registered");
        tokenOf[poolId] = token;
        emit PoolRegistered(poolId, token);
    }

    function addFunds(bytes32 poolId) external payable {
        require(msg.value > 0, "Buyback: zero value");
        pendingEth[poolId] += msg.value;
        emit FundsAdded(poolId, msg.value);
    }

    function executeBuyback(
        bytes32 poolId,
        bytes calldata poolKeyEncoded,
        uint160 sqrtPriceLimit
    ) external {
        address token = tokenOf[poolId];
        require(token != address(0),                        "Buyback: unregistered pool");
        require(pendingEth[poolId] >= BUYBACK_THRESHOLD,    "Buyback: threshold not met");
        require(swapHelper != address(0),                   "Buyback: no swapHelper");

        uint256 eth = pendingEth[poolId];
        pendingEth[poolId] = 0;

        (bool ok, bytes memory ret) = swapHelper.call{value: eth}(
            abi.encodeWithSignature(
                "buy((address,address,uint24,int24,address),uint160,uint256,address)",
                abi.decode(poolKeyEncoded, (bytes)),
                sqrtPriceLimit,
                0,
                address(this)
            )
        );
        require(ok, "Buyback: swap failed");

        uint256 tokensBought = ret.length >= 32 ? abi.decode(ret, (uint256)) : 0;
        if (tokensBought > 0) {
            IERC20(token).transfer(address(0xdead), tokensBought);
        }

        emit BuybackExecuted(poolId, eth, tokensBought);
    }

    receive() external payable {}
}
