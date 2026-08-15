ob n            e.   w 4w3 ww we w 3q 4wrqew wr99uygc       /**
 * upgrade-factory-lockhook.mjs
 *
 * Deploy new MultiPoolsLaunchpadFactory implementation (adds lockHook() function)
 * and upgrade the live UUPS proxy on ETH + Base + RBH.
 *
 * Hook bytecode is UNCHANGED — hook init hashes do NOT need updating.
 *
 * ETH note: if a prior deploy tx is still pending, this script polls until
 * confirmed before proceeding to the proxy upgrade.
 *
 * Usage:
 *   cd contracts && forge build
 *   node contracts/scripts/upgrade-factory-lockhook.mjs
 */

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { resolve, dirname } from "node:path";
import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");

const ALCHEMY_KEY = process.env.ALCHEMY_API_KEY;
const LAUNCH_KEY  = process.env.LAUNCH_PRIVATE_KEY;
if (!ALCHEMY_KEY) throw new Error("Missing ALCHEMY_API_KEY");
if (!LAUNCH_KEY)  throw new Error("Missing LAUNCH_PRIVATE_KEY");

const FACTORY_PROXY = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";
const IMPL_SLOT     = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";

// Pending ETH impl tx from prior run (empty string = deploy fresh)
const PENDING_ETH_TX = "0x491153652e71c83d8d864439ade84ec530394e967b89b563a4316dba85d5bf50";

const CHAINS = [
  { name: "ETH",  chainId: 1,    rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, gasLimit: 6_000_000n },
  { name: "Base", chainId: 8453, rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, gasLimit: 6_000_000n },
  { name: "RBH",  chainId: 4663, rpc: "https://rpc.mainnet.chain.robinhood.com",              gasLimit: 30_000_000n },
];

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  const a = JSON.parse(readFileSync(p, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

async function readImplSlot(provider) {
  const raw = await provider.getStorage(FACTORY_PROXY, IMPL_SLOT).catch(() => null);
  if (!raw) return "unknown";
  return "0x" + raw.slice(-40);
}

async function waitForPendingTx(provider, txHash) {
  console.log(`  Waiting for pending tx ${txHash}...`);
  for (let i = 0; i < 60; i++) {
    const r = await provider.getTransactionReceipt(txHash).catch(() => null);
    if (r) {
      if (r.status !== 1) throw new Error(`Tx ${txHash} FAILED (status=${r.status})`);
      console.log(`  ✅ Pending tx confirmed — impl: ${r.contractAddress}`);
      return r.contractAddress;
    }
    await new Promise(r => setTimeout(r, 10_000)); // poll every 10 s
  }
  throw new Error(`Tx ${txHash} not confirmed after 10 min`);
}

async function deployImpl(label, provider, wallet, gasLimit) {
  const { abi, bytecode } = forgeArtifact("MultiPoolsLaunchpadFactory");
  const factory  = new ethers.ContractFactory(abi, bytecode, wallet);
  const feeData  = await provider.getFeeData();
  const gasPrice = feeData.gasPrice ?? 1_000_000_000n;
  console.log(`  [${label}] Deploying impl (gasPrice: ${ethers.formatUnits(gasPrice, "gwei")} gwei)...`);
  const contract = await factory.deploy({ gasLimit, gasPrice });
  console.log(`    tx: ${contract.deploymentTransaction().hash}`);
  await contract.waitForDeployment();
  const addr = await contract.getAddress();
  console.log(`  ✅ [${label}] new impl: ${addr}`);
  return addr;
}

const UPGRADE_ABI = [
  "function upgradeToAndCall(address newImplementation, bytes calldata data) external payable",
];

async function upgradeProxy(label, provider, wallet, newImpl) {
  const before = await readImplSlot(provider);
  console.log(`  [${label}] Current impl: ${before}`);
  if (before.toLowerCase() === newImpl.toLowerCase()) {
    console.log(`  [${label}] ⚠️  Already on this impl — skip`);
    return;
  }
  const proxy = new ethers.Contract(FACTORY_PROXY, UPGRADE_ABI, wallet);
  const feeData  = await provider.getFeeData();
  const gasPrice = feeData.gasPrice ?? 1_000_000_000n;
  const tx = await proxy.upgradeToAndCall(newImpl, "0x", { gasLimit: 200_000n, gasPrice });
  console.log(`    tx: ${tx.hash}`);
  await tx.wait();
  const after = await readImplSlot(provider);
  if (after.toLowerCase() !== newImpl.toLowerCase())
    throw new Error(`[${label}] Impl mismatch after upgrade: ${after}`);
  console.log(`  ✅ [${label}] proxy → ${after}`);
}

async function upgradeChain(cfg) {
  console.log(`\n${"═".repeat(50)}\n  ${cfg.name} (chainId ${cfg.chainId})\n${"═".repeat(50)}`);
  const provider = new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
  const wallet   = new ethers.Wallet(LAUNCH_KEY, provider);
  console.log(`  Wallet: ${wallet.address} (nonce: ${await provider.getTransactionCount(wallet.address)})`);

  let implAddr;

  // ETH: recover impl address from pending tx if applicable
  if (cfg.chainId === 1 && PENDING_ETH_TX) {
    try {
      implAddr = await waitForPendingTx(provider, PENDING_ETH_TX);
    } catch (e) {
      console.warn(`  ETH pending tx recovery failed: ${e.message} — deploying fresh`);
    }
  }

  if (!implAddr) {
    implAddr = await deployImpl(cfg.name, provider, wallet, cfg.gasLimit);
  }

  await upgradeProxy(cfg.name, provider, wallet, implAddr);
  return { chain: cfg.name, impl: implAddr };
}

// ── Main ──────────────────────────────────────────────────────────────────────
// Run ETH first (pending tx), then Base + RBH in parallel.
const ethResult   = await upgradeChain(CHAINS[0]);
const [baseResult, rbhResult] = await Promise.all([
  upgradeChain(CHAINS[1]),
  upgradeChain(CHAINS[2]),
]);

console.log("\n\n══ DONE ═══════════════════════════════════════════════════");
console.log("New factory implementations:");
console.log(`  ETH:  ${ethResult.impl}`);
console.log(`  Base: ${baseResult.impl}`);
console.log(`  RBH:  ${rbhResult.impl}`);
console.log("\nHook init hashes: UNCHANGED (hook bytecode not modified).");
console.log("No env var updates needed.\n");
