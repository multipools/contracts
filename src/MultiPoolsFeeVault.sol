// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title  MultiPoolsFeeVault
 * @notice Accumulates creator swap fees and auto-LP buffers for all MultiPools tokens.
 * @custom:url https://multipools.trade
 */
contract MultiPoolsFeeVault {

    address public immutable platform;
    address public           factory;
    address public           autoLpSeeder;

    address private _deployer;

    mapping(bytes32 poolId => mapping(address creator => uint256)) public pendingCreator;
    mapping(bytes32 poolId => uint256)  public autoLpBuffer;
    mapping(address hook    => bool)    public authorizedHook;

    event FactorySet(address indexed factory);
    event AutoLpSeederSet(address indexed seeder);
    event HookAuthorized(address indexed hook);
    event Accumulated(bytes32 indexed poolId, address indexed creator, uint256 amount);
    event AutoLpCredited(bytes32 indexed poolId, uint256 amount);
    event AutoLpConsumed(bytes32 indexed poolId, uint256 amount);
    event AutoLpDustRefunded(bytes32 indexed poolId, uint256 amount);
    event CreatorClaimed(bytes32 indexed poolId, address indexed creator, uint256 amount);

    constructor(address platform_) {
        require(platform_ != address(0), "Vault: zero platform");
        platform  = platform_;
        _deployer = msg.sender;
    }

    modifier onlyHook() {
        require(authorizedHook[msg.sender], "Vault: not authorized hook");
        _;
    }

    modifier onlySeeder() {
        require(msg.sender == autoLpSeeder, "Vault: not autoLpSeeder");
        _;
    }

    function setFactory(address factory_) external {
        require(
            msg.sender == platform || (factory == address(0) && msg.sender == _deployer),
            "Vault: not authorized"
        );
        require(factory_ != address(0), "Vault: zero factory");
        factory = factory_;
        emit FactorySet(factory_);
    }

    function setAutoLpSeeder(address seeder_) external {
        address dep = _deployer;
        require(
            msg.sender == platform ||
            (autoLpSeeder == address(0) && dep != address(0) && msg.sender == dep),
            "Vault: not authorized"
        );
        require(seeder_ != address(0), "Vault: zero seeder");
        autoLpSeeder = seeder_;
        emit AutoLpSeederSet(seeder_);
    }

    function authorizeHook(address hook) external {
        require(msg.sender == factory, "Vault: not factory");
        require(hook != address(0),   "Vault: zero hook");
        require(!authorizedHook[hook], "Vault: already authorized");
        authorizedHook[hook] = true;
        emit HookAuthorized(hook);
    }

    function accumulate(
        bytes32 poolId,
        address creator,
        uint256 amount
    ) external payable onlyHook {
        require(msg.value == amount, "Vault: value mismatch");
        pendingCreator[poolId][creator] += amount;
        emit Accumulated(poolId, creator, amount);
    }

    function creditAutoLp(bytes32 poolId) external payable onlyHook {
        require(msg.value > 0, "Vault: zero value");
        autoLpBuffer[poolId] += msg.value;
        emit AutoLpCredited(poolId, msg.value);
    }

    function consumeAutoLpBuffer(bytes32 poolId, uint256 amount) external onlySeeder {
        require(autoLpBuffer[poolId] >= amount, "Vault: buffer insufficient");
        autoLpBuffer[poolId] -= amount;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "Vault: ETH transfer failed");
        emit AutoLpConsumed(poolId, amount);
    }

    function refundAutoLpDust(bytes32 poolId) external payable onlySeeder {
        autoLpBuffer[poolId] += msg.value;
        emit AutoLpDustRefunded(poolId, msg.value);
    }

    function claimCreator(bytes32 poolId) external returns (uint256 amount) {
        amount = pendingCreator[poolId][msg.sender];
        require(amount > 0, "Vault: nothing to claim");
        pendingCreator[poolId][msg.sender] = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "Vault: ETH transfer failed");
        emit CreatorClaimed(poolId, msg.sender, amount);
    }

    receive() external payable {}
}
