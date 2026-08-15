/**
 * Mine a wallet where MultiPoolsExecutor deployed at nonce 0 ends in "0000".
 * Uses ethers v6 from the monorepo root node_modules.
 *
 * Run: node contracts/scripts/mine-executor-wallet.mjs
 * Output: private key + executor address (paste both into Secrets + DvnConfigLib)
 */

import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const TARGET = "0000";
let attempts = 0;
const start = Date.now();

console.log("Mining wallet where executor address (nonce 0) ends in", TARGET, "...");

while (true) {
  const wallet = ethers.Wallet.createRandom();
  const addr   = ethers.getCreateAddress({ from: wallet.address, nonce: 0 });

  if (addr.toLowerCase().endsWith(TARGET)) {
    const elapsed = ((Date.now() - start) / 1000).toFixed(1);
    console.log("\n✅ FOUND after", attempts, "attempts in", elapsed, "s");
    console.log("Private key:      ", wallet.privateKey);
    console.log("Wallet address:   ", wallet.address);
    console.log("Executor address: ", addr);
    console.log("\nAdd to Replit Secrets:");
    console.log("  DEPLOYER_PRIVATE_KEY_EXEC =", wallet.privateKey);
    console.log("\nPaste executor address into contracts/src/DvnConfigLib.sol:");
    console.log("  address constant MULTIPOOLS_EXECUTOR =", addr + ";");
    process.exit(0);
  }
  attempts++;

  if (attempts % 100_000 === 0) {
    process.stdout.write(`\r  ${attempts.toLocaleString()} wallets checked... (${((Date.now()-start)/1000).toFixed(0)}s)`);
  }
}
