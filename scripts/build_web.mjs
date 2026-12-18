#!/usr/bin/env node
// Assemble static browser bundle in web/dist/ from web/, examples/, and compiled MoonBit Wasm.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const wasmSrc = path.join(repoRoot, "_build", "wasm", "release", "build", "web_bridge", "web_bridge.wasm");
if (!fs.existsSync(wasmSrc)) {
  console.error("Missing web_bridge.wasm. Run `moon build --target wasm --release` first.");
  process.exit(1);
}

const distDir = path.join(repoRoot, "web", "dist");
const assetsDir = path.join(distDir, "assets");
const examplesDist = path.join(distDir, "examples");

fs.rmSync(distDir, { recursive: true, force: true });
fs.mkdirSync(assetsDir, { recursive: true });
fs.mkdirSync(examplesDist, { recursive: true });

for (const name of ["index.html", "styles.css", "engine.js", "app.js", "diagnostics.js"]) {
  fs.copyFileSync(path.join(repoRoot, "web", name), path.join(distDir, name));
}

const wasmDest = path.join(assetsDir, "web_bridge.wasm");
fs.copyFileSync(wasmSrc, wasmDest);

const exSrcDir = path.join(repoRoot, "examples");
let exCount = 0;
for (const f of fs.readdirSync(exSrcDir)) {
  if (f.endsWith(".json")) {
    fs.copyFileSync(path.join(exSrcDir, f), path.join(examplesDist, f));
    exCount += 1;
  }
}

const wasmSize = fs.statSync(wasmDest).size;
console.log(`WEB_BUILD_OK dist=web/dist wasm_bytes=${wasmSize} examples=${exCount}`);
