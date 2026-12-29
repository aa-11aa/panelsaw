#!/usr/bin/env node
// Persistent zero-dependency real-browser E2E regression suite for PanelSaw Phase 3B / 3B.1.
// Launches headless Edge/Chrome over CDP (native Node.js WebSocket) against a local HTTP server
// serving web/dist/, verifying:
//   1. Atomic JSON import isolation (7 invalid inputs) + mode switching without uncaught TypeErrors
//   2. Exact Int64 decimal min_area preservation (9007199254740993) & strict invalid-input rejection
//   3. Recovery width/height/area boundary transitions (396/397/398/400, 198499/198500/198501)
//   4. Accurate data-driven diagnostics on ORDER-B no_plan_found
//   5. Zero uncaught runtime/console exceptions
import assert from "node:assert/strict";
import fs from "node:fs";
import http from "node:http";
import { resolveStaticFile } from "./static_file.mjs";
import { findBrowser } from "./browser_path.mjs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { DIAGNOSTIC_CASES } from "./diagnostic_cases.mjs";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const distDir = path.join(repoRoot, "web", "dist");
if (!fs.existsSync(path.join(distDir, "assets", "web_bridge.wasm"))) {
  console.error("Missing web/dist/assets/web_bridge.wasm. Run `moon build --target wasm --release && node scripts/build_web.mjs` first.");
  process.exit(1);
}

let shotsDir = null;
const sIdx = process.argv.indexOf("--screenshots-dir");
if (sIdx >= 0 && process.argv[sIdx + 1]) {
  shotsDir = path.resolve(process.argv[sIdx + 1]);
  fs.mkdirSync(shotsDir, { recursive: true });
}


const MIME = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".svg": "image/svg+xml; charset=utf-8",
};

function startStaticServer() {
  return new Promise((resolve) => {
    const server = http.createServer((req, res) => {
      const full = resolveStaticFile(distDir, req.url);
      if (!full) {
        res.writeHead(404);
        res.end("Not Found");
        return;
      }
      res.writeHead(200, { "Content-Type": MIME[path.extname(full).toLowerCase()] || "application/octet-stream" });
      fs.createReadStream(full).pipe(res);
    });
    server.listen(0, "127.0.0.1", () => {
      resolve({ server, port: server.address().port });
    });
  });
}

async function waitForJson(url, timeoutMs = 15000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    try {
      const r = await fetch(url, { signal: AbortSignal.timeout(3000) });
      if (r.ok) return await r.json();
    } catch (_) {}
    await new Promise((r) => setTimeout(r, 150));
  }
  throw new Error(`Timed out waiting for CDP endpoint ${url}`);
}

class CdpClient {
  constructor(ws) {
    this.ws = ws;
    this.nextId = 1;
    this.pending = new Map();
    this.exceptions = [];
    this.consoleErrors = [];
    ws.addEventListener("close", () => {
      for (const pending of this.pending.values()) pending.reject(new Error("CDP disconnected"));
      this.pending.clear();
    });
    ws.addEventListener("message", (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) {
        const { resolve, reject } = this.pending.get(msg.id);
        this.pending.delete(msg.id);
        if (msg.error) reject(new Error(msg.error.message));
        else resolve(msg.result);
      } else if (msg.method === "Runtime.exceptionThrown") {
        this.exceptions.push(msg.params.exceptionDetails?.text || JSON.stringify(msg.params));
      } else if (msg.method === "Runtime.consoleAPICalled" && msg.params.type === "error") {
        this.consoleErrors.push(msg.params.args?.map((a) => a.value ?? a.description).join(" "));
      }
    });
  }
  send(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = this.nextId++;
      const timer = setTimeout(() => { this.pending.delete(id); reject(new Error("CDP request timed out: " + method)); }, 30000);
      this.pending.set(id, { resolve: value => { clearTimeout(timer); resolve(value); }, reject: error => { clearTimeout(timer); reject(error); } });
      try { this.ws.send(JSON.stringify({ id, method, params })); } catch (error) { clearTimeout(timer); this.pending.delete(id); reject(error); }
    });
  }
  async evalExpr(expression) {
    const res = await this.send("Runtime.evaluate", {
      expression,
      awaitPromise: true,
      returnByValue: true,
    });
    if (res.exceptionDetails) {
      throw new Error(`Eval exception: ${res.exceptionDetails.text}`);
    }
    return res.result?.value;
  }
  async screenshot(name) {
    if (!shotsDir) return;
    const { data } = await this.send("Page.captureScreenshot", { format: "png" });
    fs.writeFileSync(path.join(shotsDir, `${name}.png`), Buffer.from(data, "base64"));
  }
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const browserBin = findBrowser();
const { server, port } = await startStaticServer();
const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-cdp-"));
const debugPort = 9222 + Math.floor(Math.random() * 500);
const proc = spawn(
  browserBin,
  [
    "--headless=new",
    "--disable-gpu",
    "--no-first-run",
    "--no-default-browser-check",
    `--remote-debugging-port=${debugPort}`,
    `--user-data-dir=${userDataDir}`,
    "--window-size=1366,768",
    `http://127.0.0.1:${port}/`,
  ],
  { stdio: "ignore" },
);

