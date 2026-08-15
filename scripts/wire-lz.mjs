/**
 * wire-lz.mjs — Set LayerZero peers between all 3 chain adapters.
 * Run once after all 3 chains are deployed.
 *
 * Adapters:
 *   ETH:  0xFbbDD7DB5526EF087e96B5D4137901AEBAA5BF24
 *   Base: 0x3F11Bc122F570E4daAf6c62F83fcEAf7234bd10D
 *   RBH:  0xBD1512E7359Cf288a2BA0E14ED08051BEf9e6765
 */
import { readFileSync } from "node:fs";
import { ethers }       from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const ALK = process.env.ALCHEMY_API_KEY;
const KEY = process.env.DEPLOYER_PRIVATE_KEY_V8;

const ETH_ADAPTER  = "0xFbbDD7DB5526EF087e96B5D4137901AEBAA5BF24";
const BASE_ADAPTER = "0x3F11Bc122F570E4daAf6c62F83fcEAf7234bd10D";
const RBH_ADAPTER  = "0xBD1512E7359Cf288a2BA0E14ED08051BEf9e6765";

const ETH_EID  = 30101;
const BASE_EID = 30184;
const RBH_EID  = 30416;

const CHAINS = [
  { name: "ETH",  rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALK}`,       chainId: 1,    adapter: ETH_ADAPTER,
    peers: [{ eid: BASE_EID, addr: BASE_ADAPTER }, { eid: RBH_EID, addr: RBH_ADAPTER }] },
  { name: "Base", rpc: `https://base-mainnet.g.alchemy.com/v2/${ALK}`,      chainId: 8453, adapter: BASE_ADAPTER,
    peers: [{ eid: ETH_EID,  addr: ETH_ADAPTER  }, { eid: RBH_EID, addr: RBH_ADAPTER }] },
  { name: "RBH",  rpc: `https://robinhood-mainnet.g.alchemy.com/v2/${ALK}`, chainId: 4663, adapter: RBH_ADAPTER,
    peers: [{ eid: ETH_EID,  addr: ETH_ADAPTER  }, { eid: BASE_EID, addr: BASE_ADAPTER }] },
];

const { abi: adpAbi } = JSON.parse(readFileSync(
  "contracts/out/MultiPoolsLZAdapter.sol/MultiPoolsLZAdapter.json", "utf8"
));

function bytes32addr(addr) {
  return ethers.zeroPadValue(addr, 32);
}

async function wireChain(cfg) {
  const provider = new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
  const wallet   = new ethers.Wallet(KEY, provider);
  const adapter  = new ethers.Contract(cfg.adapter, adpAbi, wallet);

  console.log(`\n── ${cfg.name} (${cfg.adapter}) ──`);
  for (const { eid, addr } of cfg.peers) {
    // Check if peer already set
    const current = await adapter.peers(eid).catch(() => "0x");
    const target  = bytes32addr(addr);
    if (current === target) {
      console.log(`  EID ${eid}: already set ✅`);
      continue;
    }
    console.log(`  setPeer(${eid}, ${addr})...`);
    const tx = await adapter.setPeer(eid, target, { gasLimit: 200_000n });
    await tx.wait();
    console.log(`  ✅ tx: ${tx.hash}`);
  }
}

console.log("=== Wiring LZ adapter peers ===");
// Run sequentially to avoid nonce issues if using same wallet
for (const cfg of CHAINS) {
  await wireChain(cfg);
}
console.log("\n=== All adapters wired ===");
