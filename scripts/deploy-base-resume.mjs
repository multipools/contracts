/**
 * deploy-base-resume.mjs — Resume Base deploy from nonce 8.
 * Nonces 0-6 deployed OK. Nonce 7 OOG (reverted, nonce consumed).
 * Deploy: Factory(8), KeeperProxy(9), TokenLocker(10), ArbVault(11), LZAdapter(12)
 * Then wire.
 */
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath }              from "node:url";
import { resolve, dirname }           from "node:path";
import { ethers }                     from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const __dir = dirname(fileURLToPath(import.meta.url));
const OUT   = resolve(__dir, "../../contracts/out");

const DEPLOYER_KEY = process.env.DEPLOYER_PRIVATE_KEY_V8;
const ALCHEMY_KEY  = process.env.ALCHEMY_API_KEY;
const PLATFORM     = process.env.PLATFORM_WALLET;
const KEEPER_KEY   = process.env.KEEPER_PRIVATE_KEY;

if (!DEPLOYER_KEY || !ALCHEMY_KEY || !PLATFORM || !KEEPER_KEY)
  throw new Error("Missing env vars");

const SUBMITTER = new ethers.Wallet(KEEPER_KEY).address;
const PM_BASE   = "0x498581fF718922c3f8e6A244956aF099B2652b2b";

// Nonces 0-6 already deployed (same addresses as RBH/ETH)
const PRE = {
  tokenFactory:  "0xd47D7B2CA130e58F175A83d9B4C53E06BD425489",
  feeVault:      "0x5d8B6AD5C9EA8D3136dAC5c114bFd5C2Ff44cbc9",
  rewards:       "0x042671f5B6DC64389f955bcb8D31A3Cb24A54864",
  seeder:        "0xA811d26a6ec52F1f3b636FE11D1e2c266626bb5e",
  swapHelper:    "0x02360B08Ac321Bea472d404C77033B1bfCfD7134",
  autoLpSeeder:  "0xe3caD21cccD2fB9D4D42F464Fe99599C08D03973",
  buyback:       "0xe8e7456F17De4d805F6A6C831da93eF075560E53",
};

function forgeArtifact(name) {
  return JSON.parse(readFileSync(resolve(OUT, `${name}.sol`, `${name}.json`), "utf8"));
}

async function deploy(name, wallet, ...args) {
  const { abi, bytecode: { object: bc } } = forgeArtifact(name);
  const n = await wallet.provider.getTransactionCount(wallet.address);
  console.log(`  [nonce ${n}] ${name}...`);
  const factory = new ethers.ContractFactory(abi, bc, wallet);
  const c = await factory.deploy(...args);
  console.log(`    tx: ${c.deploymentTransaction().hash}`);
  await c.waitForDeployment();
  const addr = await c.getAddress();
  console.log(`    ✅ ${addr}`);
  return { contract: c, address: addr, abi };
}

async function call(label, addr, abi, wallet, method, ...args) {
  console.log(`  ${label}...`);
  const c = new ethers.Contract(addr, abi, wallet);
  const tx = await c[method](...args);
  await tx.wait();
  console.log(`    ✅`);
}

const provider = new ethers.JsonRpcProvider(
  `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, 8453, { staticNetwork: true }
);
const wallet = new ethers.Wallet(DEPLOYER_KEY, provider);

const nonce = await provider.getTransactionCount(wallet.address);
const bal   = await provider.getBalance(wallet.address);
const predicted = ethers.getCreateAddress({ from: wallet.address, nonce: BigInt(nonce) });
console.log(`\n=== RESUME BASE from nonce ${nonce} ===`);
console.log(`Deployer: ${wallet.address} | Balance: ${ethers.formatEther(bal)} ETH`);
console.log(`Factory will be: ${predicted}`);
if (nonce !== 8) console.warn(`⚠️  Expected nonce 8, got ${nonce}`);

// nonce 8: Factory
const { address: factoryAddr, abi: factoryAbi } = await deploy(
  "MultiPoolsLaunchpadFactory", wallet,
  PM_BASE, PRE.tokenFactory, PRE.feeVault, PRE.seeder,
  PRE.autoLpSeeder, PRE.buyback, PRE.rewards, PLATFORM
);

// nonce 9: KeeperProxy
const { address: keeperAddr } = await deploy("MultiPoolsKeeperProxy", wallet, SUBMITTER);

// nonce 10: TokenLocker
const { address: lockerAddr } = await deploy("MultiPoolsTokenLocker", wallet);

// nonce 11: ArbVault
const { address: arbVaultAddr } = await deploy("ArbVault", wallet, PLATFORM);

// nonce 12: LZAdapter(factory)
const { address: adapterAddr } = await deploy("MultiPoolsLZAdapter", wallet, factoryAddr);

// Wire
console.log("\n── Wiring ──");
await call("feeVault.setFactory",  PRE.feeVault, forgeArtifact("MultiPoolsFeeVault").abi, wallet, "setFactory", factoryAddr);
await call("buyback.setFactory",   PRE.buyback,  forgeArtifact("BuybackBurner").abi,      wallet, "setFactory", factoryAddr);
await call("factory.setKeeper",    factoryAddr,  factoryAbi,                               wallet, "setKeeper",  keeperAddr);
await call("factory.setAdapter",   factoryAddr,  factoryAbi,                               wallet, "setAdapter", adapterAddr);

const result = {
  chain: "base", chainId: 8453, deployer: wallet.address,
  factory: factoryAddr, adapter: adapterAddr,
  ...PRE, keeperProxy: keeperAddr, tokenLocker: lockerAddr, arbVault: arbVaultAddr,
};
writeFileSync(resolve(__dir, "deploy-base-result.json"), JSON.stringify(result, null, 2));
console.log("\n=== BASE DONE ===");
console.log(JSON.stringify(result, null, 2));
