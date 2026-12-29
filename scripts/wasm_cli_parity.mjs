#!/usr/bin/env node
// Verifies 100% parity between the compiled browser MoonBit Wasm engine (web/dist/assets/web_bridge.wasm)
// and the compiled CLI (_build/js/debug/build/cmd/panelsaw/panelsaw.js) across Cases A, B, C, D, E,
// plus live parameter perturbations and Case E early-abort (P1=3000).
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const wasmPath = path.join(repoRoot, "web", "dist", "assets", "web_bridge.wasm");
const cliJs = path.join(repoRoot, "_build", "js", "debug", "build", "cmd", "panelsaw", "panelsaw.js");

assert.ok(fs.existsSync(wasmPath), "Missing web/dist/assets/web_bridge.wasm");
assert.ok(fs.existsSync(cliJs), "Missing compiled CLI panelsaw.js");

const wasmBytes = fs.readFileSync(wasmPath);
const wasmMod = await WebAssembly.compile(wasmBytes);
const wasmInst = await WebAssembly.instantiate(wasmMod, { spectest: { print_char: () => {} } });
const ex = wasmInst.exports;
if (typeof ex._start === "function") ex._start();

function callWasm(op, payload) {
  const s = typeof payload === "string" ? payload : JSON.stringify(payload);
  ex.in_reset();
  for (let i = 0; i < s.length; i += 1) ex.in_push_u16(s.charCodeAt(i));
  const n = ex.run_op(op);
  let out = "";
  for (let i = 0; i < n; i += 1) out += String.fromCharCode(ex.out_get_u16(i));
  return JSON.parse(out);
}

function callCli(args) {
  return spawnSync(process.execPath, [cliJs, ...args], { cwd: repoRoot, encoding: "utf8" });
}

let passed = 0;
function check(name, fn) {
  fn();
  passed += 1;
  console.log(`PARITY_PASS [${passed}] ${name}`);
}

// 1. Case A 3-stage parity
check("Case A (3-stage): Wasm vs CLI exact parity (status, cuts, tree, kerf, validation)", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_a_3stage_order.json"), "utf8"));
  const w = callWasm(1, order);
  const c = callCli(["plan", "--input", "examples/case_a_3stage_order.json", "--cut-strategy", "vertical-first"]);
  assert.equal(c.status, 0);
  const cj = JSON.parse(c.stdout);
  assert.deepEqual(w.plan.plan, cj.plan);
  assert.equal(w.validation.is_valid, true);
  assert.equal(w.validation.result.area_balance_error, "0");
});

// 2. Case A 2-stage Partial parity
check("Case A (2-stage): Wasm vs CLI exact parity (Partial, unplaced parts, cuts)", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_a_2stage_order.json"), "utf8"));
  const w = callWasm(1, order);
  const c = callCli(["plan", "--input", "examples/case_a_2stage_order.json", "--cut-strategy", "vertical-first"]);
  assert.equal(c.status, 2);
  const cj = JSON.parse(c.stdout);
  assert.deepEqual(w.plan.plan, cj.plan);
  assert.equal(w.plan.plan.status, "partial");
});

// 3. Case B cross-order remnant reuse parity
check("Case B (cross-order): Wasm vs CLI exact ledger, lineage, and 0 mm² conservation", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_b_cross_order.json"), "utf8"));
  const w = callWasm(7, order);
  const c = callCli(["batch", "--input", "examples/case_b_cross_order.json", "--stock-strategy", "remnant-first"]);
  assert.equal(c.status, 0);
  const cj = JSON.parse(c.stdout);
  assert.deepEqual(w.execution.ledger.batches, cj.batches);
  assert.equal(w.execution.validation.is_valid, true);
  assert.equal(w.execution.validation.result.area_balance_error, "0");
});

