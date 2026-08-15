/**
 * upgrade-factory-hook.mjs
 *
 * Deploy new MultiPoolsLaunchpadFactory implementation (with updated MultiPoolsHook
 * bytecode — accumulate-pattern platform fees, claimPlatformFees(), currentFee())
 * and upgrade the live UUPS proxy on ETH + Base + RBH.
 *
 * ALSO computes and prints the new hook init-code hashes per chain so you can
 * update CHAIN_*_HOOK_INIT_HASH and VITE_HOOK_INIT_HASH_* env vars.
 *
 * Pre-requisites:
 *   cd contracts && forge build
 *
 * Usage:
 *   node contracts/scripts/upgrade-factory-hook.mjs
 *
 * Required env vars (Replit Secrets):
 *   ALCHEMY_API_KEY
 *   LAUNCH_PRIVATE_KEY   — funds + authorises upgrade (is keeper on factory proxy)
 *   CHAIN_ETH_FACTORY    — optional; used only for sanity-check
 */

import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath }               from "node:url";
import { resolve, dirname }            from "node:path";
import { ethers }                      from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");

// ── Config ────────────────────────────────────────────────────────────────────

const ALCHEMY_KEY = process.env.ALCHEMY_API_KEY;
const LAUNCH_KEY  = process.env.LAUNCH_PRIVATE_KEY;

if (!ALCHEMY_KEY) throw new Error("Missing ALCHEMY_API_KEY");
if (!LAUNCH_KEY)  throw new Error("Missing LAUNCH_PRIVATE_KEY");

// Factory proxy — same address on all 3 chains (CREATE2 deterministic)
const FACTORY_PROXY = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";

const CHAINS = [
  { name: "eth",  chainId: 1,    rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}` },
  { name: "base", chainId: 8453, rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}` },
  { name: "rbh",  chainId: 4663, rpc: "https://rpc.mainnet.chain.robinhood.com" },
];

// Hook constructor args differ by chain (only poolManager differs).
// These are the deployed addresses — must match what the factory passes to `new MultiPoolsHook(...)`.
// All other args (feeVault, buybackBurner, rewardsDistributor, platform, factory, autoLpSeeder)
// are the same on all chains and are read from the factory itself (they are immutables).
const POOL_MANAGER_BY_CHAIN = {
  1:    "0x000000000004444c5dc75cB358380D2e3dE08A90", // ETH
  8453: "0x498581fF718922c3f8e6A244956aF099B2652b2b", // Base
  4663: "0x8366a39CC670B4001A1121B8F6A443A643e40951", // RBH
};

// Fixed hook constructor args (same on all chains)
const PLATFORM       = "0x9a49e6ce66a55f4f558eb1ed650809b10cbb0000";
const FEE_VAULT      = "0xe3cad21cccd2fb9d4d42f464fe99599c08d03973"; // AutoLPSeeder = same addr
const BUYBACK_BURNER = process.env.CHAIN_ETH_BUYBACK_BURNER ?? "";   // read if set, else compute below
const AUTO_LP_SEEDER = "0xe3cad21cccd2fb9d4d42f464fe99599c08d03973";

// ── Helpers ───────────────────────────────────────────────────────────────────

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  try {
    const a = JSON.parse(readFileSync(p, "utf8"));
    return { abi: a.abi, bytecode: a.bytecode.object };
  } catch (e) {
    throw new Error(`Cannot read forge artifact ${name}: ${e.message}\nRun: cd contracts && forge build`);
  }
}

function makeProvider(cfg) {
  return new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
}

async function deployImpl(label, provider, wallet) {
  const { abi, bytecode } = forgeArtifact("MultiPoolsLaunchpadFactory");
  const factory  = new ethers.ContractFactory(abi, bytecode, wallet);
  const feeData  = await provider.getFeeData();
  const gasPrice = feeData.gasPrice ?? 1_000_000_000n;

  console.log(`  [${label}] Deploying new factory impl... (gasPrice: ${ethers.formatUnits(gasPrice, "gwei")} gwei)`);
  const contract = await factory.deploy({ gasLimit: 6_000_000n, gasPrice });
  const deployTx = contract.deploymentTransaction();
  console.log(`    tx: ${deployTx.hash}`);
  await contract.waitForDeployment();
  const addr = await contract.getAddress();
  console.log(`    ✅ [${label}] new impl: ${addr}`);
  return addr;
}

