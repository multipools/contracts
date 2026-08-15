# MultiPools Contracts

Smart contracts for MultiPools, an omnichain token launchpad built on Uniswap v4 and LayerZero V2.

One `launch()` call deploys an ERC-20 token simultaneously on Ethereum, Base, and Robinhood Chain, initializes a Uniswap v4 AMM pool with a 1% fee hook on each chain, seeds token-only liquidity into each pool, and wires full cross-chain transfers via a custom DVN. No bonding curve. Pure AMM pricing from the first block.

Website: https://multipools.trade

---

## Contracts

### Core

| Contract | Description |
|---|---|
| `MultiPoolsLaunchpadFactory` | UUPS upgradeable factory. Entry point for `launch()`. Orchestrates token deploy, hook deploy, pool init, LP seeding, and LayerZero cross-chain message. |
| `MultiPoolsToken` | OFT ERC-20 token. Identical address on all chains via CREATE2. Includes ERC-7572 `contractURI()`, 2% max wallet window, and anti-snipe expiry. |
| `MultiPoolsTokenFactory` | Deploys tokens via CREATE2 using `keccak256(abi.encode(creator, name, symbol, nonce))` as salt. |
| `MultiPoolsHook` | Uniswap v4 hook. Accrues 1% fee to `FeeVault` on every swap. Locks LP positions permanently. |
| `MultiPoolsFeeVault` | Accumulates swap fees per token per creator. 70% claimable by creator, 30% routed to platform. |
| `MultiPoolsLiquiditySeeder` | Seeds token-only liquidity above `tickUpper` so no ETH is needed at launch time. |
| `AutoLPSeeder` | Accumulates platform fees then auto-compounds them into LP positions. |

### Bridging and DVN

| Contract | Description |
|---|---|
| `MultiPoolsLZAdapter` | OFTAdapter. Sends cross-chain OApp messages to remote chains carrying token and hook salts, creator address, and pool parameters. |
| `MultiPoolsDVN` | Custom DVN. Six isolated route wallets sign and verify packets. Calls `ReceiveUln302.verify()` and `commitVerification()` in one atomic transaction. |
| `DvnConfigurator` | Sets ULN config per token on all chains so the custom DVN is recognized as the required verifier. |
| `DvnConfigLib` | Library encoding ULN config structs for `endpoint.setConfig()`. |
| `MultiPoolsExecutor` | Calls `lzReceive()` on destination chains after DVN verification is committed. |

### Rewards and Utilities

| Contract | Description |
|---|---|
| `BuybackBurner` | Uses platform fees to buy back the launched token on-chain and burn it. |
| `RewardsDistributor` | Distributes token rewards from platform fees to LP holders. |
| `SwapHelper` | Executes exact-input swaps via Uniswap v4 `PoolManager.unlock()`. |
| `ArbVault` | Profit-sharing vault for arbitrage profits. Charges 0.1% withdrawal fee. |
| `MultiPoolsBridge` | Legacy bridge relay for pre-DVN token transfers. |
| `MultiPoolsKeeperProxy` | Keeper-owned proxy for permissioned protocol operations. |
| `MultiPoolsTokenLocker` | Locks token positions for the configured lock period. |

---

## Deployed Addresses

All addresses are identical on Ethereum (1), Base (8453), and Robinhood Chain (4663) unless noted.

### Core Protocol

| Contract | Address |
|---|---|
| Factory Proxy (UUPS) | `0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000` |
| LZ Adapter | `0x0fc53A7E94d0d92df70462c91819e808f127FD01` |
| Token Factory | `0xd47D7B2CA130e58F175A83d9B4C53E06BD425489` |
| Fee Vault | `0x5d8B6AD5C9EA8D3136dAC5c114bFd5C2Ff44cbc9` |
| Liquidity Seeder | `0xA811d26a6ec52F1f3b636FE11D1e2c266626bb5e` |
| Auto LP Seeder | `0xe3caD21cccD2fB9D4D42F464Fe99599C08D03973` |
| Buyback Burner | `0xe8e7456F17De4d805F6A6C831da93eF075560E53` |
| Rewards Distributor | `0x042671f5B6DC64389f955bcb8D31A3Cb24A54864` |
| Swap Helper | `0x02360B08Ac321Bea472d404C77033B1bfCfD7134` |

### DVN and Executor

| Contract | Address |
|---|---|
| MultiPools DVN | `0x829310352947Cc868c910DD133038Bd837EF0000` |
| DVN Configurator | `0x87BCc0dD2d3e86cffbFF2e4059D2d200C4140000` |
| MultiPools Executor | `0x8673aFB1196d09F09957F25BFBC939152b4E0000` |