// 4. Case C single-batch 3-strategy compare parity
check("Case C (single-batch compare): Wasm vs CLI exact ranking and metrics", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_c_compare_order.json"), "utf8"));
  const w = callWasm(6, order);
  const c = callCli(["compare", "--input", "examples/case_c_compare_order.json"]);
  assert.equal(c.status, 0);
  const cj = JSON.parse(c.stdout);
  assert.deepEqual(w.comparison, cj);
});

// 5. Case E cross-batch 3-strategy compare parity
check("Case E (cross-batch compare): Wasm vs CLI exact 90% vs 45% utilization and ranking", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_e_cross_batch_compare.json"), "utf8"));
  const w = callWasm(8, order);
  const c = callCli(["compare", "--input", "examples/case_e_cross_batch_compare.json"]);
  assert.equal(c.status, 0);
  const cj = JSON.parse(c.stdout);
  assert.deepEqual(w.comparison, cj);
  const rem = w.comparison.strategies.find((s) => s.stock_strategy === "remnant-first");
  assert.equal(rem.external_input_material_area, "500000");
  assert.equal(rem.cross_batch_utilization, "0.9000");
});

// 6. Case E early-abort boundary (P1 width = 3000)
check("Case E early-abort (P1=3000): reports planned=2, executed=1, failed=XB-1, skipped=[XB-2], best=null", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_e_cross_batch_compare.json"), "utf8"));
  order.batches[0].order.parts[0].width = 3000;
  const w = callWasm(8, order);
  assert.equal(w.ok, true);
  assert.equal(w.comparison.best_strategy_id, null);
  for (const s of w.comparison.strategies) {
    assert.equal(s.planned_batch_count, 2);
    assert.equal(s.executed_batch_count, 1);
    assert.equal(s.aborted, true);
    assert.equal(s.failed_batch_id, "XB-1");
    assert.deepEqual(s.skipped_batch_ids, ["XB-2"]);
  }
});

// 7. Case D both conflicts parity
check("Case D (InvalidCutPosition & StageDirectionMismatch): Wasm vs CLI exact diagnostics", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_unexecutable_order.json"), "utf8"));
  const cutPlan = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_through_cut_conflict_plan.json"), "utf8"));
  const stagePlan = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_unexecutable_plan.json"), "utf8"));

  const wCut = callWasm(9, `${JSON.stringify(order)}\u0000${JSON.stringify(cutPlan)}`);
  const cCut = callCli(["validate", "--input", "examples/case_d_unexecutable_order.json", "--plan", "examples/case_d_through_cut_conflict_plan.json"]);
  assert.equal(cCut.status, 2);
  assert.deepEqual(wCut.validation, JSON.parse(cCut.stdout));

  const wSt = callWasm(9, `${JSON.stringify(order)}\u0000${JSON.stringify(stagePlan)}`);
  const cSt = callCli(["validate", "--input", "examples/case_d_unexecutable_order.json", "--plan", "examples/case_d_unexecutable_plan.json"]);
  assert.equal(cSt.status, 2);
  assert.deepEqual(wSt.validation, JSON.parse(cSt.stdout));
});

// 8. Live perturbations via Wasm: kerf 3->5 and part width change
check("Wasm live perturbations: kerf 3->5 and part size drive real engine output changes", () => {
  const base = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_a_3stage_order.json"), "utf8"));
  const r1 = callWasm(1, base);
  const modK = structuredClone(base);
  modK.rules.kerf = 5;
  const r2 = callWasm(1, modK);
  assert.notEqual(r1.plan.plan.stats.kerf_loss, r2.plan.plan.stats.kerf_loss);
  const modP = structuredClone(base);
  modP.parts[0].width = 500;
  const r3 = callWasm(1, modP);
  assert.notEqual(r1.plan.plan.stats.parts_area, r3.plan.plan.stats.parts_area);
});

