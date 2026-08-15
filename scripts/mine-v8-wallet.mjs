/**
 * Mine a wallet where the factory contract (deployed at nonce 7) ends in "0000".
 * CREATE address = keccak256(rlp([wallet, nonce]))[12:]
 *
 * RLP encoding of [address, 7]:
 *   list payload = 21 (address) + 1 (nonce=7) = 22 bytes
 *   0xd6 | 0x94 | address[20] | 0x07
 *
 * Run: node contracts/scripts/mine-v8-wallet.mjs
 */

import { createHash, randomBytes } from "node:crypto";

// secp256k1 point multiply — we need address from private key
// Use noble/secp256k1 if available, else use ethers
import { ethers } from "../../node_modules/.pnpm/ethers@6.17.0/node_modules/ethers/dist/ethers.js";

const TARGET  = "0000";
const FACTORY_NONCE = 7n;

// Pre-build RLP suffix for nonce 7 (constant):  0x07
// Full RLP = 0xd6 | 0x94 | addr[20] | 0x07
const PREFIX = Buffer.from([0xd6, 0x94]);   // list(22) + addr-tag(20)
const SUFFIX = Buffer.from([0x07]);          // nonce=7

function factoryAddress(walletAddr) {
  // strip 0x, decode 20 bytes
  const addrBuf = Buffer.from(walletAddr.slice(2), "hex");
  const rlp = Buffer.concat([PREFIX, addrBuf, SUFFIX]);
  const hash = createHash("sha3-256");
  // keccak256 — node:crypto uses "sha3-256" label but it's actually SHA3, not Keccak
  // Must use ethers for real keccak256
  return "0x" + ethers.keccak256(rlp).slice(-8); // last 4 bytes = 8 hex chars
}

function factoryAddressFull(walletAddr) {
  const addrBuf = Buffer.from(walletAddr.slice(2), "hex");
  const rlp = Buffer.concat([PREFIX, addrBuf, SUFFIX]);
  const hash = ethers.keccak256(rlp);
  return "0x" + hash.slice(26); // last 20 bytes
}

const TARGET_LOWER = TARGET.toLowerCase();
let attempts = 0;
const start = Date.now();

console.log(`Mining wallet where factory (nonce ${FACTORY_NONCE}) ends in ${TARGET}...`);

while (true) {
  const wallet = ethers.Wallet.createRandom();
  const suffix = factoryAddress(wallet.address);

  if (suffix.toLowerCase().endsWith(TARGET_LOWER)) {
    const factory = factoryAddressFull(wallet.address);
    const elapsed = ((Date.now() - start) / 1000).toFixed(1);
    console.log(`\n✅ FOUND after ${attempts.toLocaleString()} attempts in ${elapsed}s`);
    console.log("Private key:      ", wallet.privateKey);
    console.log("Wallet address:   ", wallet.address);
    console.log("Factory address:  ", factory, "(at nonce 7)");
    console.log("\nAdd to Replit Secrets:");
    console.log("  DEPLOYER_PRIVATE_KEY_V8 =", wallet.privateKey);
    console.log("  DEPLOYER_V8_ADDRESS     =", wallet.address);
    console.log("\nFactory address (nonce 7):", factory);
    process.exit(0);
  }
  attempts++;

  if (attempts % 50_000 === 0) {
    process.stdout.write(`\r  ${attempts.toLocaleString()} checked... (${((Date.now()-start)/1000).toFixed(0)}s)`);
  }
}
