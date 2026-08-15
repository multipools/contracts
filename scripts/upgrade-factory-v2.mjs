/**
 * upgrade-factory-v2.mjs — Deploy a new MultiPoolsLaunchpadFactory implementation
 *                           and upgrade the live proxy on ETH + Base + RBH.
 *
 * What this script does:
 *   1. Compiles factory via forge (must run `cd contracts && forge build` first)
 *   2. Deploys the new implementation on each chain
 *   3. Calls proxy.upgradeToAndCall(newImpl, "0x") from keeper (keeper-sovereign upgrade)
 *
 * The factory proxy is keeper-sovereign: keeper can authorize upgrades even after
 * owner renounces. That's why we use KEEPER_PRIVATE_KEY for step 3 instead of
 * DEPLOYER_PRIVATE_KEY_V21_PROXY (though the proxy key also works).
 *
 * Usage:
 *   node contracts/scripts/upgrade-factory-v2.mjs
 *
 * Required env vars (auto-loaded from Replit Secrets):
 *   ALCHEMY_API_KEY
 *   KEEPER_PRIVATE_KEY       — used to call upgradeToAndCall (keeper-sovereign)
 *   LAUNCH_PRIVATE_KEY       — used to pay for new-impl deploy (has ETH on all chains)
 *   MULTIPOOLS_DVN_ADDR      — not used but checked to confirm env is set
 *
 * The proxy address is hard-coded: 0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000
 * (same on ETH + Base + RBH — CREATE2 via Wallet #2 at nonce 0)
 */

import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath }               from "node:url";
import { resolve, dirname }            from "node:path";
import { ethers }                      from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");

// ── Config ────────────────────────────────────────────────────────────────────

const ALCHEMY_KEY    = process.env.ALCHEMY_API_KEY;
const KEEPER_KEY     = process.env.KEEPER_PRIVATE_KEY;   // authorizes upgrade
const LAUNCH_KEY     = process.env.LAUNCH_PRIVATE_KEY;   // pays for impl deploy

if (!ALCHEMY_KEY)  throw new Error("Missing ALCHEMY_API_KEY");
if (!KEEPER_KEY)   throw new Error("Missing KEEPER_PRIVATE_KEY");
if (!LAUNCH_KEY)   throw new Error("Missing LAUNCH_PRIVATE_KEY");

// Factory proxy — same address on all 3 chains (CREATE2 deterministic)
const FACTORY_PROXY = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";