check("invalid multi-board planning preserves recomputed preflight diagnostics", () => {
  const order = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_c_compare_order.json"), "utf8"));
  const [parent] = order.opening_inventory;
  order.opening_inventory.push({
    ...parent, id: "REM-WITH-AVAILABLE-PARENT", kind: "reusable_remnant",
    parent_stock_id: parent.id, source_batch_id: "PAST", source_node_id: 2,
    width: 100, height: 100, is_trimmed: true,
  });
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-preflight-"));
  const input = path.join(dir, "order.json");
  fs.writeFileSync(input, JSON.stringify(order));
  try {
    const inspected = callCli(["check", "--input", input]);
    const planned = callCli(["plan", "--input", input]);
    const wasm = callWasm(4, order);
    assert.equal(inspected.status, 2);
    assert.equal(planned.status, 2);
    assert.equal(wasm.ok, true);
    const result = JSON.parse(planned.stdout);
    assert.equal(result.plan.status, "invalid_input");
    assert.equal(result.validation.issues[0].code, "ParentStillAvailable");
    assert.deepEqual(wasm.plan, result);
    assert.equal(wasm.validation.result.issues[0].code, "ParentStillAvailable");
    const comparison = callWasm(6, order);
    for (const detail of Object.values(comparison.details)) {
      assert.equal(detail.plan.validation.issues[0].code, "ParentStillAvailable");
    }
    assert.equal(JSON.parse(inspected.stdout).result.issues[0].code, "ParentStillAvailable");
  } finally {
    fs.unlinkSync(input);
    fs.rmdirSync(dir);
  }
});

check("order-bound replay distinguishes valid partial delivery from a complete cut", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-replay-"));
  const input = path.join(dir, "order.json");
  const plan = path.join(dir, "plan.json");
  const id = '未交付-β & "δ"';
  const single = {
    schema_version: 1, kind: "single_board_order", board: { width: 500, height: 300 },
    rules: { kerf: 3, max_stages: 2 },
    parts: [{ id: "full", width: 500, height: 300, allow_rotate: false }],
  };
  const multi = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_b_order_a.json"), "utf8"));
  const replay = () => callCli(["replay", "--input", input, "--plan", plan]);
  try {
    for (const [order, op] of [[single, 1], [multi, 4]]) {
      const parts = op === 1 ? order.parts : order.order.parts;
      const params = op === 1 ? [] : ["--stock-strategy", "remnant-first"];
      for (const partial of [false, true]) {
        if (partial) parts.push({ ...parts[0], id, width: 1200 });
        fs.writeFileSync(input, JSON.stringify(order));
        const generated = callCli(["plan", "--input", input, ...params]);
        assert.equal(generated.status, partial ? 2 : 0);
        fs.writeFileSync(plan, generated.stdout);
        const valid = replay();
        assert.equal(valid.status, 0);
        const doc = JSON.parse(valid.stdout);
        assert.deepEqual(doc.delivery, {
          status: partial ? "partial" : "complete",
          delivered_part_count: 1, requested_part_count: parts.length,
          unplaced_part_ids: partial ? [id] : [],
        });
        assert.deepEqual(callWasm(op, order).replay, doc);
        if (op === 1) {
          assert.equal(doc.replay.steps.length, 0);
          assert.deepEqual(callWasm(9, JSON.stringify(order) + "\0" + generated.stdout).replay, doc);
        }
        if (partial) {
          const altered = JSON.parse(generated.stdout);
          altered.plan.unplaced_part_ids = [];
          altered.plan.status = "complete";
          fs.writeFileSync(plan, JSON.stringify(altered));
          const invalid = replay();
          assert.equal(invalid.status, 2);
          assert.equal(JSON.parse(invalid.stdout).delivery, null);
        }
      }
    }
    const cross = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_b_cross_order.json"), "utf8"));
    const second = cross.batches[1].order.parts;
    second.push({ ...second[0], id, width: 1200 });
    const reports = callWasm(7, cross).execution.batch_replays;
    assert.equal(reports[0].delivery.status, "complete");
    assert.deepEqual(reports[1].delivery, {
      status: "partial", delivered_part_count: 1, requested_part_count: 2, unplaced_part_ids: [id],
    });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

console.log(`ALL_WASM_CLI_PARITY_PASSED=${passed}`);
