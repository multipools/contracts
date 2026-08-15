/**
 * Upgrades factory proxy on ETH + RBH only (Base already done).
 * Uses launchWallet for both deploy and upgradeToAndCall.
 */
import { readFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");
const ALCHEMY_KEY = process.env.ALCHEMY_API_KEY;
const LAUNCH_KEY  = process.env.LAUNCH_PRIVATE_KEY;
if (!ALCHEMY_KEY || !LAUNCH_KEY) throw new Error("Missing env vars");

const FACTORY_PROXY = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";
const IMPL_SLOT = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";

const CHAINS = [
  { name: "ETH", chainId: 1,    rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}` },
  { name: "RBH", chainId: 4663, rpc: "https://rpc.mainnet.chain.robinhood.com" },
];

function forgeArtifact(name) {
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  const a = JSON.parse(readFileSync(p, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

const UPGRADE_ABI = [
  "function upgradeToAndCall(address newImplementation, bytes calldata data) external payable",
];

for (const cfg of CHAINS) {
  console.log(`\n── ${cfg.name} ──`);
  const provider = new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
  const wallet   = new ethers.Wallet(LAUNCH_KEY, provider);

  const bal = await provider.getBalance(wallet.address);
  console.log(`  wallet: ${wallet.address}  balance: ${ethers.formatEther(bal)} ETH`);

  // Check current impl
  const currentImpl = await provider.getStorage(FACTORY_PROXY, IMPL_SLOT)
    .then(v => "0x" + v.slice(-40)).catch(() => "?");
  console.log(`  current impl: ${currentImpl}`);

  const feeData  = await provider.getFeeData();
  const gasPrice = (feeData.gasPrice ?? 1_000_000_000n) * 120n / 100n; // +20% buffer
  console.log(`  gasPrice: ${ethers.formatUnits(gasPrice, "gwei")} gwei`);

  // Deploy new implementation
  const { abi, bytecode } = forgeArtifact("MultiPoolsLaunchpadFactory");
  const factory  = new ethers.ContractFactory(abi, bytecode, wallet);
  console.log(`  Deploying new implementation...`);
  const deployTx = await factory.deploy({ gasLimit: 6_000_000n, gasPrice });
  const deployReceipt = await deployTx.deploymentTransaction().wait();
  const newImpl = await deployTx.getAddress();
  console.log(`  ✅ New impl: ${newImpl}  (gas used: ${deployReceipt.gasUsed})`);

  // Upgrade proxy
  const proxy = new ethers.Contract(FACTORY_PROXY, UPGRADE_ABI, wallet);
  const feeData2  = await provider.getFeeData();
  const gasPrice2 = (feeData2.gasPrice ?? 1_000_000_000n) * 120n / 100n;
  console.log(`  Calling upgradeToAndCall...`);
  const upgradeTx = await proxy.upgradeToAndCall(newImpl, "0x", { gasLimit: 200_000n, gasPrice: gasPrice2 });
  await upgradeTx.wait();

  // Verify
  const afterImpl = await provider.getStorage(FACTORY_PROXY, IMPL_SLOT)
    .then(v => "0x" + v.slice(-40)).catch(() => "?");
  if (afterImpl.toLowerCase() === newImpl.toLowerCase()) {
    console.log(`  ✅ Proxy upgraded → ${afterImpl}`);
  } else {
    console.error(`  ❌ Mismatch! got ${afterImpl}, expected ${newImpl}`);
  }
}

console.log("\nDone.");
