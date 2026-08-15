/**
 * upgrade-factory-base-only.mjs
 *
 * Deploy new MultiPoolsLaunchpadFactory implementation on Base only
 * and upgrade the UUPS proxy. Run this once the LAUNCH wallet on Base
 * has been topped up with at least 0.001 ETH.
 *
 * After running, update these env vars to the printed hash:
 *   CHAIN_BASE_HOOK_INIT_HASH
 *   CHAIN_BASE_HOOK_INIT_HASH_V2
 *   contracts.ts HOOK_INIT_HASHES_V21.base fallback
 *
 * Pre-requisite:
 *   cd contracts && forge build
 *
 * Usage:
 *   node contracts/scripts/upgrade-factory-base-only.mjs
 *
 * Required env vars:
 *   ALCHEMY_API_KEY
 *   LAUNCH_PRIVATE_KEY
 *
 * IMPORTANT: After updating CHAIN_BASE_HOOK_INIT_HASH you MUST also update
 * the hardcoded fallback in artifacts/metapools-app/src/lib/contracts.ts
 * HOOK_INIT_HASHES_V21.base to the new hash value, then rebuild the frontend.
 * The pre-computed new hash (if hook source is unchanged) is:
 *   0xd9ab44d583e4c78fe6adbe4965cab9f8b048aeac6c2a51504cddc1d56fd0c4e2
 * Verify by re-running this script after deploy.
 */

import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath }               from "node:url";
import { resolve, dirname }            from "node:path";
import { ethers }                      from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");

const ALCHEMY_KEY = process.env.ALCHEMY_API_KEY;
const LAUNCH_KEY  = process.env.LAUNCH_PRIVATE_KEY;

if (!ALCHEMY_KEY) throw new Error("Missing ALCHEMY_API_KEY");
if (!LAUNCH_KEY)  throw new Error("Missing LAUNCH_PRIVATE_KEY");

const FACTORY_PROXY   = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";
const BASE_CHAIN_ID   = 8453;
const BASE_RPC        = `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`;
const BASE_PM         = "0x498581fF718922c3f8e6A244956aF099B2652b2b";
const IMPL_SLOT       = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  const a = JSON.parse(readFileSync(p, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

const FACTORY_READER_ABI = [
  "function feeVault() view returns (address)",
  "function buybackBurner() view returns (address)",
  "function rewardsDistributor() view returns (address)",
  "function platform() view returns (address)",
  "function autoLpSeeder() view returns (address)",
];

const UPGRADE_ABI = [
  "function upgradeToAndCall(address newImplementation, bytes calldata data) external payable",
];

const provider = new ethers.JsonRpcProvider(BASE_RPC, BASE_CHAIN_ID, { staticNetwork: true });
const wallet   = new ethers.Wallet(LAUNCH_KEY, provider);

const [bal, nonce] = await Promise.all([
  provider.getBalance(wallet.address),
  provider.getTransactionCount(wallet.address),
]);
console.log(`Wallet: ${wallet.address}  (${ethers.formatEther(bal)} ETH, nonce ${nonce})`);

if (bal < ethers.parseEther("0.001")) {
  throw new Error(`Insufficient balance: ${ethers.formatEther(bal)} ETH. Top up to at least 0.001 ETH.`);
}

// Deploy new impl
const { abi, bytecode: implBytecode } = forgeArtifact("MultiPoolsLaunchpadFactory");
const factory  = new ethers.ContractFactory(abi, implBytecode, wallet);
const feeData  = await provider.getFeeData();
const gasPrice = feeData.gasPrice ?? 1_000_000_000n;

console.log(`Deploying new factory impl on Base... (gasPrice: ${ethers.formatUnits(gasPrice, "gwei")} gwei)`);
const implContract = await factory.deploy({ gasLimit: 6_000_000n, gasPrice });
console.log(`  tx: ${implContract.deploymentTransaction().hash}`);
await implContract.waitForDeployment();
const newImpl = await implContract.getAddress();
console.log(`✅ New factory impl: ${newImpl}`);

// Upgrade proxy
const beforeImpl = "0x" + (await provider.getStorage(FACTORY_PROXY, IMPL_SLOT)).slice(-40);
console.log(`Current impl: ${beforeImpl}`);

const proxy = new ethers.Contract(FACTORY_PROXY, UPGRADE_ABI, wallet);
const upgTx = await proxy.upgradeToAndCall(newImpl, "0x", { gasLimit: 150_000n, gasPrice });
console.log(`  upgrade tx: ${upgTx.hash}`);
await upgTx.wait();
const afterImpl = "0x" + (await provider.getStorage(FACTORY_PROXY, IMPL_SLOT)).slice(-40);
if (afterImpl.toLowerCase() !== newImpl.toLowerCase()) {
  throw new Error(`Impl mismatch after upgrade: got ${afterImpl}, expected ${newImpl}`);
}
console.log(`✅ Proxy upgraded → ${afterImpl}`);

// Compute new hookInitHash
const factoryContract = new ethers.Contract(FACTORY_PROXY, FACTORY_READER_ABI, provider);
const [feeVault, buybackBurner, rewardsDistributor, platform, autoLpSeeder] = await Promise.all([
  factoryContract.feeVault(),
  factoryContract.buybackBurner(),
  factoryContract.rewardsDistributor(),
  factoryContract.platform(),
  factoryContract.autoLpSeeder(),
]);

const { bytecode: hookBytecode } = forgeArtifact("MultiPoolsHook");
const encoded = ethers.AbiCoder.defaultAbiCoder().encode(
  ["address","address","address","address","address","address","address"],
  [BASE_PM, feeVault, buybackBurner, rewardsDistributor, platform, FACTORY_PROXY, autoLpSeeder],
);
const initCode = hookBytecode + encoded.slice(2);
const hookInitHash = ethers.keccak256("0x" + initCode.replace(/^0x/, ""));

console.log(`\n✅ New Base hookInitHash: ${hookInitHash}`);
console.log(`\nNEXT STEPS:`);
console.log(`1. Update env var: CHAIN_BASE_HOOK_INIT_HASH=${hookInitHash}`);
console.log(`2. Update env var: CHAIN_BASE_HOOK_INIT_HASH_V2=${hookInitHash}`);
console.log(`3. Update contracts.ts HOOK_INIT_HASHES_V21.base fallback to: '${hookInitHash}'`);
console.log(`4. Restart all keeper workflows`);

writeFileSync(resolve(__dir, "upgrade-factory-base-results.json"), JSON.stringify({ newImpl, hookInitHash }, null, 2));
console.log(`\nResults saved to contracts/scripts/upgrade-factory-base-results.json`);
