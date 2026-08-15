/**
 * verify-hook-and-factory.mjs
 * Verifies MultiPoolsHook (3 chains) and MultiPoolsTokenFactory (3 chains)
 * on Etherscan v2 (ETH/Base) and Sourcify v2 (RBH).
 */
import { execFile }  from "node:child_process";
import { promisify } from "node:util";
import https          from "node:https";
import path           from "node:path";
import { fileURLToPath } from "node:url";

const __dir = path.dirname(fileURLToPath(import.meta.url));
const CONTRACTS_DIR = path.resolve(__dir, "..");
const execFileAsync = promisify(execFile);

const ETHERSCAN_KEY    = process.env.ETHERSCAN_API_KEY ?? "";
const COMPILER_VERSION = "v0.8.26+commit.8a97fa7a";

// ── Hook constructor args ──────────────────────────────────────────────────────
// Same on all chains except poolManager.
const HOOK_ARGS_BASE = {
  feeVault:           "0x5d8b6ad5c9ea8d3136dac5c114bfd5c2ff44cbc9",
  buybackBurner:      "0xe8e7456f17de4d805f6a6c831da93ef075560e53",
  rewardsDistributor: "0x42671f5b6dc64389f955bcb8d31a3cb24a54864",
  platform:           "0x9a49e6ce66a55f4f558eb1ed650809b10cbb0000",
  factory:            "0x61a4e6e6cecfc04f44719c15f88d1d3eea270000",
  autoLpSeeder:       "0xe3cad21cccd2fb9d4d42f464fe99599c08d03973",
};

// ABI-encode 7 address constructor args for the hook
function encodeHookArgs(poolManager) {
  const pad = (addr) => addr.toLowerCase().replace("0x", "").padStart(64, "0");
  return [
    poolManager,
    HOOK_ARGS_BASE.feeVault,
    HOOK_ARGS_BASE.buybackBurner,
    HOOK_ARGS_BASE.rewardsDistributor,
    HOOK_ARGS_BASE.platform,
    HOOK_ARGS_BASE.factory,
    HOOK_ARGS_BASE.autoLpSeeder,
  ].map(pad).join("");
}

const TARGETS = [
  // MultiPoolsHook — ETH
  {
    label:            "MultiPoolsHook ETH",
    address:          "0xa6d615099f54c03b45679838038acba03e204acc",
    contractPath:     "src/MultiPoolsHook.sol:MultiPoolsHook",
    constructorArgs:  encodeHookArgs("0x000000000004444c5dc75cb358380d2e3de08a90"),
    etherscanChainId: 1,
    sourcifyChainId:  null,
  },
  // MultiPoolsHook — Base
  {
    label:            "MultiPoolsHook Base",
    address:          "0x2c6534f323326ad0d4e224ba2bae5226f8f64acc",
    contractPath:     "src/MultiPoolsHook.sol:MultiPoolsHook",
    constructorArgs:  encodeHookArgs("0x498581ff718922c3f8e6a244956af099b2652b2b"),
    etherscanChainId: 8453,
    sourcifyChainId:  null,
  },
  // MultiPoolsHook — RBH
  {
    label:            "MultiPoolsHook RBH",
    address:          "0x9538657df861e99d8b8d9d99c8d91787038e4acc",
    contractPath:     "src/MultiPoolsHook.sol:MultiPoolsHook",
    constructorArgs:  encodeHookArgs("0x8366a39cc670b4001a1121b8f6a443a643e40951"),
    etherscanChainId: null,
    sourcifyChainId:  4663,
  },
  // MultiPoolsTokenFactory — ETH
  {
    label:            "MultiPoolsTokenFactory ETH",
    address:          "0xd47D7B2CA130e58F175A83d9B4C53E06BD425489",
    contractPath:     "src/MultiPoolsTokenFactory.sol:MultiPoolsTokenFactory",
    constructorArgs:  "",
    etherscanChainId: 1,
    sourcifyChainId:  null,
  },
  // MultiPoolsTokenFactory — Base
  {
    label:            "MultiPoolsTokenFactory Base",
    address:          "0xd47D7B2CA130e58F175A83d9B4C53E06BD425489",
    contractPath:     "src/MultiPoolsTokenFactory.sol:MultiPoolsTokenFactory",
    constructorArgs:  "",
    etherscanChainId: 8453,
    sourcifyChainId:  null,
  },
  // MultiPoolsTokenFactory — RBH
  {
    label:            "MultiPoolsTokenFactory RBH",
    address:          "0xd47D7B2CA130e58F175A83d9B4C53E06BD425489",
    contractPath:     "src/MultiPoolsTokenFactory.sol:MultiPoolsTokenFactory",
    constructorArgs:  "",
    etherscanChainId: null,
    sourcifyChainId:  4663,
  },
];

