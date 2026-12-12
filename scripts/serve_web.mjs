#!/usr/bin/env node
// Lightweight zero-dependency local HTTP server for previewing web/dist/.
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const distDir = path.join(repoRoot, "web", "dist");
if (!fs.existsSync(path.join(distDir, "index.html"))) {
  console.error("web/dist/index.html not found. Run `node scripts/build_web.mjs` first.");
  process.exit(1);
}

let port = 4173;
const pIdx = process.argv.indexOf("--port");
if (pIdx >= 0 && process.argv[pIdx + 1]) {
  port = Number(process.argv[pIdx + 1]) || 4173;
}
let basePath = "/";
const bIdx = process.argv.indexOf("--base");
if (bIdx >= 0 && process.argv[bIdx + 1]) {
  basePath = process.argv[bIdx + 1];
  if (!basePath.startsWith("/")) basePath = "/" + basePath;
  if (!basePath.endsWith("/")) basePath = basePath + "/";
}

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".svg": "image/svg+xml; charset=utf-8",
};

const server = http.createServer((req, res) => {
  const urlPath = decodeURIComponent((req.url || "/").split("?")[0]);
  if (!urlPath.startsWith(basePath)) {
    res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
    res.end("Not Found");
    return;
  }
  const stripped = urlPath.slice(basePath.length);
  const rel = stripped === "" ? "index.html" : stripped.replace(/^\/+/, "");
  const full = path.resolve(distDir, rel);
  if (!full.startsWith(distDir) || !fs.existsSync(full) || !fs.statSync(full).isFile()) {
    res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
    res.end("Not Found");
    return;
  }
  const ext = path.extname(full).toLowerCase();
  res.writeHead(200, {
    "Content-Type": MIME[ext] || "application/octet-stream",
    "Cache-Control": "no-store",
  });
  fs.createReadStream(full).pipe(res);
});

server.listen(port, "127.0.0.1", () => {
  console.log(`PANELSAW_WEB_READY http://127.0.0.1:${port}${basePath}`);
});
