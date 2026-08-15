/**
 * Deploy MultiPoolsExecutor to ETH, Base, and RBH using ethers v6.
 * Bypasses forge networking issues in Replit environment.
 *
 * Run: node contracts/scripts/deploy-executor.mjs
 */
import { readFileSync } from "node:fs";
import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const ALCHEMY_KEY = process.env.ALCHEMY_API_KEY;
const PRIVATE_KEY = process.env.DEPLOYER_PRIVATE_KEY_EXEC;

if (!ALCHEMY_KEY) throw new Error("Missing ALCHEMY_API_KEY");
if (!PRIVATE_KEY) throw new Error("Missing DEPLOYER_PRIVATE_KEY_EXEC");

const artifact = JSON.parse(
  readFileSync(new URL("../../contracts/out/MultiPoolsExecutor.sol/MultiPoolsExecutor.json", import.meta.url))
);
const bytecode = artifact.bytecode.object;

const CHAINS = [
  { name: "ETH",  rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`,        chainId: 1    },
  { name: "Base", rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`,        chainId: 8453 },
  { name: "RBH",  rpc: `https://robinhood-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`,   chainId: 4663 },
];

async function deployToChain({ name, rpc, chainId }) {
  console.log(`\n[${name}] Connecting...`);
  const provider = new ethers.JsonRpcProvider(rpc, chainId, { staticNetwork: true });
  const wallet   = new ethers.Wallet(PRIVATE_KEY, provider);

  const nonce   = await provider.getTransactionCount(wallet.address);
  const balance = await provider.getBalance(wallet.address);
  const feeData = await provider.getFeeData();

  console.log(`[${name}] Wallet: ${wallet.address}`);
  console.log(`[${name}] Balance: ${ethers.formatEther(balance)} ETH`);
  console.log(`[${name}] Nonce: ${nonce}`);
  console.log(`[${name}] Gas price: ${ethers.formatUnits(feeData.gasPrice ?? 0n, "gwei")} gwei`);

  if (nonce !== 0) {
    console.log(`[${name}] ⚠️  Nonce is ${nonce}, not 0 — address may differ from expected!`);
  }

  const factory = new ethers.ContractFactory([], bytecode, wallet);
  console.log(`[${name}] Deploying...`);

  const contract = await factory.deploy({ gasLimit: 500_000n });
  console.log(`[${name}] Tx hash: ${contract.deploymentTransaction().hash}`);

  await contract.waitForDeployment();
  const address = await contract.getAddress();
  console.log(`[${name}] ✅ DEPLOYED: ${address}`);
  return { name, address };
}

// Deploy to all 3 chains in parallel
const results = await Promise.allSettled(CHAINS.map(deployToChain));

console.log("\n=== DEPLOY RESULTS ===");
for (const r of results) {
  if (r.status === "fulfilled") {
    console.log(`✅ ${r.value.name}: ${r.value.address}`);
  } else {
    console.log(`❌ ${r.reason?.shortMessage ?? r.reason?.message ?? r.reason}`);
  }
}