let cdp;
let passed = 0;
function check(name, fn) {
  return Promise.resolve().then(fn).then(() => {
    passed += 1;
    console.log(`BROWSER_PASS [${passed}] ${name}`);
  });
}

try {
  const targets = await waitForJson(`http://127.0.0.1:${debugPort}/json/list`);
  const pageTarget = targets.find((t) => t.type === "page" && t.webSocketDebuggerUrl);
  assert.ok(pageTarget, "No CDP page target found");

  const ws = new WebSocket(pageTarget.webSocketDebuggerUrl);
  await new Promise((res, rej) => {
    const timer = setTimeout(() => { ws.close(); rej(new Error("CDP connection timed out")); }, 15000);
    ws.addEventListener("open", () => { clearTimeout(timer); res(); }, { once: true });
    ws.addEventListener("error", error => { clearTimeout(timer); rej(error); }, { once: true });
  });
  cdp = new CdpClient(ws);
  await cdp.send("Page.enable");
  await cdp.send("Runtime.enable");
  await cdp.send("Emulation.setDeviceMetricsOverride", {
    width: 1366, height: 768, deviceScaleFactor: 1, mobile: false,
  });

  // Wait for Wasm engine ready and for the initial example/replay bootstrap to
  // publish the debug handle. The badge alone is set before examples load, so
  // waiting only for it races the first assertion on a cold/slow browser.
  for (let i = 0; i < 120; i += 1) {
    const ready = await cdp.evalExpr(`({
      badge: document.getElementById("engine-badge")?.textContent || "",
      backend: window.__PANELSAW_DEBUG__?.backend || "",
      calls: window.__PANELSAW_DEBUG__?.callCount ?? 0
    })`);
    if (ready.badge.includes("Wasm 就绪") && ready.backend && ready.calls >= 1) break;
    await new Promise((r) => setTimeout(r, 150));
  }

  await check("Wasm engine loads in real browser with zero exceptions", async () => {
    const dbg = await cdp.evalExpr(`window.__PANELSAW_DEBUG__`);
    assert.equal(dbg.backend, "MoonBit Wasm (linear-memory 1.0)");
    assert.ok(dbg.wasmBytes > 300000);
    assert.ok(dbg.callCount >= 1);
  });

  // === 1. Illegal JSON import isolation & mode switching ===
  await check("Illegal JSON imports (7 cases) do not pollute Case E state or throw TypeErrors on mode switch", async () => {
    await cdp.evalExpr(`document.querySelector('[data-mode="compare"]').click()`);
    const before = await cdp.evalExpr(`({
      valid: document.getElementById("valid-badge").textContent,
      best: window.__PANELSAW_DEBUG__.lastResult?.comparison?.best_strategy_id,
    })`);
    assert.equal(before.best, "RemnantFirst+VerticalFirst");

    const badPayloads = [
      { label: "empty batches", text: JSON.stringify({ schema_version: 1, kind: "cross_batch_order", initial_inventory: [], batches: [] }) },
      { label: "missing order", text: JSON.stringify({ schema_version: 1, kind: "cross_batch_order", initial_inventory: [], batches: [{ added_new_boards: [] }] }) },
      { label: "empty parts", text: JSON.stringify({ schema_version: 1, kind: "single_board_order", board: { width: 1000, height: 500 }, rules: { kerf: 3, max_stages: 2 }, parts: [] }) },
      { label: "missing board", text: JSON.stringify({ schema_version: 1, kind: "single_board_order", rules: { kerf: 3, max_stages: 2 }, parts: [{ id: "P1", width: 100, height: 100, allow_rotate: false }] }) },
      { label: "wrong schema_version", text: JSON.stringify({ schema_version: 2, kind: "single_board_order" }) },
      { label: "invalid field type", text: JSON.stringify({ schema_version: 1, kind: "single_board_order", board: { width: "abc", height: 500 }, rules: { kerf: 3, max_stages: 2 }, parts: [{ id: "P1", width: 100, height: 100, allow_rotate: false }] }) },
      { label: "invalid JSON syntax", text: "{ not valid json" },
    ];

    for (const bp of badPayloads) {
      await cdp.evalExpr(`(() => {
        const dt = new DataTransfer();
        dt.items.add(new File([${JSON.stringify(bp.text)}], "bad.json", { type: "application/json" }));
        const inp = document.getElementById("file-import-json");
        inp.files = dt.files;
        inp.dispatchEvent(new Event("change"));
      })()`);
      await new Promise((r) => setTimeout(r, 80));
      const errTxt = await cdp.evalExpr(`document.getElementById("global-error").textContent`);
      assert.ok(errTxt.includes("本次 JSON 导入失败"), `Expected Chinese error for ${bp.label}, got: ${errTxt}`);
      assert.ok(errTxt.includes("保留上一份有效方案"), `Expected preservation notice for ${bp.label}`);
      assert.ok(!errTxt.includes("TypeError"), `Raw TypeError leaked for ${bp.label}`);
    }
    await cdp.screenshot("01_illegal_import_preserved");

    // Switch to Case C and through all 4 modes -> zero TypeError!
    await cdp.evalExpr(`document.getElementById("btn-ds-c").click()`);
    for (const mode of ["replay", "remnant", "compare", "conflict", "compare"]) {
      await cdp.evalExpr(`document.querySelector('[data-mode="${mode}"]').click()`);
    }
    assert.equal(cdp.exceptions.length, 0, `Uncaught exceptions after illegal import + mode switch: ${cdp.exceptions.join("; ")}`);
  });

  await check("Re-importing valid single_board, multi_board, and cross_batch orders consecutively succeeds", async () => {
    for (const [file, expectedMode] of [
      ["examples/case_a_3stage_order.json", "replay"],
      ["examples/case_c_compare_order.json", "compare"],
      ["examples/case_e_cross_batch_compare.json", "compare"],
    ]) {
      const text = fs.readFileSync(path.join(repoRoot, file), "utf8");
      await cdp.evalExpr(`(() => {
        const dt = new DataTransfer();
        dt.items.add(new File([${JSON.stringify(text)}], "ok.json", { type: "application/json" }));
        const inp = document.getElementById("file-import-json");
        inp.files = dt.files;
        inp.dispatchEvent(new Event("change"));
      })()`);
      await new Promise((r) => setTimeout(r, 120));
      const st = await cdp.evalExpr(`({ mode: window.__PANELSAW_DEBUG__.mode, err: document.getElementById("global-error").textContent })`);
      assert.equal(st.mode, expectedMode);
      assert.equal(st.err, "");
    }
  });

  // === 2. Exact Int64 min_area & invalid numeric rejection (Case B) ===
  await check("Case B min_area exact Int64 preservation (0..9007199254740993) and strict rejection of overflow/neg/decimal/empty", async () => {
    await cdp.evalExpr(`document.querySelector('[data-mode="remnant"]').click()`);
    const runMinArea = async (valStr) => {
      await cdp.evalExpr(`(() => {
        document.getElementById("rem-min-w").value = "100";
        document.getElementById("rem-min-h").value = "100";
        document.getElementById("rem-min-a").value = ${JSON.stringify(valStr)};
        document.getElementById("btn-run-remnant").click();
      })()`);
      await new Promise((r) => setTimeout(r, 60));
      return cdp.evalExpr(`({
        badge: document.getElementById("valid-badge").textContent,
        globalErr: document.getElementById("global-error").textContent,
        alert: document.getElementById("canvas-alert").textContent,
        inputVal: document.getElementById("rem-min-a").value,
        storedMinArea: window.__PANELSAW_DEBUG__.lastResult?.execution?.ledger?.batches?.[0]?.order?.recovery?.min_area ?? null,
      })`);
    };

    for (const v of ["0", "198499", "198500"]) {
      const r = await runMinArea(v);
      assert.ok(r.badge.includes("PASS"), `min_area=${v} should PASS, got ${r.badge}`);
      assert.equal(r.storedMinArea, v);
    }
    for (const v of ["198501", "9007199254740991", "9007199254740992", "9007199254740993"]) {
      const r = await runMinArea(v);
      assert.ok(r.badge.includes("无可行库存"), `min_area=${v} should report 无可行库存, got ${r.badge}`);
      assert.equal(r.storedMinArea, v, `min_area=${v} must NOT be rounded!`);
      assert.equal(r.inputVal, v);
      assert.ok(r.alert.includes("198500"), `min_area=${v} diagnostic should cite real remnant area 198500`);
    }
    for (const v of ["9223372036854775807", "9223372036854775808", "-1", "198500.9", ""]) {
      const r = await runMinArea(v);
      assert.equal(r.badge, "输入非法", `invalid min_area='${v}' must set 输入非法, got ${r.badge}`);
      assert.ok(r.globalErr.includes("参数校验失败"), `invalid min_area='${v}' must show 参数校验失败`);
    }
    await cdp.screenshot("02_invalid_numeric_rejected");
  });

  // === 3. Recovery width & height boundaries + accurate no-feasible-remnant diagnostic ===
  await check("Case B recovery width boundaries (396/397 PASS, 398/400 accurate diagnostic) and height (500 PASS, 501 diagnostic)", async () => {
    const runWH = async (w, h) => {
      await cdp.evalExpr(`(() => {
        document.getElementById("rem-min-w").value = ${JSON.stringify(String(w))};
        document.getElementById("rem-min-h").value = ${JSON.stringify(String(h))};
        document.getElementById("rem-min-a").value = "0";
        document.getElementById("btn-run-remnant").click();
      })()`);
      await new Promise((r) => setTimeout(r, 60));
      return cdp.evalExpr(`({
        badge: document.getElementById("valid-badge").textContent,
        alert: document.getElementById("canvas-alert").textContent,
        right: document.getElementById("right-body").textContent,
      })`);
    };

    for (const w of [396, 397]) {
      const r = await runWH(w, 100);
      assert.ok(r.badge.includes("PASS"), `min_width=${w} should PASS`);
    }
    for (const w of [398, 400]) {
      const r = await runWH(w, 100);
      assert.ok(r.badge.includes("ORDER-B"), `min_width=${w} badge should identify ORDER-B`);
      assert.ok(r.alert.includes("ORDER-B") && r.alert.includes("no_plan_found"), `min_width=${w} alert must cite ORDER-B no_plan_found`);
      assert.ok(r.alert.includes(`宽 397 mm < 最小回收宽 ${w} mm`), `min_width=${w} must explain 397 < ${w}`);
      assert.ok(r.right.includes("InvalidBatchPlanStatus"), `min_width=${w} must show structured error code`);
      assert.ok(!r.right.includes("跨订单累计面积总账"), `min_width=${w} must NOT claim full ledger passed`);
    }
    await cdp.screenshot("03_remnant_400_diagnostic");

    const h500 = await runWH(100, 500);
    assert.ok(h500.badge.includes("PASS"), "min_height=500 should PASS");
    const h501 = await runWH(100, 501);
    assert.ok(h501.alert.includes("高 500 mm < 最小回收高 501 mm"), "min_height=501 must explain 500 < 501");

    // Reset demo restores PASS cleanly
    await cdp.evalExpr(`document.getElementById("btn-reset-demo").click()`);
    await new Promise((r) => setTimeout(r, 60));
    const restored = await cdp.evalExpr(`document.getElementById("valid-badge").textContent`);
    assert.ok(restored.includes("PASS"), "Reset demo should restore PASS");
  });

  // === 4. Raw-byte strict UTF-8 & BOM file import parity with CLI ===
  await check("Raw-byte file import rejects 0xFF/truncated/bad-cont/overlong/BOM without calling engine, and preserves valid U+FFFD & Chinese", async () => {
    await cdp.evalExpr(`document.querySelector('[data-mode="replay"]').click()`);
    await new Promise((r) => setTimeout(r, 60));

    const baseBytes = fs.readFileSync(path.join(repoRoot, "examples/case_a_3stage_order.json"));
    const marker = Buffer.from('"P1"', "utf8");
    const mIdx = baseBytes.indexOf(marker);
    assert.ok(mIdx > 0);
    const makePatchedBytes = (replacementBytes) =>
      Array.from(
        Buffer.concat([
          baseBytes.subarray(0, mIdx + 1),
          Buffer.from(replacementBytes),
          baseBytes.subarray(mIdx + 3),
        ]),
      );

    const uploadRawBytes = async (byteArr) => {
      await cdp.evalExpr(`(() => {
        const dt = new DataTransfer();
        dt.items.add(new File([new Uint8Array(${JSON.stringify(byteArr)})], "raw.json", { type: "application/json" }));
        const inp = document.getElementById("file-import-json");
        inp.files = dt.files;
        inp.dispatchEvent(new Event("change"));
      })()`);
      await new Promise((r) => setTimeout(r, 100));
      return cdp.evalExpr(`({
        err: document.getElementById("global-error").textContent,
        badge: document.getElementById("valid-badge").textContent,
        calls: window.__PANELSAW_DEBUG__.callCount,
        firstPartId: window.__PANELSAW_DEBUG__.lastResult?.plan?.plan?.cut_tree?.nodes?.find?.((n) => n.kind === "finished_part")?.part_id ?? null,
        rawJson: JSON.stringify(window.__PANELSAW_DEBUG__.lastResult ?? {}),
      })`);
    };

    const callsBefore = await cdp.evalExpr(`window.__PANELSAW_DEBUG__.callCount`);
    const badByteCases = [
      { label: "0xFF", code: "INVALID_UTF8", bytes: makePatchedBytes([0x50, 0xff]) },
      { label: "truncated multi-byte E4 B8", code: "INVALID_UTF8", bytes: makePatchedBytes([0x50, 0xe4, 0xb8]) },
      { label: "invalid continuation C3 28", code: "INVALID_UTF8", bytes: makePatchedBytes([0x50, 0xc3, 0x28]) },
      { label: "overlong C0 AF", code: "INVALID_UTF8", bytes: makePatchedBytes([0x50, 0xc0, 0xaf]) },
      { label: "UTF-8 BOM EF BB BF", code: "UTF8_BOM_NOT_ALLOWED", bytes: [0xef, 0xbb, 0xbf, ...Array.from(baseBytes)] },
    ];
    for (const tc of badByteCases) {
      const r = await uploadRawBytes(tc.bytes);
      assert.ok(r.err.includes(tc.code), `Expected ${tc.code} for ${tc.label}, got: ${r.err}`);
      assert.ok(r.err.includes("保留上一份有效方案"), `Expected preservation notice for ${tc.label}`);
      assert.equal(r.calls, callsBefore, `Engine must NOT be called for invalid raw bytes (${tc.label})`);
    }

    // Switch across all 4 modes after encoding failures -> zero exceptions
    for (const mode of ["remnant", "compare", "conflict", "replay"]) {
      await cdp.evalExpr(`document.querySelector('[data-mode="${mode}"]').click()`);
    }
    assert.equal(cdp.exceptions.length, 0);

    // Valid UTF-8 encoded U+FFFD (EF BF BD) must succeed and be preserved verbatim
    const callsPreFffd = await cdp.evalExpr(`window.__PANELSAW_DEBUG__.callCount`);
    const rFffd = await uploadRawBytes(makePatchedBytes([0x50, 0xef, 0xbf, 0xbd]));
    assert.equal(rFffd.err, "");
    assert.ok(rFffd.badge.includes("PASS"));
    assert.ok(rFffd.calls > callsPreFffd);
    assert.ok(rFffd.rawJson.includes("P\\uFFFD") || rFffd.rawJson.includes("P\uFFFD"));

    // Valid UTF-8 Chinese part ID must succeed and be preserved verbatim
    const rZh = await uploadRawBytes(makePatchedBytes(Buffer.from("门板-甲1", "utf8")));
    assert.equal(rZh.err, "");
    assert.ok(rZh.badge.includes("PASS"));
    assert.ok(rZh.rawJson.includes("门板-甲1"));

    // Re-import clean original Case A
    const rOk = await uploadRawBytes(Array.from(baseBytes));
    assert.equal(rOk.err, "");
    assert.ok(rOk.badge.includes("PASS"));
  });

  await check("Case D built-in diagnostics are rendered from live engine fields", async () => {
    await cdp.evalExpr(`document.querySelector('[data-mode="conflict"]').click()`);
    await sleep(200);
    await cdp.evalExpr(`document.getElementById("btn-cf-cut").click()`);
    await sleep(250);
    const cut = await cdp.evalExpr(`(() => {
      const r = window.__PANELSAW_DEBUG__.lastResult;
      const issue = r?.validation?.result?.issues?.[0] ?? null;
      return { issue, alert: document.getElementById("canvas-alert").textContent, right: document.getElementById("right-body").textContent };
    })()`);
    assert.equal(cut.issue.code, "InvalidCutPosition");
    assert.equal(cut.issue.step, 2);
    assert.equal(cut.issue.parent_id, 1);
    assert.equal(cut.issue.expected, "0 < position < 400");
    assert.equal(cut.issue.actual, "position = 450");
    for (const s of ["InvalidCutPosition", "切割位置越界", "第 2 刀", "父板 N1", "450", "400"]) {
      assert.ok(cut.alert.includes(s), `built-in InvalidCutPosition alert missing ${s}: ${cut.alert}`);
    }
    for (const s of ["InvalidCutPosition", "第 2 刀", "父板 N1", "0 < position < 400", "position = 450", "Cut position is outside the parent panel span."]) {
      assert.ok(cut.right.includes(s), `built-in InvalidCutPosition right panel missing ${s}`);
    }
    await cdp.evalExpr(`document.getElementById("btn-cf-stage").click()`);
    await sleep(250);
    const stage = await cdp.evalExpr(`(() => {
      const r = window.__PANELSAW_DEBUG__.lastResult;
      const issue = r?.validation?.result?.issues?.[0] ?? null;
      return { issue, alert: document.getElementById("canvas-alert").textContent, right: document.getElementById("right-body").textContent };
    })()`);
    assert.equal(stage.issue.code, "StageDirectionMismatch");
    assert.equal(stage.issue.step, 3);
    assert.equal(stage.issue.parent_id, 2);
    assert.equal(stage.issue.expected, "Horizontal for stage 2");
    assert.equal(stage.issue.actual, "Vertical");
    for (const s of ["StageDirectionMismatch", "阶段方向冲突", "第 3 刀", "父板 N2", "阶段 2", "横切", "纵切"]) {
      assert.ok(stage.alert.includes(s), `built-in StageDirectionMismatch alert missing ${s}: ${stage.alert}`);
    }
    for (const s of ["StageDirectionMismatch", "第 3 刀", "父板 N2", "Horizontal for stage 2", "Vertical", "Cut direction violates same-stage consistency or adjacent-stage alternation."]) {
      assert.ok(stage.right.includes(s), `built-in StageDirectionMismatch right panel missing ${s}`);
    }
  });

  await check("Five additional Case D counterexamples use the real Wasm engine and field-derived diagnostics", async () => {
    const slimCases = DIAGNOSTIC_CASES.map(({ name, order, plan }) => ({ name, order, plan }));
    const results = await cdp.evalExpr(`(async () => {
      const { PanelSawWasmEngine } = await import("/engine.js");
      const { describeDiagnostic } = await import("/diagnostics.js");
      const engine = await PanelSawWasmEngine.load("/assets/web_bridge.wasm");
      const cases = ${JSON.stringify(slimCases)};
      return cases.map((c) => {
        const r = engine.validateSingleExternal(c.order, c.plan);
        const validation = r.validation || {};
        const issue = (validation.result && validation.result.issues || [])[0] || null;
        return {
          name: c.name,
          valid: validation.is_valid,
          scope: validation.conclusion_scope,
          issue,
          zh: issue ? describeDiagnostic(issue) : null,
        };
      });
    })()`);
    assert.equal(results.length, DIAGNOSTIC_CASES.length);
    for (let i = 0; i < results.length; i += 1) {
      const expected = DIAGNOSTIC_CASES[i].expect;
      const r = results[i];
      assert.equal(r.valid, false, `${r.name}: plan must be rejected`);
      assert.equal(r.scope, "plan_unexecutable_order_feasibility_unproven", `${r.name}: scope`);
      assert.ok(r.issue, `${r.name}: missing issue`);
      assert.equal(r.issue.code, expected.code, `${r.name}: code`);
      assert.equal(r.issue.step, expected.step, `${r.name}: step`);
      assert.equal(r.issue.parent_id, expected.parentId, `${r.name}: parent`);
      assert.equal(r.issue.expected, expected.expected, `${r.name}: raw expected`);
      assert.equal(r.issue.actual, expected.actual, `${r.name}: raw actual`);
      assert.ok(r.zh && r.zh.includes(expected.code), `${r.name}: Chinese text missing engine code: ${r.zh}`);
      for (const s of expected.include) {
        assert.ok(r.zh.includes(s), `${r.name}: Chinese text missing ${JSON.stringify(s)}: ${r.zh}`);
      }
      for (const s of expected.exclude) {
        assert.ok(!r.zh.includes(s), `${r.name}: Chinese text unexpectedly hardcodes ${JSON.stringify(s)}: ${r.zh}`);
      }
      console.log(`DIAG_CASE ${r.name} code=${r.issue.code} step=${r.issue.step} parent=${r.issue.parent_id} expected=${r.issue.expected} actual=${r.issue.actual} :: ${r.zh}`);
    }
    console.log(`DIAG_CASES_PASSED=${results.length}`);
  });

  await check("Layout: 16 desktop resolution x mode combinations have no unexpected horizontal overflow, clipping or control overlap", async () => {
    const resolutions = [[1280, 720], [1366, 768], [1440, 900], [1920, 1080]];
    const modes = ["replay", "remnant", "compare", "conflict"];
    for (const [w, h] of resolutions) {
      await cdp.send("Emulation.setDeviceMetricsOverride", { width: w, height: h, deviceScaleFactor: 1, mobile: false });
      for (const mode of modes) {
        await cdp.evalExpr(`document.querySelector('[data-mode="${mode}"]').click()`);
        await sleep(350);
        if (mode === "replay") {
          await cdp.evalExpr(`document.getElementById("preset-a-3stage").click()`);
          await sleep(200);
        } else if (mode === "remnant") {
          await cdp.evalExpr(`document.getElementById("btn-run-remnant")?.click()`);
          await sleep(200);
        } else if (mode === "conflict") {
          await cdp.evalExpr(`document.getElementById("btn-cf-cut")?.click()`);
          await sleep(200);
        }
        const m = await cdp.evalExpr(`(() => {
          const lb = document.getElementById("left-body"), rb = document.getElementById("right-body"), lp = document.getElementById("left-panel");
          const lbRect = lb.getBoundingClientRect(), lpRect = lp.getBoundingClientRect();
          const visible = (el) => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
          const panelEls = [...lp.querySelectorAll("input,select,button,label,textarea")].filter(visible);
          const clipped = panelEls.filter((el) => { const r = el.getBoundingClientRect(); return r.left < lpRect.left - 1 || r.right > lpRect.right + 1; }).map((el) => el.id || el.tagName);
          const bodyEls = [...lb.querySelectorAll("input,select,button,label,textarea")].filter(visible);
          const controls = bodyEls.filter((el) => /^(INPUT|SELECT|BUTTON|TEXTAREA)$/.test(el.tagName));
          const labels = bodyEls.filter((el) => el.tagName === "LABEL");
          const intersects = (a, b) => { const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect(); return Math.min(ra.right, rb.right) > Math.max(ra.left, rb.left) + 1 && Math.min(ra.bottom, rb.bottom) > Math.max(ra.top, rb.top) + 1; };
          const overlaps = [];
          for (let i = 0; i < controls.length; i += 1) for (let j = i + 1; j < controls.length; j += 1) {
            const a = controls[i], b = controls[j];
            if (a.contains(b) || b.contains(a)) continue;
            if (intersects(a, b)) overlaps.push((a.id || a.tagName) + "~" + (b.id || b.tagName));
          }
          for (const lab of labels) for (const c of controls) {
            if (lab.contains(c) || c.contains(lab)) continue;
            if (intersects(lab, c)) overlaps.push("label~" + (c.id || c.tagName));
          }
          const disabled = [...controls, ...panelEls.filter((el) => el.tagName === "INPUT" || el.tagName === "SELECT")].filter((el) => el.disabled || el.readOnly).map((el) => el.id || el.tagName);
          const tabs = document.querySelector(".mode-tabs")?.getBoundingClientRect();
          const status = document.querySelector(".status-group")?.getBoundingClientRect();
          return {
            mode: window.__PANELSAW_DEBUG__.mode,
            pageScrollWidth: document.documentElement.scrollWidth,
            innerWidth: window.innerWidth,
            leftBodyScrollWidth: lb.scrollWidth,
            leftBodyClientWidth: lb.clientWidth,
            rightBodyScrollWidth: rb.scrollWidth,
            rightBodyClientWidth: rb.clientWidth,
            clipped,
            overlaps,
            disabled,
            tabsStatusOverlap: !!(tabs && status && Math.min(tabs.right, status.right) > Math.max(tabs.left, status.left) + 1 && Math.min(tabs.bottom, status.bottom) > Math.max(tabs.top, status.top) + 1),
          };
        })()`);
        assert.equal(m.mode, mode, `${w}x${h} ${mode}: mode`);
        assert.ok(m.pageScrollWidth <= m.innerWidth + 1, `${w}x${h} ${mode}: page horizontal overflow ${m.pageScrollWidth}/${m.innerWidth}`);
        assert.ok(m.leftBodyScrollWidth <= m.leftBodyClientWidth + 1, `${w}x${h} ${mode}: left panel overflow ${m.leftBodyScrollWidth}/${m.leftBodyClientWidth}`);
        assert.ok(m.rightBodyScrollWidth <= m.rightBodyClientWidth + 1, `${w}x${h} ${mode}: right panel overflow ${m.rightBodyScrollWidth}/${m.rightBodyClientWidth}`);
        assert.equal(m.clipped.length, 0, `${w}x${h} ${mode}: clipped controls ${JSON.stringify(m.clipped)}`);
        assert.equal(m.overlaps.length, 0, `${w}x${h} ${mode}: overlapping controls/labels ${JSON.stringify(m.overlaps)}`);
        assert.equal(m.disabled.length, 0, `${w}x${h} ${mode}: disabled/read-only controls ${JSON.stringify(m.disabled)}`);
        assert.equal(m.tabsStatusOverlap, false, `${w}x${h} ${mode}: tabs overlap status`);
        console.log(`LAYOUT_PASS ${w}x${h} ${mode} left=${m.leftBodyScrollWidth}/${m.leftBodyClientWidth} right=${m.rightBodyScrollWidth}/${m.rightBodyClientWidth} page=${m.pageScrollWidth}/${m.innerWidth}`);
        await cdp.screenshot(`layout_${w}x${h}_${mode}`);
      }
    }
    await cdp.send("Emulation.setDeviceMetricsOverride", { width: 1366, height: 768, deviceScaleFactor: 1, mobile: false });
  });

  await check("Canvas zoom, pan and cut replay controls remain functional after layout fixes", async () => {
    await cdp.evalExpr(`document.querySelector('[data-mode="replay"]').click()`);
    await sleep(200);
    await cdp.evalExpr(`document.getElementById("preset-a-3stage").click()`);
    await sleep(250);
    const initial = await cdp.evalExpr(`document.querySelector("#cut-svg > g")?.getAttribute("transform") || ""`);
    await cdp.evalExpr(`document.getElementById("btn-zoom-in").click()`);
    await sleep(80);
    const zoomed = await cdp.evalExpr(`document.querySelector("#cut-svg > g")?.getAttribute("transform") || ""`);
    assert.notEqual(zoomed, initial, "zoom-in must change the SVG transform");
    await cdp.evalExpr(`document.getElementById("btn-zoom-reset").click()`);
    await sleep(80);
    const reset = await cdp.evalExpr(`document.querySelector("#cut-svg > g")?.getAttribute("transform") || ""`);
    assert.equal(reset, initial, "zoom reset must restore the initial SVG transform");
    await cdp.evalExpr(`(() => {
      const vp = document.getElementById("canvas-viewport");
      const r = vp.getBoundingClientRect();
      vp.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true, clientX: r.left + 80, clientY: r.top + 80 }));
      window.dispatchEvent(new PointerEvent("pointermove", { bubbles: true, clientX: r.left + 160, clientY: r.top + 130 }));
      window.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    })()`);
    await sleep(80);
    const panned = await cdp.evalExpr(`document.querySelector("#cut-svg > g")?.getAttribute("transform") || ""`);
    assert.notEqual(panned, reset, "pointer pan must change the SVG transform");
    await cdp.evalExpr(`document.getElementById("btn-zoom-reset").click()`);
    await cdp.evalExpr(`document.getElementById("btn-step-start").click()`);
    await sleep(80);
    assert.equal(await cdp.evalExpr(`document.getElementById("step-indicator").textContent`), "Step 0 / 6");
    await cdp.evalExpr(`document.getElementById("btn-step-next").click()`);
    await sleep(80);
    assert.equal(await cdp.evalExpr(`document.getElementById("step-indicator").textContent`), "Step 1 / 6");
    await cdp.evalExpr(`document.getElementById("btn-step-end").click()`);
    await sleep(80);
    assert.equal(await cdp.evalExpr(`document.getElementById("step-indicator").textContent`), "Step 6 / 6");
  });

  await check("Pending or rejected edits cannot export earlier JSON or SVG", async () => {
    const rows = await cdp.evalExpr(`(() => {
      const q = s => document.querySelector(s);
      const type = (s, value) => {
        q(s).value = value;
        q(s).dispatchEvent(new Event("input", { bubbles: true }));
      };
      const snapshot = () => ({
        badge: q("#valid-badge").textContent,
        blocked: q("#btn-download-svg").disabled && q("#btn-download-json").disabled,
      });
      const rows = [];
      for (const [mode, field, run] of [
        ["replay", "#in-bw", "#btn-run-single"],
        ["remnant", "#rem-min-w", "#btn-run-remnant"],
        ["compare", "#cmp-e-p1w", "#btn-cmp-run-e"],
      ]) {
        q('[data-mode="' + mode + '"]').click();
        q("#btn-reset-demo").click();
        if (mode === "compare") q("#btn-ds-e").click();
        const original = q(field).value;
        type(field, "1.5");
        const edit = snapshot();
        q(run).click();
        const rejected = snapshot();
        type(field, mode === "remnant" ? "50" : original);
        if (mode === "remnant") q("button[data-stock-id]").click();
        if (mode === "compare") q("button[data-right-strat]").click();
        const browse = snapshot();
        const preserved = q(field).value;
        q(run).click();
        rows.push({ mode, edit, rejected, browse, preserved, ready: !q("#btn-download-json").disabled });
      }
      return rows;
    })()`);
    for (const row of rows) {
      for (const status of [row.edit, row.rejected, row.browse]) {
        assert.ok(status.blocked && !status.badge.includes("PASS"), row.mode);
      }
      assert.equal(row.rejected.badge, "输入非法");
      if (row.mode === "remnant") assert.equal(row.preserved, "50");
      assert.ok(row.ready);
    }
  });

  await check("Case E direction changes validate and use the visible width", async () => {
    const result = await cdp.evalExpr(`(() => {
      const width = document.querySelector("#cmp-e-p1w");
      const direction = document.querySelector("#cmp-cut-strat");
      const setDirection = (value) => {
        direction.value = value;
        direction.dispatchEvent(new Event("change", { bubbles: true }));
      };
      width.value = "x";
      setDirection("horizontal-first");
      const rejected = document.querySelector("#btn-download-json").disabled;
      width.value = "3000";
      setDirection("vertical-first");
      const current = () => JSON.stringify(window.__PANELSAW_DEBUG__.lastResult);
      const bySelection = current();
      document.querySelector("#btn-cmp-run-e").click();
      const equal = bySelection === current();
      const aborted = window.__PANELSAW_DEBUG__.lastResult.comparison.strategies.every(s => s.aborted);
      document.querySelector("#btn-cmp-reset-600").click();
      return { rejected, equal, aborted, restored: document.querySelector("#valid-badge").textContent };
    })()`);
    assert.ok(result.rejected && result.aborted && result.equal);
    assert.match(result.restored, /PASS/);
  });

  await check("Mode tabs support manual keyboard activation and named fields", async () => {
    const press = async (key, windowsVirtualKeyCode) => {
      for (const type of ["keyDown", "keyUp"]) {
        const text = type === "keyDown" && key === "Enter" ? "\r" : "";
        await cdp.send("Input.dispatchKeyEvent", { type, key, code: key, windowsVirtualKeyCode, text });
      }
    };
    await cdp.evalExpr('document.querySelector(".mode-tab.active").focus()');
    await press("Home", 36);
    assert.ok(await cdp.evalExpr('document.activeElement.dataset.mode === "replay" && document.querySelector("#cmp-e-p1w") !== null'));
    for (const mode of ["replay", "remnant", "compare", "conflict"]) {
      if (mode !== "replay") await press("ArrowRight", 39);
      await press("Enter", 13);
      const selected = await cdp.evalExpr(`(() => {
        const active = document.querySelector('.mode-tab[aria-selected="true"]');
        const panel = document.getElementById(active.getAttribute("aria-controls"));
        const named = [...panel.querySelectorAll("input, select")].every(e => e.labels.length || e.hasAttribute("aria-label"));
        return active === document.activeElement && named && panel.getAttribute("aria-labelledby") === active.id
          && document.querySelectorAll('.mode-tab[tabindex="0"]').length === 1 && active.dataset.mode;
      })()`);
      assert.equal(selected, mode);
    }
  });

  assert.equal(cdp.exceptions.length, 0, `Uncaught exceptions: ${cdp.exceptions.join("; ")}`);
  assert.equal(cdp.consoleErrors.length, 0, `Console errors: ${cdp.consoleErrors.join("; ")}`);
  console.log(`ALL_BROWSER_REGRESSIONS_PASSED=${passed} UNCAUGHT_EXCEPTIONS=0 CONSOLE_ERRORS=0`);
} finally {
  if (cdp) try { cdp.ws.close(); } catch (_) {}
  try { proc.kill(); } catch (_) {}
  server.close();
  await new Promise((r) => setTimeout(r, 300));
  try { fs.rmSync(userDataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 }); } catch (_) {}
}
