/**
 * deploy-all.mjs — Deploy all 10 MultiPools contracts to one chain.
 *
 * Loads bytecode from Foundry out/ (no recompile needed).
 * Uses ethers v6 (same as keeper) to avoid forge RPC networking issues.
 *
 * Usage:
 *   CHAIN=eth  node contracts/scripts/deploy-all.mjs
 *   CHAIN=base node contracts/scripts/deploy-all.mjs
 *   CHAIN=rbh  node contracts/scripts/deploy-all.mjs
 *
 * Required env vars:
 *   DEPLOYER_PRIVATE_KEY_V8
 *   ALCHEMY_API_KEY
 *   PLATFORM_WALLET
 *   KEEPER_PRIVATE_KEY  (submitter EOA for KeeperProxy)
 */

import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath }              from "node:url";
import { resolve, dirname }           from "node:path";
import { ethers }                     from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir  = dirname(fileURLToPath(import.meta.url));
const OUT    = resolve(__dir, "../../contracts/out");

// ── Config ────────────────────────────────────────────────────────────────────

const CHAIN  = process.env.CHAIN ?? "eth";
const DEPLOYER_KEY   = process.env.DEPLOYER_PRIVATE_KEY_V8;
const ALCHEMY_KEY    = process.env.ALCHEMY_API_KEY;
const PLATFORM       = process.env.PLATFORM_WALLET;
const KEEPER_KEY     = process.env.KEEPER_PRIVATE_KEY;

if (!DEPLOYER_KEY) throw new Error("Missing DEPLOYER_PRIVATE_KEY_V8");
if (!ALCHEMY_KEY)  throw new Error("Missing ALCHEMY_API_KEY");
if (!PLATFORM)     throw new Error("Missing PLATFORM_WALLET");
if (!KEEPER_KEY)   throw new Error("Missing KEEPER_PRIVATE_KEY");

// Submitter EOA derived from keeper key
const SUBMITTER = new ethers.Wallet(KEEPER_KEY).address;
console.log("Keeper submitter:", SUBMITTER);

