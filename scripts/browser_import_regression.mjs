#!/usr/bin/env node
// Phase 6B.2.2 real-browser regression for import result reuse, request ordering,
// failure isolation, stale-cache prevention, and full engine-output equivalence.
// It does not modify the engine or any core planning/validation logic.
import assert from "node:assert/strict";
import { checkCompareSources } from "./browser_compare_source_checks.mjs";
import { checkImportOrder, checkMissingExamples } from "./browser_import_order_checks.mjs";
import { checkPartIds } from "./browser_part_id_checks.mjs";
import { checkAbortViews } from "./browser_abort_checks.mjs";
import fs from "node:fs";
import http from "node:http";
import { resolveStaticFile } from "./static_file.mjs";
import { findBrowser } from "./browser_path.mjs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const distDir = path.join(repoRoot, "web", "dist");
if (!fs.existsSync(path.join(distDir, "assets", "web_bridge.wasm"))) {
  console.error("Missing web/dist/assets/web_bridge.wasm. Run `moon build --target wasm --release && node scripts/build_web.mjs` first.");
  process.exit(1);
}
const examples = {
  single: fs.readFileSync(path.join(repoRoot, "examples", "case_a_3stage_order.json"), "utf8"),
  multi: fs.readFileSync(path.join(repoRoot, "examples", "case_c_compare_order.json"), "utf8"),
  multi2: fs.readFileSync(path.join(repoRoot, "examples", "case_e_cross_batch_compare.json"), "utf8"),
  cross: fs.readFileSync(path.join(repoRoot, "examples", "case_e_cross_batch_compare.json"), "utf8"),
};
const MIME = { ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".json": "application/json; charset=utf-8", ".wasm": "application/wasm", ".svg": "image/svg+xml; charset=utf-8" };
const mount = "/panelsaw/";
function startServer() {
  return new Promise((resolve) => {
    const server = http.createServer((req, res) => {
      const full = resolveStaticFile(distDir, req.url, mount);
      if (!full) { res.writeHead(404); res.end("Not Found"); return; }
      res.writeHead(200, { "Content-Type": MIME[path.extname(full).toLowerCase()] || "application/octet-stream" });
      fs.createReadStream(full).pipe(res);
    });
    server.listen(0, "127.0.0.1", () => resolve({ server, port: server.address().port }));
  });
}
async function waitJson(url, timeoutMs = 20000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    try { const r = await fetch(url, { signal: AbortSignal.timeout(3000) }); if (r.ok) return await r.json(); } catch (_) {}
    await new Promise((r) => setTimeout(r, 150));
  }
  throw new Error(`Timed out waiting for ${url}`);
}
class Cdp {
  constructor(ws) { this.ws = ws; this.nextId = 1; this.pending = new Map(); this.exceptions = []; this.consoleErrors = []; ws.addEventListener("message", (e) => { const m = JSON.parse(e.data); if (m.id && this.pending.has(m.id)) { const p = this.pending.get(m.id); this.pending.delete(m.id); m.error ? p.reject(new Error(m.error.message)) : p.resolve(m.result); } else if (m.method === "Runtime.exceptionThrown") this.exceptions.push(m.params.exceptionDetails?.text || "exception"); else if (m.method === "Runtime.consoleAPICalled" && m.params.type === "error") this.consoleErrors.push((m.params.args || []).map((a) => a.value ?? a.description).join(" ")); }); }
  send(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = this.nextId++;
      const timer = setTimeout(() => { this.pending.delete(id); reject(new Error("CDP request timed out: " + method)); }, 30000);
      this.pending.set(id, { resolve: value => { clearTimeout(timer); resolve(value); }, reject: error => { clearTimeout(timer); reject(error); } });
      try { this.ws.send(JSON.stringify({ id, method, params })); } catch (error) { clearTimeout(timer); this.pending.delete(id); reject(error); }
    });
  }
  async ev(expr) { const r = await this.send("Runtime.evaluate", { expression: expr, awaitPromise: true, returnByValue: true }); if (r.exceptionDetails) throw new Error("Eval exception: " + r.exceptionDetails.text + " " + (r.exceptionDetails.exception?.description || "")); return r.result?.value; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const browserBin = findBrowser();
const { server, port } = await startServer();
const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-import-regression-"));
const debugPort = 9222 + Math.floor(Math.random() * 500);
const proc = spawn(browserBin, ["--headless=new", "--disable-gpu", "--disable-background-networking", "--no-first-run", "--no-default-browser-check", `--remote-debugging-port=${debugPort}`, `--user-data-dir=${userDataDir}`, "--window-size=1366,900", "about:blank"], { stdio: "ignore" });
let cdp;
let passed = 0;
const records = [];
function check(name, fn) {
  return Promise.resolve().then(fn).then((rec) => { passed += 1; console.log(`BROWSER_IMPORT_PASS [${passed}] ${name}`); if (rec) records.push({ name, ...rec }); });
}
const baseUrl = `http://127.0.0.1:${port}${mount}`;
async function fresh() {
  await cdp.send("Page.navigate", { url: `${baseUrl}?t=${Date.now()}-${Math.random()}` });
  for (let i = 0; i < 200; i += 1) {
    const s = await cdp.ev(`({ ready: document.readyState, backend: window.__PANELSAW_DEBUG__?.backend || "", valid: document.getElementById("valid-badge")?.textContent || "" })`);
    if (s.ready === "complete" && s.backend && s.valid.includes("PASS")) break;
    await sleep(100);
  }
  await cdp.ev(`(async () => {
    const { PanelSawWasmEngine } = await import("./engine.js");
    window.__importTestCalls = [];
    if (!window.__importTestWrapped) {
      const orig = PanelSawWasmEngine.prototype.callJson;
      PanelSawWasmEngine.prototype.callJson = function (op, payload) {
        const t0 = performance.now();
        const r = orig.call(this, op, payload);
        window.__importTestCalls.push({ op, ms: performance.now() - t0, ok: !!(r && r.ok) });
        return r;
      };
      window.__importTestWrapped = true;
    }
    window.__importTestFullHash = async () => {
      const lr = window.__PANELSAW_DEBUG__?.lastResult;
      if (!lr) return null;
      const s = JSON.stringify(lr);
      const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
      return { sha256: [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join(""), chars: s.length };
    };
    window.__importTestSnapshot = () => ({
      calls: window.__importTestCalls.slice(),
      mode: window.__PANELSAW_DEBUG__?.mode || null,
      title: document.getElementById("canvas-title")?.textContent || "",
      valid: document.getElementById("valid-badge")?.textContent || "",
      error: (document.getElementById("global-error")?.textContent || "").slice(0, 400),
      kind: window.__PANELSAW_DEBUG__?.lastResult?.comparison?.kind || null,
      strategy: window.__PANELSAW_DEBUG__?.lastResult?.comparison?.best_strategy_id || null,
      debugCallCount: window.__PANELSAW_DEBUG__?.callCount ?? null,
    });
  })()`);
  await cdp.ev("window.__importTestCalls = []");
}
async function snapshot() { return cdp.ev("window.__importTestSnapshot()"); }
async function hash() { return cdp.ev("window.__importTestFullHash()"); }
async function resetCalls() { await cdp.ev("window.__importTestCalls = []"); }
async function uploadText(text, name = "order.json") {
  await cdp.ev(`(() => {
    const dt = new DataTransfer();
    dt.items.add(new File([${JSON.stringify(text)}], ${JSON.stringify(name)}, { type: "application/json" }));
    const inp = document.getElementById("file-import-json");
    inp.files = dt.files;
    inp.dispatchEvent(new Event("change", { bubbles: true }));
  })()`);
  await sleep(220);
}
async function uploadRawBytes(bytes, name = "bad.json") {
  await cdp.ev(`(() => {
    const dt = new DataTransfer();
    dt.items.add(new File([new Uint8Array(${JSON.stringify(bytes)})], ${JSON.stringify(name)}, { type: "application/json" }));
    const inp = document.getElementById("file-import-json");
    inp.files = dt.files;
    inp.dispatchEvent(new Event("change", { bubbles: true }));
  })()`);
  await sleep(220);
}
async function uploadTwo(text1, text2) {
  await cdp.ev(`(() => {
    const fire = (text, name) => {
      const dt = new DataTransfer();
      dt.items.add(new File([text], name, { type: "application/json" }));
      const inp = document.getElementById("file-import-json");
      inp.files = dt.files;
      inp.dispatchEvent(new Event("change", { bubbles: true }));
    };
    fire(${JSON.stringify(text1)}, "first.json");
    fire(${JSON.stringify(text2)}, "second.json");
  })()`);
  await sleep(900);
}
async function setSelect(selector, value) {
  await cdp.ev(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) throw new Error("missing " + ${JSON.stringify(selector)});
    el.value = ${JSON.stringify(value)};
    el.dispatchEvent(new Event("change", { bubbles: true }));
  })()`);
  await sleep(180);
}
async function click(selector) {
  await cdp.ev(`(() => { const el = document.querySelector(${JSON.stringify(selector)}); if (!el) throw new Error("missing " + ${JSON.stringify(selector)}); el.click(); })()`);
  await sleep(160);
}
try {
  const targets = await waitJson(`http://127.0.0.1:${debugPort}/json/list`);
  const target = targets.find((t) => t.type === "page" && t.webSocketDebuggerUrl);
  assert.ok(target, "No CDP page target");
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((res, rej) => {
    const timer = setTimeout(() => { ws.close(); rej(new Error("CDP connection timed out")); }, 15000);
    ws.addEventListener("open", () => { clearTimeout(timer); res(); }, { once: true });
    ws.addEventListener("error", error => { clearTimeout(timer); rej(error); }, { once: true });
  });
  cdp = new Cdp(ws);
  ws.addEventListener("close", () => {
    for (const pending of cdp.pending.values()) pending.reject(new Error("CDP disconnected"));
    cdp.pending.clear();
  });
  await cdp.send("Page.enable");
  await cdp.send("Runtime.enable");
  await cdp.send("Emulation.setDeviceMetricsOverride", { width: 1366, height: 900, deviceScaleFactor: 1, mobile: false });

  await check("missing examples leave local planning available and disable unavailable presets", () =>
    checkMissingExamples({ cdp, baseUrl, examples, sleep, uploadText }));

  await check("replanning never silently replaces an unsupported imported stage limit", async () => {
    await fresh();
    const order = JSON.parse(examples.single);
    order.parts.length = 1;
    order.rules.max_stages = 1;
    await uploadText(JSON.stringify(order));
    const state = () => cdp.ev(`(() => {
      const plan = window.__PANELSAW_DEBUG__.lastResult.plan.plan;
      return [document.getElementById("in-stages").value, plan.rules.max_stages,
        plan.status, document.getElementById("valid-badge").textContent.includes("PASS")];
    })()`);
    const imported = await state();
    await resetCalls();
    await click("#btn-run-single");
    const rerun = await state();
    const calls = (await snapshot()).calls.length;
    await setSelect("#in-stages", "2");
    const corrected = await state();
    assert.deepEqual([imported, rerun, corrected], [
      ["1", 1, "invalid_input", false],
      ["1", 1, "invalid_input", false],
      ["2", 2, "complete", true],
    ]);
    assert.equal(calls, 0);
  });

  await check("unchanged forms retain stage, trim, kerf and rotation constraints", async () => {
    await fresh();
    const order = JSON.parse(examples.single);
    order.parts = [{ id: "R", width: 576, height: 988, allow_rotate: true }];
    for (const stages of [2, 3]) {
      order.rules = { max_stages: stages, kerf: 5, trim_left: 5, trim_right: 7, trim_top: 11, trim_bottom: 13 };
      await uploadText(JSON.stringify(order));
      const before = await hash();
      await resetCalls();
      await click("#btn-run-single");
      assert.deepEqual((await snapshot()).calls.map(c => c.op), [1]);
      assert.deepEqual(await hash(), before);
      const plan = await cdp.ev("window.__PANELSAW_DEBUG__.lastResult.plan.plan");
      assert.deepEqual(plan.rules, order.rules);
      assert.equal(plan.tree.nodes[0].rotated, true);
    }
  });

  await check("multi-board VerticalFirst import uses one op6 and full output matches recomputation", async () => {
    await fresh();
    await uploadText(examples.multi);
    const s1 = await snapshot(); const h1 = await hash();
    assert.deepEqual(s1.calls.map((c) => c.op), [6]);
    assert.equal(s1.mode, "compare");
    assert.equal(s1.error, "");
    assert.ok(h1 && h1.sha256);
    await resetCalls(); await click('[data-mode="compare"]');
    const s2 = await snapshot(); const h2 = await hash();
    assert.deepEqual(s2.calls.map((c) => c.op), [6]);
    assert.equal(h2.sha256, h1.sha256, "full output hash changed on recomputation");
    return { calls: [6], full_sha256: h1.sha256, full_chars: h1.chars };
  });

  await check("multi-board HorizontalFirst import uses one op14", async () => {
    await fresh();
    await click('[data-mode="compare"]');
    await setSelect("#cmp-cut-strat", "horizontal-first");
    await resetCalls();
    await uploadText(examples.multi);
    const s = await snapshot(); const h = await hash();
    assert.deepEqual(s.calls.map((c) => c.op), [14]);
    assert.equal(s.mode, "compare");
    assert.equal(s.error, "");
    assert.ok(h && h.sha256);
    return { calls: [14], full_sha256: h.sha256, full_chars: h.chars };
  });

  await check("single-board VerticalFirst import uses one op1 and full output matches recomputation", async () => {
    await fresh();
    await uploadText(examples.single);
    const s1 = await snapshot(); const h1 = await hash();
    assert.deepEqual(s1.calls.map((c) => c.op), [1]);
    assert.equal(s1.mode, "replay");
    assert.equal(s1.error, "");
    assert.ok(h1 && h1.sha256);
    await resetCalls(); await click("#btn-run-single");
    const s2 = await snapshot(); const h2 = await hash();
    assert.deepEqual(s2.calls.map((c) => c.op), [1]);
    assert.equal(h2.sha256, h1.sha256, "full single-plan output hash changed on recomputation");
    return { calls: [1], full_sha256: h1.sha256, full_chars: h1.chars };
  });

  await check("single-board HorizontalFirst import uses one op2", async () => {
    await fresh();
    await setSelect("#in-cut-strat", "horizontal-first");
    await resetCalls();
    await uploadText(examples.single);
    const s = await snapshot(); const h = await hash();
    assert.deepEqual(s.calls.map((c) => c.op), [2]);
    assert.equal(s.mode, "replay");
    assert.equal(s.error, "");
    assert.ok(h && h.sha256);
    return { calls: [2], full_sha256: h.sha256, full_chars: h.chars };
  });

  await check("cross-batch import uses one op8 and full output matches recomputation", async () => {
    await fresh();
    await uploadText(examples.cross);
    const s1 = await snapshot(); const h1 = await hash();
    assert.deepEqual(s1.calls.map((c) => c.op), [8]);
    assert.equal(s1.mode, "compare");
    assert.equal(s1.error, "");
    assert.equal(s1.kind, "cross_batch_strategy_comparison");
    assert.ok(h1 && h1.sha256);
    await resetCalls(); await click('[data-mode="compare"]');
    const s2 = await snapshot(); const h2 = await hash();
    assert.deepEqual(s2.calls.map((c) => c.op), [8]);
    assert.equal(h2.sha256, h1.sha256, "full cross-batch output hash changed on recomputation");
    return { calls: [8], full_sha256: h1.sha256, full_chars: h1.chars };
  });

  await check("individual stock antichains and blocked residual slots preserve valid deliveries", async () => {
    await fresh();
    const order = JSON.parse(examples.cross);
    order.batches = order.batches.slice(0, 1);
    const batch = order.batches[0];
    batch.added_new_boards = [];
    batch.order.rules.kerf = 0;
    const outcomes = [];
    const initialBoard = order.initial_inventory[0];
    for (const [label, width, height, expected] of [
      ["p1", 24, 24, 0], ["n4", 130, 90, 0], ["control", 80, 90, 1],
    ]) {
      const root = { ...initialBoard, status: "consumed",
        width: label === "p1" ? 50 : 200, height: label === "p1" ? 40 : 200 };
      const records = label === "p1"
        ? [["W0", "M0", 1, 28, 20], ["W1", "M0", 2, 24, 24], ["W2", "M2", 1, 26, 23],
          ["W3", "M1", 1, 21, 28], ["N1", "M1", 2, 45, 27]]
        : [["R1", root.id, 1, 120, 200], ["C1", "R1", 1, 120, 100],
          ["C2", "R1", 2, 120, 100], ["L1", "PB", 1, width, height]];
      const rows = records.map(([id, parent, node, w, h]) => ({
        ...root, id, kind: "reusable_remnant", parent_stock_id: parent, origin_board_id: root.id,
        source_batch_id: "CUT-" + parent, source_node_id: node, width: w, height: h,
        status: id === "W1" || id === "L1" ? "available" : "consumed", is_trimmed: true,
      }));
      batch.order.parts = [{ ...batch.order.parts[0], width, height, material: root.material, thickness: root.thickness, grain: root.grain }];
      for (const reverse of [false, true]) {
        order.initial_inventory = [root, ...rows];
        if (reverse) order.initial_inventory.reverse();
        await resetCalls();
        await uploadText(JSON.stringify(order));
        const strategies = await cdp.ev("window.__PANELSAW_DEBUG__.lastResult.comparison.strategies");
        assert.deepEqual((await snapshot()).calls.map(call => call.op), [8]);
        assert.equal(strategies.length, 3);
        assert.ok(strategies.every(row => row.is_valid === Boolean(expected) && row.delivered_part_count === expected),
          JSON.stringify([label, reverse, strategies.map(row => [row.is_valid, row.delivered_part_count, row.abort_reason])]));
        if (!expected) {
          const firstCodes = await cdp.ev("Object.values(window.__PANELSAW_DEBUG__.lastResult.details).map(d => d.validation.result.issues[0].code)");
          assert.deepEqual(firstCodes, Array(3).fill("ParentChildrenAreaExceeded"));
        }
        outcomes.push([label, reverse, strategies.map(row => row.delivered_part_count)]);
      }
    }
    return { outcomes };
  });

  await check("historical sibling blocking, strict descent and bounded search stay distinct", async () => {
    await fresh();
    const doc = JSON.parse(examples.cross);
    doc.batches = doc.batches.slice(0, 1);
    const batch = doc.batches[0];
    batch.added_new_boards = [];
    batch.order.rules.kerf = 0;
    const raw = { ...doc.initial_inventory[0], id: "R", origin_board_id: "R", status: "consumed" };
    const child = (id, parent, node, width, height, live = false) => ({
      ...raw, id, kind: "reusable_remnant", parent_stock_id: parent,
      source_batch_id: "HIST", source_node_id: node, width, height,
      status: live ? "available" : "consumed", is_trimmed: true,
    });
    const observed = [];
    for (const name of ["F1", "fit", "B4", "N10", "N10b", "F2", "pending", "liveOverlap", "missingStep", "threeWide"]) {
      const root = { ...raw, width: 200, height: 200 };
      const items = [root];
      if (name === "F2" || name === "pending") {
        root.width = 56;
        root.height = 1000;
        const [big, small, widths] = name === "F2"
          ? [12, 2, [6, 5, 4, 3, 3, 3]] : [20, 1, [9, 8, 7, 5, 5, 4, 2]];
        for (let i = 0; i < 18; i++) items.push(child("C" + i, "R", i + 1, i < 2 ? big : small, 1000));
        widths.forEach((w, i) => items.push(child("L" + i, "M" + i, 1, w, 999, true)));
        for (let i = 0; i < 16; i++) items.push(child("T" + i, "MT" + i, 1, 1, 900, true));
      } else if (name === "liveOverlap") {
        items.push(child("A", "MA", 1, 120, 120, true), child("B", "MB", 1, 120, 120, true));
      } else if (name === "missingStep") {
        items.push(child("A", "M", 1, 199, 200, true));
      } else if (name === "threeWide") {
        for (let i = 1; i <= 3; i++) items.push(child("L" + i, "R", i, 120, 68, i === 1));
      } else if (name === "F1" || name === "fit") {
        const h = name === "fit" ? 99 : 101;
        items.push(child("C", "R", 1, 120, 200), child("A", "M", 1, 80, h, true), child("B", "M", 2, 80, h));
      } else if (name === "B4") {
        items.push(child("P", "R", 1, 200, 100), child("Q", "P", 1, 200, 100, true));
      } else if (name === "N10") {
        items.push(child("Q", "M", 1, 200, 200, true));
      } else {
        items.push(child("Q", "M", 1, 200, 100, true), child("Q2", "M", 2, 200, 100, true));
      }
      const usable = items.find(item => item.status === "available");
      batch.order.parts = [{ ...batch.order.parts[0], width: usable.width, height: usable.height,
        material: raw.material, thickness: raw.thickness, grain: raw.grain }];
      for (const reverse of [false, true]) {
        doc.initial_inventory = reverse ? [...items].reverse() : items;
        await resetCalls();
        await uploadText(JSON.stringify(doc));
        const rows = await cdp.ev("window.__PANELSAW_DEBUG__.lastResult.comparison.strategies");
        assert.equal(rows.length, 3);
        const valid = name === "fit" || name === "F2";
        assert.ok(rows.every(row => row.is_valid === valid && row.delivered_part_count === (valid ? 1 : 0)), name);
        const message = await cdp.ev("document.getElementById('canvas-alert').textContent");
        if (name === "pending") {
          assert.ok(rows.every(row => row.abort_reason.startsWith("HistoryCapacityUnresolved:")));
          assert.match(message, /尚未证明无解/);
        } else if (!valid) {
          assert.match(message, /已证矛盾/);
        }
        observed.push([name, reverse, rows.map(row => row.delivered_part_count)]);
      }
    }
    return { observed };
  });

  await check("historical carrier dimensions belong to one consumed board", async () => {
    await fresh();
    const order = JSON.parse(examples.cross);
    const raw = { ...order.initial_inventory[0], width: 100, height: 100, status: "consumed" };
    const remnant = (id, parent, node, width, height, status) => ({
      ...raw, id, kind: "reusable_remnant", parent_stock_id: parent,
      origin_board_id: raw.id, source_batch_id: "PRIOR", source_node_id: node,
      width, height, status, is_trimmed: true,
    });
    order.batches = order.batches.slice(0, 1);
    const batch = order.batches[0];
    batch.added_new_boards = [];
    batch.order.rules.kerf = 0;
    for (const [width, height, reverse, expected, originWidth] of [
      [65, 70, false, 0, 100], [65, 70, true, 0, 100], [65, 60, false, 0, 100], [80, 40, false, 0, 100],
      [65, 70, false, 0, 101], [65, 70, true, 0, 101], [65, 60, false, 1, 101], [80, 40, false, 1, 101],
    ]) {
      // The two PA children need 100 x 100, so PA needs a strictly larger origin.
      raw.width = originWidth;
      order.initial_inventory = [raw, remnant("C1", "PA", 1, 80, 60, "consumed"),
        remnant("C2", "PA", 2, 20, 100, "consumed"), remnant("L1", "PB", 2, width, height, "available")];
      if (reverse) order.initial_inventory.reverse();
      batch.order.parts = [{ ...batch.order.parts[0], width, height, material: raw.material, thickness: raw.thickness, grain: raw.grain }];
      await resetCalls();
      await uploadText(JSON.stringify(order));
      const rows = await cdp.ev("window.__PANELSAW_DEBUG__.lastResult.comparison.strategies");
      assert.deepEqual((await snapshot()).calls.map(call => call.op), [8]);
      assert.equal(rows.length, 3);
      assert.ok(rows.every(row => row.is_valid === (expected === 1) && row.delivered_part_count === expected));
    }
    return { deliveries: [0, 0, 0, 0, 0, 0, 1, 1] };
  });

  await check("disjoint stock items and direct-cut residual slots prevent phantom deliveries", async () => {
    await fresh();
    const order = JSON.parse(examples.cross);
    order.batches = order.batches.slice(0, 1);
    const batch = order.batches[0];
    batch.added_new_boards = [];
    batch.order.rules.kerf = 0;
    const board = { ...order.initial_inventory[0], status: "consumed" };
    const observed = [];
    for (const [mode, w, h, expected] of [["p1",24,24,0], ["n4",130,90,0], ["missingFull",80,90,0], ["control",80,90,1]]) {
      const raw = { ...board, width: mode === "p1" ? 50 : 200, height: mode === "p1" ? 40 : 200 };
      const inputs = mode === "p1"
        ? [["M0",1,28,20],["M0",2,24,24],["M2",1,26,23],["M1",1,21,28],["M1",2,45,27]]
        : [[raw.id,1,120,200],["R0",1,120,100],["R0",2,120,100],["PB",1,w,h]];
      if (mode === "missingFull") inputs[1][0] = inputs[2][0] = "PA";
      const items = inputs.map(([pid, node, width, height], i) => ({
        ...raw, id: "R" + i, kind: "reusable_remnant", parent_stock_id: pid, origin_board_id: raw.id,
        source_batch_id: "CUT-" + pid, source_node_id: node, width, height,
        status: i === (mode === "p1" ? 1 : 3) ? "available" : "consumed", is_trimmed: true,
      }));
      batch.order.parts = [{ ...batch.order.parts[0], width: w, height: h, material: raw.material, thickness: raw.thickness, grain: raw.grain }];
      for (const reverse of [false, true]) {
        order.initial_inventory = [raw, ...items];
        if (reverse) order.initial_inventory.reverse();
        await resetCalls();
        await uploadText(JSON.stringify(order));
        const rows = await cdp.ev("window.__PANELSAW_DEBUG__.lastResult.comparison.strategies");
        assert.deepEqual((await snapshot()).calls.map(call => call.op), [8]);
        assert.equal(rows.length, 3);
        assert.ok(rows.every(row => row.is_valid === (expected === 1) && row.delivered_part_count === expected));
        observed.push([mode, reverse, rows.map(row => row.delivered_part_count)]);
      }
    }
    return { observed };
  });

  await check("invalid raw-bytes import makes no engine call and preserves the previous valid result", async () => {
    await fresh();
    await uploadText(examples.multi);
    const before = await snapshot(); const hBefore = await hash();
    assert.deepEqual(before.calls.map((c) => c.op), [6]);
    await resetCalls();
    await uploadRawBytes([0xff, 0xfe, 0xfd]);
    const after = await snapshot(); const hAfter = await hash();
    assert.equal(after.calls.length, 0);
    assert.equal(after.error.includes("INVALID_UTF8"), true);
    assert.equal(after.mode, before.mode);
    assert.equal(hAfter.sha256, hBefore.sha256);
    return { invalid_calls: 0, preserved_sha256: hAfter.sha256 };
  });

  await check("invalid import followed by valid import recovers and clears pending work", async () => {
    await fresh();
    await uploadRawBytes([0x7b, 0x62, 0x61, 0x64]); // {bad JSON text, valid UTF-8
    await uploadText(examples.cross);
    const s = await snapshot(); const h = await hash();
    assert.deepEqual(s.calls.map((c) => c.op), [8]);
    assert.equal(s.mode, "compare");
    assert.equal(s.error, "");
    assert.equal(s.kind, "cross_batch_strategy_comparison");
    assert.ok(h && h.sha256);
    return { calls: [8], recovered_kind: s.kind, full_sha256: h.sha256 };
  });

  await check("rapid consecutive imports: the latest file wins and is not overwritten by an earlier read", async () => {
    await fresh();
    await resetCalls();
    const paddedMulti = examples.multi + " ".repeat(2_000_000);
    await uploadTwo(paddedMulti, examples.cross);
    const s = await snapshot(); const h = await hash();
    assert.equal(s.mode, "compare");
    assert.equal(s.error, "");
    assert.equal(s.kind, "cross_batch_strategy_comparison", "latest cross-batch import was not the final result");
    assert.ok(s.calls.some((c) => c.op === 8));
    assert.ok(h && h.sha256);
    return { final_kind: s.kind, calls: s.calls.map((c) => c.op), full_sha256: h.sha256 };
  });

  await check("changing direction after import recomputes and does not reuse stale pending results", async () => {
    await fresh();
    await uploadText(examples.multi);
    const s1 = await snapshot();
    assert.deepEqual(s1.calls.map((c) => c.op), [6]);
    await resetCalls();
    await setSelect("#cmp-cut-strat", "horizontal-first");
    const s2 = await snapshot();
    assert.deepEqual(s2.calls.map((c) => c.op), [14]);
    assert.equal(s2.mode, "compare");
    await resetCalls();
    await setSelect("#cmp-cut-strat", "vertical-first");
    const s3 = await snapshot();
    assert.deepEqual(s3.calls.map((c) => c.op), [6]);
    return { op_sequence: ["6(import)", "14(direction change)", "6(direction change)"] };
  });

  await check("changing a single-board parameter after import recomputes a different plan", async () => {
    await fresh();
    await uploadText(examples.single);
    const h1 = await hash();
    const s1 = await snapshot();
    assert.deepEqual(s1.calls.map((c) => c.op), [1]);
    await resetCalls();
    await cdp.ev(`(() => {
      const row = document.querySelector('.part-row[data-pidx="0"]');
      const w = row.querySelector('[data-pf="width"]');
      w.value = "450";
      w.dispatchEvent(new Event("input", { bubbles: true }));
      document.getElementById("btn-run-single").click();
    })()`);
    await sleep(180);
    const s2 = await snapshot(); const h2 = await hash();
    assert.deepEqual(s2.calls.map((c) => c.op), [1]);
    assert.notEqual(h2.sha256, h1.sha256, "plan output did not change after parameter edit");
    return { calls: [1], changed_sha256: [h1.sha256, h2.sha256] };
  });

  await check("abort, recovery, replay and downloads stay synchronized", () =>
    checkAbortViews({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }));

  await check("part IDs survive form edits and downloads without silent renaming", () =>
    checkPartIds({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }));

  await check("imported comparisons and built-in examples keep independent orders", () =>
    checkCompareSources({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }));

  await check("later order actions win and oversized files are rejected before reading", () =>
    checkImportOrder({ cdp, fresh, examples }));

  if (cdp.exceptions.length || cdp.consoleErrors.length) {
    throw new Error(`Uncaught exceptions=${cdp.exceptions.length} consoleErrors=${cdp.consoleErrors.join("; ")}`);
  }
  console.log(`ALL_IMPORT_REGRESSIONS_PASSED=${passed} UNCAUGHT_EXCEPTIONS=0 CONSOLE_ERRORS=0`);
  console.log(`IMPORT_REGRESSION_RECORDS=${JSON.stringify(records)}`);
} finally {
  if (cdp) try { cdp.ws.close(); } catch (_) {}
  try { proc.kill(); } catch (_) {}
  server.close();
  await sleep(300);
  try { fs.rmSync(userDataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 }); } catch (_) {}
}