// ── Helpers ───────────────────────────────────────────────────────────────────

function sleep(ms) { return new Promise(r => setTimeout(r, ms)); }

function httpPost(urlStr, headers, body) {
  return new Promise((resolve, reject) => {
    const u = new URL(urlStr);
    const req = https.request(
      { hostname: u.hostname, path: u.pathname + u.search, method: "POST",
        headers: { ...headers, "Content-Length": Buffer.byteLength(body) } },
      (res) => { let d = ""; res.on("data", c => d += c); res.on("end", () => resolve(d)); }
    );
    req.on("error", reject);
    req.write(body); req.end();
  });
}

function httpGet(urlStr) {
  return new Promise((resolve, reject) => {
    const u = new URL(urlStr);
    const req = https.request(
      { hostname: u.hostname, path: u.pathname + u.search, method: "GET" },
      (res) => { let d = ""; res.on("data", c => d += c); res.on("end", () => resolve(d)); }
    );
    req.on("error", reject);
    req.end();
  });
}

// ── Standard JSON input via forge ─────────────────────────────────────────────

const _sjiCache = {};

async function getStdJsonInput(contractPath) {
  if (_sjiCache[contractPath]) return _sjiCache[contractPath];

  let forge = "forge";
  try {
    const { stdout } = await execFileAsync("which", ["forge"], { timeout: 5_000 });
    forge = stdout.trim();
  } catch {
    forge = `${process.env.HOME}/.foundry/bin/forge`;
  }

  const { stdout } = await execFileAsync(
    forge,
    [
      "verify-contract",
      "0x0000000000000000000000000000000000000001",
      contractPath,
      "--chain", "mainnet",
      "--compiler-version", "0.8.26",
      "--optimizer-runs", "200",
      "--via-ir",
      "--show-standard-json-input",
    ],
    { cwd: CONTRACTS_DIR, timeout: 60_000 },
  );

  _sjiCache[contractPath] = stdout;
  console.log(`  ✅ Standard JSON input generated for ${contractPath}`);
  return stdout;
}

// ── Etherscan verification ────────────────────────────────────────────────────

async function verifyEtherscan(target, sjiRaw) {
  if (!ETHERSCAN_KEY) throw new Error("ETHERSCAN_API_KEY not set");

  const params = new URLSearchParams({
    apikey:               ETHERSCAN_KEY,
    module:               "contract",
    action:               "verifysourcecode",
    contractaddress:      target.address,
    sourceCode:           sjiRaw,
    codeformat:           "solidity-standard-json-input",
    contractname:         target.contractPath,
    compilerversion:      COMPILER_VERSION,
    optimizationUsed:     "1",
    runs:                 "200",
    constructorArguments: target.constructorArgs,
  });

  const chainId = target.etherscanChainId;
  const apiUrl  = `https://api.etherscan.io/v2/api?chainid=${chainId}`;
  const resp    = JSON.parse(await httpPost(apiUrl, {
    "Content-Type": "application/x-www-form-urlencoded",
  }, params.toString()));

  if (resp.result?.toLowerCase().includes("already verified")) {
    console.log(`  ↩ Already verified on Etherscan chainId=${chainId}`);
    return;
  }
  if (resp.status !== "1") {
    throw new Error(`Etherscan submit failed: ${JSON.stringify(resp)}`);
  }

  const guid = resp.result;
  console.log(`  📤 Submitted to Etherscan (chainId=${chainId}) guid=${guid} — polling…`);

  for (let i = 1; i <= 24; i++) {
    await sleep(5_000);
    const pr  = JSON.parse(await httpGet(
      `https://api.etherscan.io/v2/api?chainid=${chainId}&module=contract&action=checkverifystatus&guid=${guid}&apikey=${ETHERSCAN_KEY}`
    ));
    const msg = (pr.result ?? "").toLowerCase();
    if (msg.includes("already verified") || msg.includes("pass - verified")) {
      console.log(`  ✅ Verified on Etherscan (chainId=${chainId})`);
      return;
    }
    if (msg.includes("fail") || msg.includes("error")) {
      throw new Error(`Etherscan verification failed: ${pr.result}`);
    }
    process.stdout.write(`.`);
  }
  throw new Error("Etherscan verification timed out");
}