// ERC-1967 implementation slot (keccak256("eip1967.proxy.implementation") - 1)
const IMPL_SLOT = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";

async function readImplSlot(provider) {
  const raw = await provider.getStorage(FACTORY_PROXY, IMPL_SLOT).catch(() => null);
  if (!raw) return "unknown";
  return "0x" + raw.slice(-40);
}

const UPGRADE_ABI = [
  "function upgradeToAndCall(address newImplementation, bytes calldata data) external payable",
];

async function upgradeProxy(label, provider, wallet, newImpl) {
  const beforeImpl = await readImplSlot(provider);
  console.log(`  [${label}] Current impl: ${beforeImpl}`);
  if (beforeImpl.toLowerCase() === newImpl.toLowerCase()) {
    console.log(`  [${label}] ⚠️  Already on this impl — skipping upgrade`);
    return;
  }

  const proxy = new ethers.Contract(FACTORY_PROXY, UPGRADE_ABI, wallet);
  const feeData  = await provider.getFeeData();
  const gasPrice = feeData.gasPrice ?? 1_000_000_000n;
  const tx = await proxy.upgradeToAndCall(newImpl, "0x", { gasLimit: 150_000n, gasPrice });
  console.log(`    tx: ${tx.hash}`);
  await tx.wait();

  const afterImpl = await readImplSlot(provider);
  if (afterImpl.toLowerCase() !== newImpl.toLowerCase()) {
    throw new Error(`[${label}] Impl mismatch after upgrade: got ${afterImpl}, expected ${newImpl}`);
  }
  console.log(`    ✅ [${label}] Proxy upgraded → ${afterImpl}`);
}

/**
 * Compute keccak256 of hook initCode = bytecode + ABI-encoded constructor args.
 * Constructor: (poolManager, feeVault, buybackBurner, rewardsDistributor, platform, factory, autoLpSeeder)
 * This is the value that goes into CREATE2 address derivation.
 */
function computeHookInitHash(chainId, factoryAddr, hookConstructorArgs) {
  const { bytecode } = forgeArtifact("MultiPoolsHook");
  const { poolManager, feeVault, buybackBurner, rewardsDistributor, platform, factory, autoLpSeeder } = hookConstructorArgs;
  const encoded = ethers.AbiCoder.defaultAbiCoder().encode(
    ["address","address","address","address","address","address","address"],
    [poolManager, feeVault, buybackBurner, rewardsDistributor, platform, factory, autoLpSeeder],
  );
  const initCode = bytecode + encoded.slice(2); // strip 0x from encoded
  return ethers.keccak256("0x" + initCode.replace(/^0x/, ""));
}

// ── Read hook constructor args from live factory ───────────────────────────────

const FACTORY_READER_ABI = [
  "function feeVault() view returns (address)",
  "function buybackBurner() view returns (address)",
  "function rewardsDistributor() view returns (address)",
  "function platform() view returns (address)",
  "function autoLpSeeder() view returns (address)",
];

async function readFactoryArgs(provider) {
  const factory = new ethers.Contract(FACTORY_PROXY, FACTORY_READER_ABI, provider);
  const [feeVault, buybackBurner, rewardsDistributor, platform, autoLpSeeder] = await Promise.all([
    factory.feeVault().catch(() => null),
    factory.buybackBurner().catch(() => null),
    factory.rewardsDistributor().catch(() => null),
    factory.platform().catch(() => null),
    factory.autoLpSeeder().catch(() => null),
  ]);
  return { feeVault, buybackBurner, rewardsDistributor, platform, autoLpSeeder };
}

// ── Main ──────────────────────────────────────────────────────────────────────

const results = {};