### Hook Init Hashes

These are required when computing the hook CREATE2 address off-chain. The hash depends on the factory address and is therefore chain-specific.

| Chain | Hook Init Hash |
|---|---|
| Ethereum | `0x71a99e0fb505619dbc7fcd3e99ecacc44b26cca89678252ce49eb492d54cb764` |
| Base | `0x0dfb2f36ef9f8a65e2d37710ee8e3a37ee43a7e84532504e4c43c40ed6eb4cfa` |
| Robinhood Chain | `0x563864893beb9011fdf0a78724d32d3d28aacf409f71d9546c7cd854b7508ad5` |

### Uniswap v4 Pool Managers

| Chain | Address |
|---|---|
| Ethereum | `0x000000000004444c5dc75cB358380D2e3dE08A90` |
| Base | `0x498581fF718922c3f8e6A244956aF099B2652b2b` |
| Robinhood Chain | `0x8366a39CC670B4001A1121B8F6A443A643e40951` |

---

## Build

Requirements: [Foundry](https://getfoundry.sh) and Node.js 18+.

```bash
git clone --recurse-submodules https://github.com/multipools/contracts
cd contracts
npm install
forge build
```

If you cloned without `--recurse-submodules`:

```bash
git submodule update --init --recursive
npm install
forge build
```

---

## Test

```bash
# Foundry unit and integration tests
forge test

# Specific test file
forge test --match-path test/unit/Factory.t.sol -vvv

# Invariant tests
forge test --match-path test/invariant/Invariants.t.sol

# Hardhat end-to-end tests (requires Alchemy key)
ALCHEMY_API_KEY=... npx hardhat test
```

---

## Deploy

Each deploy script reads private keys and API keys from environment variables. No secrets are hardcoded.

```bash
# Deploy all contracts to one chain
CHAIN=eth DEPLOYER_PRIVATE_KEY=0x... forge script script/DeployV21.s.sol --rpc-url $RPC_URL --broadcast

# Wire LayerZero peers between chains
forge script script/WireV21.s.sol --rpc-url $RPC_URL --broadcast

# Compute hook init hash (needed after factory redeploy)
forge script script/ComputeHookInitHash.s.sol --rpc-url $RPC_URL
```

Required environment variables:

| Variable | Description |
|---|---|
| `DEPLOYER_PRIVATE_KEY` | Deployer wallet private key |
| `ALCHEMY_API_KEY` | Alchemy API key for RPC access |
| `ETHERSCAN_API_KEY` | For contract verification on Ethereum and Base |

---

## Architecture

```
User calls launch()
        |
        v
MultiPoolsLaunchpadFactory (UUPS proxy)
        |
        +-- TokenFactory.deploy(salt) --> MultiPoolsToken (same addr all chains via CREATE2)
        |
        +-- deploy hook with mined salt --> MultiPoolsHook (Uniswap v4, bits 0x0ACC)
        |
        +-- PoolManager.initialize() --> pool with hook
        |
        +-- LiquiditySeeder.seed() --> token-only LP position locked forever
        |
        +-- LZAdapter.sendBoth() --> LayerZero message to remote chains
                    |
                    v
           MultiPoolsDVN
           (per-route wallet)
                    |
           verify() + commitVerification()
                    |
                    v
           MultiPoolsExecutor
                    |
           lzReceive() on remote chain
                    |
           repeat: token deploy + hook deploy + pool init + LP seed
```

### Fee Flow

```
swap on any chain
        |
        v
MultiPoolsHook.afterSwap()
        |
        v
FeeVault.accrue(token, creator, amount)
        |
        +-- 70% --> creator (claimCreator())
        |
        +-- 30% --> platform --> BuybackBurner / RewardsDistributor
```

---

## Token Supply Distribution

Total supply: 69,000,000,000 tokens (69 billion).

| Allocation | Amount | Destination |
|---|---|---|
| Source chain pool | 42,000,000,000 | Seeded into Uniswap v4 pool on launch chain |
| Remote chain 1 pool | 13,500,000,000 | Seeded into pool on first remote chain |
| Remote chain 2 pool | 13,500,000,000 | Seeded into pool on second remote chain |

All liquidity is permanent. The hook does not allow LP withdrawal.

---

## Networks

| Network | Chain ID | LayerZero EID | RPC |
|---|---|---|---|
| Ethereum | 1 | 30101 | Standard Ethereum mainnet |
| Base | 8453 | 30184 | Standard Base mainnet |
| Robinhood Chain | 4663 | 30416 | `https://rpc.mainnet.chain.robinhood.com` |

---

## License

MIT