// ── Sourcify verification ─────────────────────────────────────────────────────

async function verifySourcify(target, sjiRaw) {
  const chainId    = target.sourcifyChainId;
  const stdJsonInput = JSON.parse(sjiRaw);

  const body = JSON.stringify({
    stdJsonInput: {
      language: stdJsonInput.language,
      sources:  stdJsonInput.sources,
      settings: stdJsonInput.settings,
    },
    compilerVersion:    COMPILER_VERSION.replace(/^v/, ""),
    contractIdentifier: target.contractPath,
  });

  const submitResp = JSON.parse(
    await httpPost(
      `https://sourcify.dev/server/v2/verify/${chainId}/${target.address}`,
      { "Content-Type": "application/json" },
      body,
    ),
  );

  if (
    submitResp.customCode === "already_verified" ||
    (submitResp.contract?.match ?? "").includes("match")
  ) {
    console.log(`  ↩ Already verified on Sourcify (chainId=${chainId})`);
    return;
  }

  if (!submitResp.verificationId) {
    throw new Error(`Sourcify submit failed: ${JSON.stringify(submitResp).slice(0, 400)}`);
  }

  const verificationId = submitResp.verificationId;
  console.log(`  📤 Submitted to Sourcify (chainId=${chainId}) id=${verificationId} — polling…`);

  for (let i = 1; i <= 20; i++) {
    await sleep(4_000);
    const pr = JSON.parse(
      await httpGet(`https://sourcify.dev/server/v2/verify/${verificationId}`)
    );
    if (pr.isJobCompleted) {
      const match = pr.contract?.match ?? pr.contract?.runtimeMatch ?? "";
      if (match.includes("match")) {
        console.log(`  ✅ Verified on Sourcify (chainId=${chainId}) match=${match}`);
        return;
      }
      throw new Error(`Sourcify done, no match: ${JSON.stringify(pr).slice(0, 300)}`);
    }
    process.stdout.write(`.`);
  }
  throw new Error("Sourcify verification timed out");
}

// ── Main ──────────────────────────────────────────────────────────────────────

const results = [];

for (const target of TARGETS) {
  console.log(`\n── ${target.label} ──`);
  try {
    const sjiRaw = await getStdJsonInput(target.contractPath);

    if (target.etherscanChainId != null) {
      let etherscanOk = false;
      try {
        await verifyEtherscan(target, sjiRaw);
        etherscanOk = true;
      } catch (ethErr) {
        const msg = ethErr.message?.slice(0, 200) ?? String(ethErr);
        console.warn(`  ⚠ Etherscan failed (${msg}) — falling back to Sourcify partial match`);
      }
      if (!etherscanOk) {
        // Fallback: submit to Sourcify for a partial/exact match (runtime bytecode match)
        await verifySourcify({ ...target, sourcifyChainId: target.etherscanChainId }, sjiRaw);
      }
    } else if (target.sourcifyChainId != null) {
      await verifySourcify(target, sjiRaw);
    }
    results.push({ label: target.label, status: "✅ OK" });
  } catch (err) {
    const msg = err.message?.slice(0, 200) ?? String(err);
    console.error(`  ❌ FAILED: ${msg}`);
    results.push({ label: target.label, status: `❌ ${msg}` });
  }
}

console.log("\n\n═══ SUMMARY ═══");
for (const r of results) console.log(`${r.status}  ${r.label}`);
