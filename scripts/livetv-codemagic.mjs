// Fork-only. Builds the unsigned Live TV IPA on Codemagic, the by-hand
// backup for when GitHub keeps having no xcode-27 runner free. Never used by the
// nightly builds (250 free minutes a month). The build itself is
// `codemagic.yaml` on the `codemagic` branch.
//
//   node scripts/livetv-codemagic.mjs --ref <commit> --version 2.11.0 --out ipa
//   node scripts/livetv-codemagic.mjs --build <id> --out ipa     (follow a build already started)
//
// The API token comes from CODEMAGIC_API_TOKEN and is never printed.
import { mkdirSync, createWriteStream, statSync } from "node:fs";
import { join } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { setTimeout as sleep } from "node:timers/promises";

const APP = "6b354fd9e98549cee1a43644";
const API = "https://codemagic.io/api/v3";
const IPA = "SiloTV-LiveTV-unsigned.ipa";
const ENDED = ["finished", "failed", "canceled", "timeout", "skipped"];
// Longer than the build's own 90-minute limit, to allow for a queue.
const GIVE_UP_AFTER_MS = 110 * 60 * 1000;

const args = Object.fromEntries(
  process.argv.slice(2).join(" ").split("--").filter(Boolean).map((a) => a.trim().split(/\s+/, 2)),
);
const token = (process.env.CODEMAGIC_API_TOKEN || "").trim();
const fail = (message) => {
  console.log(`::error::${message}`);
  process.exit(1);
};
if (!token) fail("CODEMAGIC_API_TOKEN is not set, so Codemagic can't be used as the backup.");
if (!args.build && !args.ref) fail("--ref or --build is needed.");

const call = (path, options = {}) =>
  fetch(API + path, {
    ...options,
    headers: { "x-auth-token": token, "content-type": "application/json" },
    signal: AbortSignal.timeout(30_000),
  });

let build = args.build;
if (!build) {
  // Not retried: a second request could start a second build and use the
  // free minutes twice.
  const response = await call(`/apps/${APP}/builds`, {
    method: "POST",
    body: JSON.stringify({
      workflow_id: "livetv-ipa",
      branch: "codemagic",
      inputs: { ref: args.ref, livetv_version: args.version || "dev" },
    }),
  });
  if (!response.ok) {
    fail(`Codemagic didn't start the build (HTTP ${response.status}): ${(await response.text()).slice(0, 300)}`);
  }
  build = (await response.json()).data.id;
  console.log(`Codemagic build ${build} started for ${args.ref}`);

  // Stopped by hand: stop the build too, it uses free minutes.
  for (const signal of ["SIGINT", "SIGTERM"]) {
    process.on(signal, async () => {
      await call(`/builds/${build}/cancel`, { method: "POST" }).catch(() => {});
      process.exit(1);
    });
  }
}

const started = Date.now();
let status = "";
let data;
while (!ENDED.includes(status)) {
  if (Date.now() - started > GIVE_UP_AFTER_MS) {
    if (!args.build) await call(`/builds/${build}/cancel`, { method: "POST" }).catch(() => {});
    fail("Codemagic took too long; the build was stopped.");
  }
  try {
    const response = await call(`/builds/${build}`);
    if (response.status === 401 || response.status === 403) fail("Codemagic refused the API token.");
    if (response.ok) {
      data = (await response.json()).data;
      if (data.status !== status) console.log(`${new Date().toISOString().slice(11, 16)} ${data.status}`);
      status = data.status;
    }
  } catch (error) {
    console.log(`Couldn't read the build's status (${error.name}); trying again.`);
  }
  if (!ENDED.includes(status)) await sleep(30_000);
}

const out = args.out || "ipa";
mkdirSync(out, { recursive: true });
for (const artifact of data.artifacts) {
  if (!/\.(ipa|zip|log)$/.test(artifact.name)) continue;
  const path = join(out, artifact.name.replace(/[^\w.-]/g, "_"));
  // The link is signed; the token isn't sent with it.
  const response = await fetch(artifact.short_lived_download_url);
  if (!response.ok) fail(`Couldn't download ${artifact.name} (HTTP ${response.status}).`);
  await pipeline(Readable.fromWeb(response.body), createWriteStream(path));
  const size = statSync(path).size;
  if (size !== artifact.size_in_bytes) fail(`${artifact.name} is ${size} bytes, expected ${artifact.size_in_bytes}.`);
  console.log(`${artifact.name}: ${size} bytes`);
}
if (status !== "finished") fail(`The Codemagic build ended as "${status}". ${data.failure_message || ""}`);
if (!data.artifacts.some((a) => a.name === IPA)) fail(`The Codemagic build has no ${IPA}.`);
