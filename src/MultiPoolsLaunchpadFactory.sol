// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable}        from "@openzeppelin/contracts/access/Ownable.sol";
import {MessagingFee}   from "@layerzerolabs/oapp-evm/contracts/oapp/OApp.sol";

import {IPoolManager}               from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey}                    from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency}                   from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks}                     from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath}                   from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolId, PoolIdLibrary}      from "@uniswap/v4-core/src/types/PoolId.sol";
import {IERC20}                     from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {MultiPoolsToken}            from "./MultiPoolsToken.sol";
import {MultiPoolsTokenFactory}     from "./MultiPoolsTokenFactory.sol";
import {MultiPoolsHook}             from "./MultiPoolsHook.sol";
import {MultiPoolsFeeVault}         from "./MultiPoolsFeeVault.sol";
import {MultiPoolsLiquiditySeeder}  from "./MultiPoolsLiquiditySeeder.sol";
import {AutoLPSeeder}               from "./AutoLPSeeder.sol";
import {BuybackBurner}              from "./BuybackBurner.sol";
import {RewardsDistributor}         from "./RewardsDistributor.sol";

interface IMultiPoolsLZAdapter {
    function sendBoth(
        uint32 eid1, bytes calldata msg1,
        uint32 eid2, bytes calldata msg2,
        bytes calldata opts,
        MessagingFee calldata fee1,
        MessagingFee calldata fee2,
        address refundTo
    ) external payable;

    function quoteBoth(
        uint32 eid1, bytes calldata msg1,
        uint32 eid2, bytes calldata msg2,
        bytes calldata opts
    ) external view returns (MessagingFee memory f1, MessagingFee memory f2);
}

/**
 * @title  MultiPoolsLaunchpadFactory
 * @notice UUPS upgradeable factory for the MultiPools omnichain token launchpad.
 *
 * Minimal hand-rolled UUPS: `upgradeToAndCall()` + `initialize()` without OZ
 * upgradeable overhead (~600 bytes saved vs OZ UUPSUpgradeable).
 *
 * Keeper-sovereign: all admin functions callable by owner OR keeper.
 * After owner renounces, keeper manages everything — including future upgrades.
 *
 * @custom:url https://multipools.trade
 */