const CHAIN_CONFIG = {
  eth:  { rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`,      chainId: 1,    pm: "0x000000000004444c5dc75cB358380D2e3dE08A90" },
  base: { rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`,      chainId: 8453, pm: "0x498581fF718922c3f8e6A244956aF099B2652b2b" },
  rbh:  { rpc: `https://robinhood-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, chainId: 4663, pm: "0x8366a39CC670B4001A1121B8F6A443A643e40951" },
};

const cfg = CHAIN_CONFIG[CHAIN];
if (!cfg) throw new Error(`Unknown CHAIN: ${CHAIN}. Use eth | base | rbh`);

// ── Helpers ───────────────────────────────────────────────────────────────────

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  const a = JSON.parse(readFileSync(p, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

async function deployContract(name, wallet, ...args) {
  const { abi, bytecode } = forgeArtifact(name);
  const nonce = await wallet.provider.getTransactionCount(wallet.address);
  console.log(`  [nonce ${nonce}] Deploying ${name}...`);
  const factory  = new ethers.ContractFactory(abi, bytecode, wallet);
  // Auto-estimate gas; multiply by 1.5 for safety (especially on RBH)
  const estimated = await factory.getDeployTransaction(...args)
    .then(tx => wallet.provider.estimateGas({ ...tx, from: wallet.address }))
    .catch(() => 6_000_000n);
  const gasLimit = estimated * 3n / 2n;
  const contract = await factory.deploy(...args, { gasLimit });
  const tx = contract.deploymentTransaction();
  console.log(`    tx: ${tx.hash} (gas: ${gasLimit})`);
  await contract.waitForDeployment();
  const addr = await contract.getAddress();
  console.log(`    ✅ ${name}: ${addr}`);
  return { contract, address: addr };
}

async function callMethod(label, contract, method, ...args) {
  console.log(`  Calling ${label}...`);
  const tx = await contract[method](...args);
  await tx.wait();
  console.log(`    ✅ ${label}`);
}

// ── Main ──────────────────────────────────────────────────────────────────────

const provider = new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
const wallet   = new ethers.Wallet(DEPLOYER_KEY, provider);

const balance = await provider.getBalance(wallet.address);
const nonce   = await provider.getTransactionCount(wallet.address);
const feeData = await provider.getFeeData();

console.log(`\n=== DEPLOY TO ${CHAIN.toUpperCase()} (chainId ${cfg.chainId}) ===`);
console.log(`Deployer:   ${wallet.address}`);
console.log(`Balance:    ${ethers.formatEther(balance)} ETH`);
console.log(`Nonce:      ${nonce}`);
console.log(`Gas price:  ${ethers.formatUnits(feeData.gasPrice ?? 0n, "gwei")} gwei`);
console.log(`Platform:   ${PLATFORM}`);
console.log(`PoolMgr:    ${cfg.pm}`);

if (nonce !== 0) {
  console.warn(`\n⚠️  WARNING: nonce is ${nonce}, not 0. Factory will NOT be at 0x1464328d...0000!`);
  console.warn("   Press Ctrl+C to abort, or wait 5s to continue anyway...");
  await new Promise(r => setTimeout(r, 5000));
}

// ── Deploy 10 contracts in fixed nonce order ──────────────────────────────────

console.log("\n── Phase 1: Deploy ──────────────────────────────────────────────");

// nonce 0: TokenFactory
const { address: tokenFactoryAddr } = await deployContract("MultiPoolsTokenFactory", wallet);

// nonce 1: FeeVault(platform)
const { address: feeVaultAddr, contract: feeVault } = await deployContract("MultiPoolsFeeVault", wallet, PLATFORM);

// nonce 2: RewardsDistributor()
const { address: rewardsAddr } = await deployContract("RewardsDistributor", wallet);

// nonce 3: LiquiditySeeder(poolManager)
const { address: seederAddr } = await deployContract("MultiPoolsLiquiditySeeder", wallet, cfg.pm);

// nonce 4: SwapHelper(poolManager)
const { address: swapHelperAddr } = await deployContract("SwapHelper", wallet, cfg.pm);

// nonce 5: AutoLPSeeder(poolManager, feeVault)
const { address: autoLpAddr } = await deployContract("AutoLPSeeder", wallet, cfg.pm, feeVaultAddr);

// nonce 6: BuybackBurner(swapHelper, platform)
const { address: buybackAddr, contract: buyback } = await deployContract("BuybackBurner", wallet, swapHelperAddr, PLATFORM);

// nonce 7: LaunchpadFactory(pm, tokenFactory, feeVault, seeder, autoLp, buyback, rewards, platform)
const { address: factoryAddr, contract: factory } = await deployContract(
  "MultiPoolsLaunchpadFactory", wallet,
  cfg.pm, tokenFactoryAddr, feeVaultAddr, seederAddr, autoLpAddr, buybackAddr, rewardsAddr, PLATFORM,
);

// nonce 8: KeeperProxy(submitter)
const { address: keeperAddr } = await deployContract("MultiPoolsKeeperProxy", wallet, SUBMITTER);

// nonce 9: TokenLocker()
const { address: lockerAddr } = await deployContract("MultiPoolsTokenLocker", wallet);

// nonce 10: ArbVault(platform)
const { address: arbVaultAddr } = await deployContract("ArbVault", wallet, PLATFORM);

// ── Wire ──────────────────────────────────────────────────────────────────────

console.log("\n── Phase 2: Wire ────────────────────────────────────────────────");

const { abi: vaultAbi }   = forgeArtifact("MultiPoolsFeeVault");
const { abi: buybackAbi } = forgeArtifact("BuybackBurner");
const { abi: factoryAbi } = forgeArtifact("MultiPoolsLaunchpadFactory");

const vaultContract   = new ethers.Contract(feeVaultAddr,  vaultAbi,   wallet);
const buybackContract = new ethers.Contract(buybackAddr,   buybackAbi, wallet);
const factoryContract = new ethers.Contract(factoryAddr,   factoryAbi, wallet);

await callMethod("feeVault.setFactory(factory)",   vaultContract,   "setFactory", factoryAddr);
await callMethod("buyback.setFactory(factory)",    buybackContract, "setFactory", factoryAddr);
await callMethod("factory.setKeeper(keeperProxy)", factoryContract, "setKeeper",  keeperAddr);

// ── Output ────────────────────────────────────────────────────────────────────

const result = {
  chain:          CHAIN,
  chainId:        cfg.chainId,
  deployer:       wallet.address,
  factory:        factoryAddr,
  tokenFactory:   tokenFactoryAddr,
  feeVault:       feeVaultAddr,
  rewards:        rewardsAddr,
  seeder:         seederAddr,
  swapHelper:     swapHelperAddr,
  autoLpSeeder:   autoLpAddr,
  buyback:        buybackAddr,
  keeperProxy:    keeperAddr,
  tokenLocker:    lockerAddr,
  arbVault:       arbVaultAddr,
};

const outFile = resolve(__dir, `deploy-${CHAIN}-result.json`);
writeFileSync(outFile, JSON.stringify(result, null, 2));

console.log("\n=== DEPLOY COMPLETE ===");
console.log(JSON.stringify(result, null, 2));
console.log(`\nSaved to: ${outFile}`);
console.log("\nNext: CHAIN=<other> node contracts/scripts/deploy-all.mjs");
console.log("Then: node contracts/scripts/wire-lz.mjs  (after all 3 chains deployed)");
