import { HardhatUserConfig } from "hardhat/config";
import "@nomicfoundation/hardhat-ethers";
import "@nomicfoundation/hardhat-chai-matchers";
import "@nomicfoundation/hardhat-verify";

/**
 * Hardhat config for MultiPools E2E tests.
 *
 * We do NOT re-compile contracts with Hardhat; instead the test helpers
 * load ABI + bytecode directly from Foundry's `out/` directory so there
 * is no duplicate compiler setup or remapping conflict.
 *
 * Mainnet networks all use Alchemy Premium as primary RPC.
 * Robinhood Chain (4663) endpoint: robinhood-mainnet.g.alchemy.com
 * Hyperlane domain ID 4663 is officially managed by Abacus Works.
 */

const ALCHEMY_API_KEY    = process.env.ALCHEMY_API_KEY    ?? "";
// DeployV4.ts uses DEPLOYER_PRIVATE_KEY_V4; other scripts use DEPLOYER_PRIVATE_KEY.
// When DEPLOYER_PRIVATE_KEY_V4 is set it takes precedence for V4 deployments.
const DEPLOYER_PRIVATE_KEY =
  process.env.DEPLOYER_PRIVATE_KEY_V4 ??
  process.env.DEPLOYER_PRIVATE_KEY ??
  "0x0000000000000000000000000000000000000000000000000000000000000001";
const ETHERSCAN_API_KEY  = process.env.ETHERSCAN_API_KEY  ?? "";
const BASESCAN_API_KEY   = process.env.BASESCAN_API_KEY   ?? "";

const config: HardhatUserConfig = {
  // Solidity compiler is still needed by Hardhat even when no sources are compiled
  solidity: "0.8.26",
  paths: {
    sources: "./src_hardhat_placeholder", // intentionally non-existent — tests load Foundry out/ directly
    tests:   "./test/e2e/hardhat",
    cache:   "./cache-hardhat",
    artifacts: "./artifacts-hardhat",
  },
  networks: {
    // ── Local / test ────────────────────────────────────────────────────────
    hardhat: {
      // Use chainId 1 (Ethereum mainnet) so MultiPoolsLaunchpadFactoryV2._remoteEids()
      // returns valid EIDs instead of reverting with "unsupported chain".
      // V1 tests are unaffected (V1 factory has no chain-ID check).
      chainId: 1,
      mining: { auto: true, interval: 0 },
    },

    // ── Mainnet — Alchemy Premium (primary) ─────────────────────────────────
    ethereum: {
      chainId: 1,
      url: `https://eth-mainnet.g.alchemy.com/v2/${ALCHEMY_API_KEY}`,
      accounts: [DEPLOYER_PRIVATE_KEY],
    },
    base: {
      chainId: 8453,
      url: `https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_API_KEY}`,
      accounts: [DEPLOYER_PRIVATE_KEY],
    },

    // ── Robinhood Chain — Alchemy Premium ───────────────────────────────────
    robinhood: {
      chainId: 4663,
      url: `https://robinhood-mainnet.g.alchemy.com/v2/${ALCHEMY_API_KEY}`,
      accounts: [DEPLOYER_PRIVATE_KEY],
    },
  },
  mocha: { timeout: 120_000 },

  // ── Contract verification ────────────────────────────────────────────────
  // Run: npx hardhat verify --network <network> <address> <constructor args...>
  etherscan: {
    apiKey: {
      mainnet:  ETHERSCAN_API_KEY,
      base:     BASESCAN_API_KEY,
      robinhood: "any", // Blockscout accepts any non-empty string
    },
    customChains: [
      {
        network: "robinhood",
        chainId: 4663,
        urls: {
          apiURL:      "https://robinhoodchain.blockscout.com/api",
          browserURL:  "https://robinhoodchain.blockscout.com",
        },
      },
    ],
  },

  sourcify: {
    enabled: true, // automatic fallback for chains not on Etherscan
  },
};

export default config;
