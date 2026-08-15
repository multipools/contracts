/**
 * deploy-eth-resume.mjs — Resume ETH deploy from nonce 7.
 * Nonces 0-6 already deployed (same addresses as RBH result).
 * Deploys: Factory(7→0x1464...0000), KeeperProxy(8), Locker(9), ArbVault(10), LZAdapter(11)
 * Then wires: setFactory + setKeeper (setPeer done separately after all 3 chains)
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
const PM_ETH    = "0x000000000004444c5dc75cB358380D2e3dE08A90";

// Already deployed (nonces 0-6, same across all chains)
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
  const p = resolve(OUT, `${name}.sol`, `${name}.json`);
  return JSON.parse(readFileSync(p, "utf8"));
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
  `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}`, 1, { staticNetwork: true }
);
const wallet = new ethers.Wallet(DEPLOYER_KEY, provider);

const nonce = await provider.getTransactionCount(wallet.address);
const bal   = await provider.getBalance(wallet.address);
console.log(`\n=== RESUME ETH from nonce ${nonce} ===`);
console.log(`Deployer: ${wallet.address} | Balance: ${ethers.formatEther(bal)} ETH`);
if (nonce !== 7) console.warn(`⚠️  Expected nonce 7, got ${nonce}`);

// nonce 7: LaunchpadFactory (now ≤24KB, should deploy fine)
const { address: factoryAddr, abi: factoryAbi } = await deploy(
  "MultiPoolsLaunchpadFactory", wallet,
  PM_ETH, PRE.tokenFactory, PRE.feeVault, PRE.seeder,
  PRE.autoLpSeeder, PRE.buyback, PRE.rewards, PLATFORM
);

// nonce 8: KeeperProxy
const { address: keeperAddr } = await deploy("MultiPoolsKeeperProxy", wallet, SUBMITTER);

// nonce 9: TokenLocker
const { address: lockerAddr } = await deploy("MultiPoolsTokenLocker", wallet);

// nonce 10: ArbVault
const { address: arbVaultAddr } = await deploy("ArbVault", wallet, PLATFORM);

// nonce 11: LZAdapter(factory)
const { address: adapterAddr, abi: adapterAbi } = await deploy(
  "MultiPoolsLZAdapter", wallet, factoryAddr
);

// Wire
console.log("\n── Wiring ──");
await call("feeVault.setFactory",  PRE.feeVault, forgeArtifact("MultiPoolsFeeVault").abi, wallet, "setFactory", factoryAddr);
await call("buyback.setFactory",   PRE.buyback,  forgeArtifact("BuybackBurner").abi,      wallet, "setFactory", factoryAddr);
await call("factory.setKeeper",    factoryAddr,  factoryAbi,                               wallet, "setKeeper",  keeperAddr);
await call("factory.setAdapter",   factoryAddr,  factoryAbi,                               wallet, "setAdapter", adapterAddr);

const result = {
  chain: "eth", chainId: 1, deployer: wallet.address,
  factory: factoryAddr, adapter: adapterAddr,
  ...PRE, keeperProxy: keeperAddr, tokenLocker: lockerAddr, arbVault: arbVaultAddr,
};
writeFileSync(resolve(__dir, "deploy-eth-result.json"), JSON.stringify(result, null, 2));
console.log("\n=== ETH DONE ===");
console.log(JSON.stringify(result, null, 2));