const CHAINS = [
  { name: "eth",  chainId: 1,    rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`       },
  { name: "base", chainId: 8453, rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`      },
  { name: "rbh",  chainId: 4663, rpc: `https://robinhood-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, rbhOverride: true },
];

const RBH_RPC = "https://rpc.mainnet.chain.robinhood.com"; // public RPC fallback for RBH

// ── Helpers ───────────────────────────────────────────────────────────────────

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  const a = JSON.parse(readFileSync(p, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

function makeProvider(cfg) {
  const rpc = cfg.rbhOverride ? RBH_RPC : cfg.rpc;
  return new ethers.JsonRpcProvider(rpc, cfg.chainId, { staticNetwork: true });
}

async function deployImpl(label, provider, wallet) {
  const { abi, bytecode } = forgeArtifact("MultiPoolsLaunchpadFactory");
  const factory   = new ethers.ContractFactory(abi, bytecode, wallet);
  const feeData   = await provider.getFeeData();
  const gasPrice  = feeData.gasPrice ?? 1_000_000_000n;

  // Factory bytecode is ~21KB → calldata alone costs ~340K gas + execution ~2M+
  // Use 6M hardcoded limit (safe upper bound for any factory size up to 24KB EIP-170 limit)
  const gasLimit = 6_000_000n;

  console.log(`  [${label}] Deploying new implementation... (gas: ${gasLimit}, price: ${ethers.formatUnits(gasPrice, "gwei")} gwei)`);
  const contract = await factory.deploy({ gasLimit, gasPrice });
  const deployTx = contract.deploymentTransaction();
  console.log(`    tx: ${deployTx.hash}`);
  await contract.waitForDeployment();
  const addr = await contract.getAddress();
  console.log(`    ✅ [${label}] new implementation: ${addr}`);
  return addr;
}

const UPGRADE_ABI = [
  "function upgradeToAndCall(address newImplementation, bytes calldata data) external payable",
  "function implementation() external view returns (address)",
];

async function upgradeProxy(label, provider, keeperWallet, newImpl) {
  const proxy = new ethers.Contract(FACTORY_PROXY, UPGRADE_ABI, keeperWallet);

  // Read current impl before upgrade
  const beforeImpl = await proxy.implementation().catch(() => "unknown");
  console.log(`  [${label}] Current impl: ${beforeImpl}`);

  const feeData  = await provider.getFeeData();
  const gasPrice = feeData.gasPrice ?? 1_000_000_000n;

  console.log(`  [${label}] Calling upgradeToAndCall(${newImpl}, "0x")...`);
  const tx = await proxy.upgradeToAndCall(newImpl, "0x", { gasLimit: 150_000n, gasPrice });
  console.log(`    tx: ${tx.hash}`);
  await tx.wait();

  // Confirm upgrade
  const afterImpl = await proxy.implementation().catch(() => "unknown");
  if (afterImpl.toLowerCase() !== newImpl.toLowerCase()) {
    throw new Error(`[${label}] Implementation mismatch after upgrade: got ${afterImpl}, expected ${newImpl}`);
  }
  console.log(`    ✅ [${label}] Proxy upgraded → ${afterImpl}`);
}

// ── Main ──────────────────────────────────────────────────────────────────────

const results = {};

for (const cfg of CHAINS) {
  console.log(`\n══════════════════════════════════════════════`);
  console.log(`  Upgrading factory on ${cfg.name.toUpperCase()} (chainId ${cfg.chainId})`);
  console.log(`══════════════════════════════════════════════`);

  const provider       = makeProvider(cfg);
  const launchWallet   = new ethers.Wallet(LAUNCH_KEY, provider);
  const keeperWallet   = new ethers.Wallet(KEEPER_KEY, provider);

  const [launchBal, keeperBal, nonce] = await Promise.all([
    provider.getBalance(launchWallet.address),
    provider.getBalance(keeperWallet.address),
    provider.getTransactionCount(launchWallet.address),
  ]);
  console.log(`  Launch wallet:  ${launchWallet.address}  (${ethers.formatEther(launchBal)} ETH, nonce ${nonce})`);
  console.log(`  Keeper wallet:  ${keeperWallet.address}  (${ethers.formatEther(keeperBal)} ETH)`);

  if (launchBal < ethers.parseEther("0.005")) {
    console.error(`  ❌ [${cfg.name}] Launch wallet has < 0.005 ETH — skipping (fund it first)`);
    results[cfg.name] = { error: "insufficient balance" };
    continue;
  }

  try {
    // Step 1: Deploy new implementation (funded by LAUNCH_PRIVATE_KEY)
    const newImpl = await deployImpl(cfg.name, provider, launchWallet);

    // Step 2: Upgrade the proxy — launchWallet IS the on-chain factory.keeper (0x60D28...)
    await upgradeProxy(cfg.name, provider, launchWallet, newImpl);

    results[cfg.name] = { newImpl, status: "upgraded" };
  } catch (err) {
    console.error(`  ❌ [${cfg.name}] Error: ${err.message}`);
    results[cfg.name] = { error: err.message };
  }
}

console.log("\n══════════════════════════════════════════════");
console.log("  UPGRADE RESULTS");
console.log("══════════════════════════════════════════════");
console.log(JSON.stringify(results, null, 2));

// Save results to file
const outPath = resolve(__dir, "upgrade-factory-v2-results.json");
writeFileSync(outPath, JSON.stringify(results, null, 2));
console.log(`\nResults saved to: ${outPath}`);

// Reminder for next steps
console.log("\n📋 NEXT STEPS after upgrade:");
console.log("  1. Update VITE_FACTORY_ADDRESS and CHAIN_*_FACTORY env vars if they changed");
console.log("  2. Verify new impl on Etherscan/BaseScan/Blockscout");
console.log("  3. Run Steps 5–6 (manual per-token renounce + factory renounce) when ready");