contract MultiPoolsLaunchpadFactory is Ownable {
    using PoolIdLibrary for PoolKey;

    // ── ERC-1967 implementation slot ─────────────────────────────────────────
    bytes32 private constant _IMPL_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    // ── Custom errors ─────────────────────────────────────────────────────────
    error NotAuthorized();
    error AlreadyInitialized();
    error ZeroAddress();
    error NotKeeper();
    error NotAdapter();
    error BadAmount();
    error FeeOutOfRange();
    error PlatformShareTooLow();
    error SharesMustSum();
    error AdapterNotSet();
    error SwapHelperNotSet();
    error InsufficientETH();
    error TransferFailed();
    error RefundFailed();
    error BadHookBits();
    error NoTokens();
    error UnknownMsg();
    error ZeroPrice();

    // ── Constants ─────────────────────────────────────────────────────────────
    uint32 public constant ETH_EID  = 30101;
    uint32 public constant BASE_EID = 30184;
    uint32 public constant RBH_EID  = 30416;

    uint256 public constant ETH_CHAIN_ID  = 1;
    uint256 public constant BASE_CHAIN_ID = 8453;
    uint256 public constant RBH_CHAIN_ID  = 4663;

    uint8   public constant MSG_REMOTE_SEED = 1;
    uint16  public constant HOOK_BITS       = 0x0ACC;
    uint24  public constant POOL_FEE        = 0;
    int24   public constant TICK_SPACING    = 60;

    uint256 public constant ORIGIN_ALLOC = 42_000_000_000e18;
    uint256 public constant REMOTE_ALLOC = 13_500_000_000e18;
    uint256 public constant LAUNCH_FEE   = 0.0025 ether;
    uint256 public constant SHARES_TOTAL = 9_000;

    // ── Upgrade / init state ──────────────────────────────────────────────────
    bool private _initialized;

    // ── Protocol state (set once in initialize, then storage) ─────────────────
    IPoolManager              public poolManager;
    MultiPoolsTokenFactory    public tokenFactory;
    MultiPoolsFeeVault        public feeVault;
    MultiPoolsLiquiditySeeder public seeder;
    AutoLPSeeder              public autoLpSeeder;
    BuybackBurner             public buybackBurner;
    RewardsDistributor        public rewardsDistributor;
    address                   public platform;

    // ── Mutable admin ─────────────────────────────────────────────────────────
    address public keeper;
    address public swapHelper;
    address public adapter;
    address public dvnConfigurator;
    uint256 public launchPriceWei;
    uint128 public remoteGasLimit;

    // ── Per-token state ───────────────────────────────────────────────────────
    struct LaunchParams {
        string  name;
        string  symbol;
        string  logoIPFS;
        uint256 nonce;
        uint256 swapFeeBps;
        uint256 creatorShareBps;
        uint256 buybackShareBps;
        uint256 rewardsShareBps;
        uint256 platformShareBps;
        address creatorWallet;
        bool    antisniperEnabled;
        bool    maxWalletEnabled;
        uint256 initialBuyEth;
        bool    autoRenounceHook;
    }

    struct SeedInfo {
        PoolKey key;
        int24   tickLower;
        int24   tickUpper;
        bool    seeded;
        uint256 initialBuyEth;
        address creatorWallet;
    }
    mapping(address token => SeedInfo) public seedInfo;

    // ── Events ────────────────────────────────────────────────────────────────
    event TokenLaunched(
        address indexed token,
        address indexed hook,
        address indexed creator,
        string  name,
        string  symbol,
        string  logoIPFS,
        bytes32 salt,
        uint256 nonce,
        uint256 originChainId,
        int24   tickLower,
        int24   tickUpper,
        uint160 sqrtInit,
        uint256 swapFeeBps
    );
    event TokenLive(address indexed token, address indexed hook, uint256 chainId);
    event PoolSeeded(address indexed token, address indexed hook, uint256 amount);
    event TokenPreSeeded(address indexed token, uint256 amount, uint256 chainId);
    event InitialBuyExecuted(address indexed token, address indexed creator, uint256 ethSpent, uint256 tokensOut);
    event Upgraded(address indexed implementation);

    // ── Constructor (implementation — owner is irrelevant here) ───────────────
    // Sets a placeholder owner on the implementation itself;
    // the proxy's actual owner is set via initialize().
    constructor() Ownable(address(1)) {}

    // ── Auth modifier ─────────────────────────────────────────────────────────

    modifier onlyAuth() {
        if (msg.sender != owner() && msg.sender != keeper) revert NotAuthorized();
        _;
    }

    // ── Initialize (called once through proxy) ────────────────────────────────

    function initialize(
        IPoolManager              poolManager_,
        MultiPoolsTokenFactory    tokenFactory_,
        MultiPoolsFeeVault        feeVault_,
        MultiPoolsLiquiditySeeder seeder_,
        AutoLPSeeder              autoLpSeeder_,
        BuybackBurner             buybackBurner_,
        RewardsDistributor        rewardsDistributor_,
        address                   platform_,
        address                   dvnConfigurator_
    ) external {
        if (_initialized) revert AlreadyInitialized();
        _initialized = true;

        if (address(poolManager_)        == address(0)) revert ZeroAddress();
        if (address(tokenFactory_)       == address(0)) revert ZeroAddress();
        if (address(feeVault_)           == address(0)) revert ZeroAddress();
        if (address(seeder_)             == address(0)) revert ZeroAddress();
        if (address(autoLpSeeder_)       == address(0)) revert ZeroAddress();
        if (address(buybackBurner_)      == address(0)) revert ZeroAddress();
        if (address(rewardsDistributor_) == address(0)) revert ZeroAddress();
        if (platform_                    == address(0)) revert ZeroAddress();

        _transferOwnership(msg.sender);

        poolManager        = poolManager_;
        tokenFactory       = tokenFactory_;
        feeVault           = feeVault_;
        seeder             = seeder_;
        autoLpSeeder       = autoLpSeeder_;
        buybackBurner      = buybackBurner_;
        rewardsDistributor = rewardsDistributor_;
        platform           = platform_;
        dvnConfigurator    = dvnConfigurator_;
        launchPriceWei     = 43_478_261;
        remoteGasLimit     = 5_000_000;
    }

    // ── UUPS upgrade ──────────────────────────────────────────────────────────

    /// @notice Upgrade to a new implementation. Keeper can do this after owner renounces.
    function upgradeToAndCall(address newImpl, bytes calldata data) external onlyAuth {
        if (newImpl.code.length == 0) revert ZeroAddress();
        assembly { sstore(_IMPL_SLOT, newImpl) }
        emit Upgraded(newImpl);
        if (data.length > 0) {
            (bool ok,) = address(this).call(data);
            if (!ok) revert TransferFailed();
        }
    }

    // ── Admin (owner OR keeper) ───────────────────────────────────────────────

    function setKeeper(address v) external onlyAuth { keeper = v; }
    function setSwapHelper(address v) external onlyAuth {
        if (v == address(0)) revert ZeroAddress();
        swapHelper = v;
    }
    function setAdapter(address v) external onlyAuth {
        if (v == address(0)) revert ZeroAddress();
        adapter = v;
    }
    function setDvnConfigurator(address v) external onlyAuth { dvnConfigurator = v; }
    function setLaunchPrice(uint256 v) external onlyAuth {
        if (v == 0) revert ZeroPrice();
        launchPriceWei = v;
    }
    function setRemoteGasLimit(uint128 v) external onlyAuth { remoteGasLimit = v; }
    function setPlatform(address v)       external onlyAuth {
        if (v == address(0)) revert ZeroAddress();
        platform = v;
    }

    // ── Keeper-only ───────────────────────────────────────────────────────────

    /// @notice Step 1: factory (token owner) sets token's LZ delegate → dvnConfigurator.
    ///         Step 2: keeper calls dvnConfigurator.configure(token) on each chain.
    function configureTokenDvn(address token) external {
        if (msg.sender != keeper) revert NotKeeper();
        if (dvnConfigurator == address(0)) return;
        MultiPoolsToken(token).setDelegate(dvnConfigurator);
    }

    function preSeedToken(address token, uint256 amount) external {
        if (msg.sender != keeper) revert NotKeeper();
        if (amount != ORIGIN_ALLOC && amount != REMOTE_ALLOC) revert BadAmount();
        MultiPoolsToken(token).preSeed(address(this), amount);
        emit TokenPreSeeded(token, amount, block.chainid);
    }

    /// @notice Set contractURI on a deployed token so on-chain metadata indexers
    ///         (GMGN, DexScreener, etc.) can fetch name/symbol/image from contractURI().
    ///         Callable by keeper, owner, or platform.
    function setTokenContractURI(address token, string calldata uri) external {
        if (msg.sender != keeper && msg.sender != owner() && msg.sender != platform)
            revert NotAuthorized();
        MultiPoolsToken(token).setContractURI(uri);
    }

    /// @notice Set a LayerZero peer on a deployed token.
    ///         Called by keeper during V2.1 launch flow to enable cross-chain bridging.
    ///         Callable by keeper or owner.
    function setTokenPeer(address token, uint32 dstEid, bytes32 peer) external {
        if (msg.sender != keeper && msg.sender != owner()) revert NotAuthorized();
        MultiPoolsToken(token).setPeer(dstEid, peer);
    }

    /// @notice Lock a hook's configuration permanently (sets hook.locked = true).
    ///         Keeper calls this ~3 minutes after launch so the antisniper window
    ///         (60 s) has safely expired before locking.  Callable by keeper or owner.
    ///         Idempotent: calling again on an already-locked hook is a no-op.
    function lockHook(address hookAddr) external onlyAuth {
        MultiPoolsHook(payable(hookAddr)).lockForever();
    }

    /// @notice Renounce ownership of a deployed token.
    ///         Called by keeper (Phase 7) after all LZ wiring and source verification
    ///         are confirmed on all three chains (ETH + Base + RBH).
    ///
    ///         After renounce the following remain fully functional:
    ///           - Cross-chain bridge (token.send / lzReceive)
    ///           - DVN verify + commitVerification pipeline
    ///           - Self-executor pipeline
    ///           - DVN config updates via dvnConfigurator (endpoint delegate preserved)
    ///
    ///         The following are permanently blocked post-renounce:
    ///           - setPeer (cannot add a 4th chain)
    ///           - setDelegate (cannot replace DVN infra; existing delegate still works)
    ///           - setContractURI (metadata URL is frozen)
    ///
    ///         Callable by keeper or owner.
    function renounceTokenOwnership(address token) external {
        if (msg.sender != keeper && msg.sender != owner()) revert NotAuthorized();
        MultiPoolsToken(token).renounceOwnership();
    }

    // ── Quote / Launch ────────────────────────────────────────────────────────

    function quoteLaunch(
        uint256        initialBuyEth,
        bytes calldata remote1Msg,
        bytes calldata remote2Msg
    ) external view returns (
        uint256 launchFee,
        uint256 lzFee1,
        uint256 lzFee2,
        uint256 total
    ) {
        (uint32 eid1, uint32 eid2) = _remoteEids();
        bytes memory opts = _lzOptions();
        (MessagingFee memory f1, MessagingFee memory f2) =
            IMultiPoolsLZAdapter(adapter).quoteBoth(eid1, remote1Msg, eid2, remote2Msg, opts);
        launchFee = LAUNCH_FEE;
        lzFee1    = f1.nativeFee;
        lzFee2    = f2.nativeFee;
        total     = launchFee + lzFee1 + lzFee2 + initialBuyEth;
    }

    function buildRemoteMsg(
        address        token,
        bytes32        hookSalt,
        int24          tickLower,
        int24          tickUpper,
        uint160        sqrtInit,
        uint256        launchTimestamp,
        LaunchParams calldata p
    ) external pure returns (bytes memory) {
        return abi.encode(
            MSG_REMOTE_SEED,
            token, hookSalt,
            tickLower, tickUpper, sqrtInit,
            p.creatorWallet, launchTimestamp, p.logoIPFS,
            p.swapFeeBps, p.creatorShareBps, p.buybackShareBps,
            p.rewardsShareBps, p.platformShareBps,
            p.antisniperEnabled, p.maxWalletEnabled, p.autoRenounceHook
        );
    }

    function launch(
        address        token,
        bytes32        hookSalt,
        LaunchParams calldata p,
        bytes calldata remote1Msg,
        bytes calldata remote2Msg
    ) external payable returns (address hook) {
        if (token == address(0)) revert ZeroAddress();
        if (p.swapFeeBps < 30 || p.swapFeeBps > 500) revert FeeOutOfRange();
        if (p.platformShareBps < 1_000) revert PlatformShareTooLow();
        if (p.creatorShareBps + p.buybackShareBps +
            p.rewardsShareBps + p.platformShareBps != SHARES_TOTAL) revert SharesMustSum();
        if (adapter == address(0)) revert AdapterNotSet();

        address creatorWallet = p.creatorWallet != address(0) ? p.creatorWallet : msg.sender;

        int24   tickUpper_ = _priceToTick(launchPriceWei);
        int24   tickLower_ = TickMath.minUsableTick(TICK_SPACING);
        uint160 sqrtInit_  = TickMath.getSqrtPriceAtTick(tickUpper_ + TICK_SPACING);

        (uint32 eid1, uint32 eid2) = _remoteEids();
        bytes memory opts = _lzOptions();
        (MessagingFee memory f1, MessagingFee memory f2) =
            IMultiPoolsLZAdapter(adapter).quoteBoth(eid1, remote1Msg, eid2, remote2Msg, opts);

        if (msg.value < LAUNCH_FEE + f1.nativeFee + f2.nativeFee + p.initialBuyEth) revert InsufficientETH();

        hook = _seedPool(
            token, hookSalt,
            tickLower_, tickUpper_, sqrtInit_,
            msg.sender, creatorWallet,
            block.timestamp, p,
            ORIGIN_ALLOC
        );

        IMultiPoolsLZAdapter(adapter).sendBoth{value: f1.nativeFee + f2.nativeFee}(
            eid1, remote1Msg, eid2, remote2Msg, opts,
            MessagingFee(f1.nativeFee, 0),
            MessagingFee(f2.nativeFee, 0),
            msg.sender
        );

        (bool ok,) = platform.call{value: LAUNCH_FEE}("");
        if (!ok) revert TransferFailed();

        if (p.initialBuyEth > 0) {
            if (swapHelper == address(0)) revert SwapHelperNotSet();
            PoolKey memory key = PoolKey({
                currency0:   Currency.wrap(address(0)),
                currency1:   Currency.wrap(token),
                fee:         POOL_FEE,
                tickSpacing: TICK_SPACING,
                hooks:       IHooks(hook)
            });
            seedInfo[token] = SeedInfo({
                key:           key,
                tickLower:     tickLower_,
                tickUpper:     tickUpper_,
                seeded:        true,
                initialBuyEth: p.initialBuyEth,
                creatorWallet: creatorWallet
            });
        }

        uint256 remaining = address(this).balance;
        if (remaining > p.initialBuyEth) {
            (ok,) = msg.sender.call{value: remaining - p.initialBuyEth}("");
            if (!ok) revert RefundFailed();
        }

        emit TokenLaunched(
            token, hook, msg.sender,
            p.name, p.symbol, p.logoIPFS,
            keccak256(abi.encode(msg.sender, p.name, p.symbol, p.nonce)),
            p.nonce, block.chainid,
            tickLower_, tickUpper_, sqrtInit_,
            p.swapFeeBps
        );
    }

    // ── Called by adapter on remote chains ────────────────────────────────────

    function receiveRemote(bytes calldata _message) external {
        if (msg.sender != adapter) revert NotAdapter();
        _processRemote(_message);
    }

    /// @notice Keeper recovery: manually seed a remote pool using the same payload format.
    function manualSeedPool(bytes calldata payload) external {
        if (msg.sender != keeper) revert NotKeeper();
        _processRemote(payload);
    }

    // ── Internal ──────────────────────────────────────────────────────────────

    function _processRemote(bytes calldata _message) internal {
        (
            uint8   msgType,
            address token,
            bytes32 hookSalt,
            int24   tickLower,
            int24   tickUpper,
            uint160 sqrtInit,
            address creatorWallet,
            uint256 launchTimestamp,
            string  memory logoIPFS,
            uint256 swapFeeBps,
            uint256 creatorShareBps,
            uint256 buybackShareBps,
            uint256 rewardsShareBps,
            uint256 platformShareBps,
            bool    antisniperEnabled,
            bool    maxWalletEnabled,
            bool    autoRenounceHook
        ) = abi.decode(
            _message,
            (uint8, address, bytes32, int24, int24, uint160,
             address, uint256, string,
             uint256, uint256, uint256, uint256, uint256,
             bool, bool, bool)
        );

        if (msgType != MSG_REMOTE_SEED) revert UnknownMsg();

        LaunchParams memory p;
        p.swapFeeBps        = swapFeeBps;
        p.creatorShareBps   = creatorShareBps;
        p.buybackShareBps   = buybackShareBps;
        p.rewardsShareBps   = rewardsShareBps;
        p.platformShareBps  = platformShareBps;
        p.antisniperEnabled = antisniperEnabled;
        p.maxWalletEnabled  = maxWalletEnabled;
        p.autoRenounceHook  = autoRenounceHook;
        p.initialBuyEth     = 0;

        address hook = _seedPool(
            token, hookSalt,
            tickLower, tickUpper, sqrtInit,
            address(0), creatorWallet,
            launchTimestamp, p,
            REMOTE_ALLOC
        );

        emit TokenLive(token, hook, block.chainid);
        (logoIPFS);
    }

    function executeInitialBuy(address token, uint256 minTokenOut) external returns (bool) {
        if (msg.sender != keeper) revert NotKeeper();
        require(swapHelper != address(0), "no swapHelper");

        SeedInfo storage si = seedInfo[token];
        if (!si.seeded) revert NoTokens();
        uint256 eth = si.initialBuyEth;
        if (eth == 0) return false;

        address wallet   = si.creatorWallet;
        si.initialBuyEth = 0;

        (bool ok, bytes memory ret) = swapHelper.call{value: eth}(
            abi.encodeWithSignature(
                "buy((address,address,uint24,int24,address),uint160,uint256,address)",
                si.key, TickMath.MIN_SQRT_PRICE + 1, minTokenOut, wallet
            )
        );
        require(ok, string(ret));
        emit InitialBuyExecuted(token, wallet, eth, ret.length >= 32 ? abi.decode(ret, (uint256)) : 0);
        return true;
    }

    function _seedPool(
        address       token,
        bytes32       hookSalt,
        int24         tickLower,
        int24         tickUpper,
        uint160       sqrtInit,
        address       creator,
        address       creatorWallet,
        uint256       launchTimestamp,
        LaunchParams memory p,
        uint256       seedAmt
    ) internal returns (address hook) {
        hook = address(new MultiPoolsHook{salt: hookSalt}(
            poolManager, feeVault, buybackBurner, rewardsDistributor,
            platform, address(this), address(autoLpSeeder)
        ));
        if (uint160(hook) & 0x3FFF != HOOK_BITS) revert BadHookBits();

        PoolKey memory key = PoolKey({
            currency0:   Currency.wrap(address(0)),
            currency1:   Currency.wrap(token),
            fee:         POOL_FEE,
            tickSpacing: TICK_SPACING,
            hooks:       IHooks(hook)
        });
        bytes32 poolId = PoolId.unwrap(key.toId());

        MultiPoolsHook(payable(hook)).registerPool(
            poolId, creatorWallet, token,
            p.swapFeeBps, p.creatorShareBps, p.buybackShareBps,
            p.rewardsShareBps, p.platformShareBps,
            launchTimestamp, p.antisniperEnabled
        );

        feeVault.authorizeHook(hook);
        buybackBurner.registerPool(poolId, token);
        poolManager.initialize(key, sqrtInit);

        if (p.maxWalletEnabled && creator != address(0)) {
            address[] memory exempt = new address[](3);
            exempt[0] = address(this);
            exempt[1] = address(poolManager);
            exempt[2] = creatorWallet;
            MultiPoolsToken(token).configureMaxWallet(launchTimestamp, exempt);
        }

        uint256 balance = IERC20(token).balanceOf(address(this));
        uint256 amount  = balance < seedAmt ? balance : seedAmt;
        if (amount == 0) revert NoTokens();
        IERC20(token).approve(address(seeder), amount);
        seeder.seedLiquidity(key, tickLower, tickUpper, amount);

        // Note: hook lock is deferred — keeper calls lockHook() ~3 min after launch
        // so the antisniper window (60 s) has safely expired before locking.
        emit PoolSeeded(token, hook, amount);
    }

    function _lzOptions() internal view returns (bytes memory) {
        uint128 gas = remoteGasLimit;
        // LZ v3 options: TYPE_3(2) + WORKER_ID(1) + length(2) + OPTION_TYPE_LZRECEIVE(1) + gas(16) = 22 bytes
        return abi.encodePacked(uint16(0x0003), uint8(0x01), uint16(0x0011), uint8(0x01), gas);
    }

    function _remoteEids() internal view returns (uint32 eid1, uint32 eid2) {
        uint256 cid = block.chainid;
        if (cid == ETH_CHAIN_ID)  return (BASE_EID, RBH_EID);
        if (cid == BASE_CHAIN_ID) return (ETH_EID,  RBH_EID);
        if (cid == RBH_CHAIN_ID)  return (ETH_EID,  BASE_EID);
        revert ZeroAddress();
    }

    function _priceToTick(uint256 priceWei) internal pure returns (int24) {
        uint256 sqrtP = (10**9) * (2**96) / _sqrt(priceWei);
        if (sqrtP < TickMath.MIN_SQRT_PRICE + 1) sqrtP = TickMath.MIN_SQRT_PRICE + 1;
        if (sqrtP > TickMath.MAX_SQRT_PRICE - 1) sqrtP = TickMath.MAX_SQRT_PRICE - 1;
        int24 tick = TickMath.getTickAtSqrtPrice(uint160(sqrtP));
        return (tick / TICK_SPACING) * TICK_SPACING;
    }

    function _sqrt(uint256 x) internal pure returns (uint256 y) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        y = x;
        while (z < y) { y = z; z = (x / z + z) / 2; }
    }

    receive() external payable {}
}
