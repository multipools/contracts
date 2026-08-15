/**
 * renounce-token-ownership.mjs
 *
 * Calls factory.renounceTokenOwnership(token) for each of the 10 V2.1 tokens
 * that were launched before Phase 7 (auto-renounce) was added to the keeper.
 *
 * This makes token.owner() = address(0) permanently, removing the "Trade Restriction"
 * audit flag (configureMaxWallet becomes uncallable).
 *
 * The factory itself is NOT renounced — only the individual token ownerships.
 *
 * Usage:  node contracts/scripts/renounce-token-ownership.mjs
 */

import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const ALCHEMY_KEY  = process.env.ALCHEMY_API_KEY;
// LAUNCH_PRIVATE_KEY is set as factory.keeper on-chain (0x60D28...0000)
const KEEPER_KEY   = process.env.LAUNCH_PRIVATE_KEY;

if (!ALCHEMY_KEY) throw new Error("Missing ALCHEMY_API_KEY");
if (!KEEPER_KEY)  throw new Error("Missing LAUNCH_PRIVATE_KEY");

const FACTORY_PROXY = "0x61A4e6e6ceCfc04f44719C15F88D1d3Eea270000";

const FACTORY_ABI = [
  "function renounceTokenOwnership(address token) external",
  "function keeper() external view returns (address)",
];

const TOKEN_ABI = [
  "function owner() external view returns (address)",
];

const CHAINS = [
  { name: "ETH",  chainId: 1,    rpc: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}` },
  { name: "Base", chainId: 8453, rpc: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_KEY}` },
  { name: "RBH",  chainId: 4663, rpc: "https://rpc.mainnet.chain.robinhood.com" },
];

// 10 V2.1 tokens launched before Phase 7 — all with creator 0xd82e...
const TOKENS = [
  { address: "0xc3f73c78af2cfdc4fba1c8346ee4d9fc436e6466", symbol: "WEIDE"     },
  { address: "0xdcdaf5a643cd58345900362fd90b31cf174ff2a0", symbol: "MORE"      },
  { address: "0x0cbab2a46753947006ebc0bda57814526fbdbd73", symbol: "ENDS"      },
  { address: "0x39ede40a8b26962ac0b8a9ef403afd0ca0d4175b", symbol: "END"       },
  { address: "0x99dca250e8e4ec6052c46f0d0b0f6065c35b4d1a", symbol: "HOOKED"    },
  { address: "0xdd64721ef523dbab6904f1de6be8e0a4a8600a8a", symbol: "HOOKF"     },
  { address: "0xfc9ed77ac316894c8fa9a3a7bbee0c59c55ecbe3", symbol: "MONEYBUTT" },
  { address: "0x621f609ff76e24067e4e4be9b70a07c5b81ac8a4", symbol: "BUTTFROG"  },
  { address: "0x6d64388ac4b03f8365d41bea12447d40a709b8d3", symbol: "RHOOK"     },
  { address: "0xa72461d8289bff1cf8c4bbb6c0cf96ae6e88fdf0", symbol: "BBHOOK"    },
];

async function renounceOnChain(cfg) {
  console.log(`\n── ${cfg.name} (chainId ${cfg.chainId}) ──`);
  const provider = new ethers.JsonRpcProvider(cfg.rpc, cfg.chainId, { staticNetwork: true });
  const keeper   = new ethers.Wallet(KEEPER_KEY, provider);
  const factory  = new ethers.Contract(FACTORY_PROXY, FACTORY_ABI, keeper);

  const keeperAddr = await factory.keeper().catch(() => "?");
  console.log(`  keeper on-chain: ${keeperAddr}`);
  console.log(`  our wallet:      ${keeper.address}`);

  for (const token of TOKENS) {
    const tokenContract = new ethers.Contract(token.address, TOKEN_ABI, provider);
    const currentOwner  = await tokenContract.owner().catch(() => "?");

    if (currentOwner === ethers.ZeroAddress) {
      console.log(`  ✅ ${token.symbol} already renounced`);
      continue;
    }

    if (currentOwner.toLowerCase() !== FACTORY_PROXY.toLowerCase()) {
      console.log(`  ⚠️  ${token.symbol} owner is ${currentOwner} (not factory) — skipping`);
      continue;
    }

    try {
      // Re-fetch gas price per tx so base fee changes don't cause failures
      const feeData  = await provider.getFeeData();
      const gasPrice = (feeData.gasPrice ?? 1_000_000_000n) * 120n / 100n; // +20% buffer

      const tx = await factory.renounceTokenOwnership(token.address, {
        gasLimit: 80_000n,
        gasPrice,
      });
      console.log(`  📤 ${token.symbol} tx: ${tx.hash}`);
      await tx.wait();
      const newOwner = await tokenContract.owner().catch(() => "?");
      console.log(`  ✅ ${token.symbol} owner now: ${newOwner}`);
    } catch (err) {
      console.error(`  ❌ ${token.symbol} error: ${err.message}`);
    }

    await new Promise(r => setTimeout(r, 500));
  }
}

for (const cfg of CHAINS) {
  await renounceOnChain(cfg);
}

console.log("\n✅ Done. All tokens processed on all chains.");