for (const cfg of CHAINS) {
  console.log(`\n══════════════════════════════════════════════`);
  console.log(`  ${cfg.name.toUpperCase()} (chainId ${cfg.chainId})`);
  console.log(`══════════════════════════════════════════════`);

  const provider = makeProvider(cfg);
  const wallet   = new ethers.Wallet(LAUNCH_KEY, provider);

  const [bal, nonce] = await Promise.all([
    provider.getBalance(wallet.address),
    provider.getTransactionCount(wallet.address),
  ]);
  console.log(`  Wallet: ${wallet.address}  (${ethers.formatEther(bal)} ETH, nonce ${nonce})`);

  if (bal < ethers.parseEther("0.001")) {
    console.error(`  ❌ [${cfg.name}] Wallet has < 0.001 ETH — skipping`);
    results[cfg.name] = { error: "insufficient balance" };
    continue;
  }

  try {
    // Step 1: Deploy new factory impl
    const newImpl = await deployImpl(cfg.name, provider, wallet);

    // Step 2: Upgrade proxy
    await upgradeProxy(cfg.name, provider, wallet, newImpl);

    // Step 3: Read live factory args to compute accurate hook init hash
    console.log(`  [${cfg.name}] Reading factory immutables for hook init hash...`);
    const factoryArgs = await readFactoryArgs(provider);
    const poolManager = POOL_MANAGER_BY_CHAIN[cfg.chainId];

    let hookInitHash = null;
    if (factoryArgs.feeVault) {
      hookInitHash = computeHookInitHash(cfg.chainId, FACTORY_PROXY, {
        poolManager,
        feeVault:            factoryArgs.feeVault,
        buybackBurner:       factoryArgs.buybackBurner,
        rewardsDistributor:  factoryArgs.rewardsDistributor,
        platform:            factoryArgs.platform,
        factory:             FACTORY_PROXY,
        autoLpSeeder:        factoryArgs.autoLpSeeder,
      });
      console.log(`  ✅ [${cfg.name}] New hook init hash: ${hookInitHash}`);
      console.log(`     CHAIN_${cfg.name.toUpperCase()}_HOOK_INIT_HASH=${hookInitHash}`);
      console.log(`     VITE_HOOK_INIT_HASH_${cfg.name.toUpperCase()}=${hookInitHash}`);
    } else {
      console.warn(`  ⚠️  [${cfg.name}] Could not read factory args — compute init hash manually`);
    }

    results[cfg.name] = { newImpl, hookInitHash, status: "upgraded" };
  } catch (err) {
    console.error(`  ❌ [${cfg.name}] Error: ${err.message}`);
    results[cfg.name] = { error: err.message };
  }
}

console.log("\n══════════════════════════════════════════════");
console.log("  RESULTS");
console.log("══════════════════════════════════════════════");
console.log(JSON.stringify(results, null, 2));

const outPath = resolve(__dir, "upgrade-factory-hook-results.json");
writeFileSync(outPath, JSON.stringify(results, null, 2));
console.log(`\nResults saved to: ${outPath}`);

console.log("\n📋 NEXT STEPS:");
console.log("  1. Update Replit Secrets:");
console.log("     CHAIN_ETH_HOOK_INIT_HASH   → value printed above");
console.log("     CHAIN_BASE_HOOK_INIT_HASH  → value printed above");
console.log("     CHAIN_RBH_HOOK_INIT_HASH   → value printed above");
console.log("     CHAIN_ETH_HOOK_INIT_HASH_V2  → same as CHAIN_ETH_HOOK_INIT_HASH");
console.log("     CHAIN_BASE_HOOK_INIT_HASH_V2 → same as CHAIN_BASE_HOOK_INIT_HASH");
console.log("     CHAIN_RBH_HOOK_INIT_HASH_V2  → same as CHAIN_RBH_HOOK_INIT_HASH");
console.log("     VITE_HOOK_INIT_HASH_ETH  → value printed above");
console.log("     VITE_HOOK_INIT_HASH_BASE → value printed above");
console.log("     VITE_HOOK_INIT_HASH_RBH  → value printed above");
console.log("  2. Restart all keeper workflows");
console.log("  3. Verify new factory impl on Etherscan / BaseScan / Blockscout");
console.log("  4. New token launches will use the updated hook automatically");
