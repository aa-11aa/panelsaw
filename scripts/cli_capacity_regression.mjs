#!/usr/bin/env node
// Phase 6B.2.2 capacity regression for the 4 MiB input/read limit and compact
// plan output. It intentionally does not modify the public 4 MiB input limit.
// The test generates its own synthetic orders and uses temporary files only.
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const cli = path.join(repoRoot, "_build", "js", "debug", "build", "cmd", "panelsaw", "panelsaw.js");
if (!fs.existsSync(cli)) {
  console.error("Missing CLI build. Run `moon build --target js` first.");
  process.exit(1);
}
const work = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-capacity-"));
const MAX = 4_194_304;
let passed = 0;
function ck(name, fn) {
  fn();
  passed += 1;
  console.log(`CAPACITY_PASS [${passed}] ${name}`);
}
function run(args, timeoutMs = 180000) {
  return spawnSync(process.execPath, [cli, ...args], { cwd: repoRoot, encoding: "utf8", timeout: timeoutMs, maxBuffer: 128 * 1024 * 1024 });
}
function write(file, data) { fs.writeFileSync(file, data); return file; }
function writePadded(file, base, size) {
  const buf = Buffer.from(base, "utf8");
  assert.ok(buf.length <= size, `base ${buf.length} > requested ${size}`);
  const out = Buffer.alloc(size, 0x20);
  buf.copy(out);
  fs.writeFileSync(file, out);
  assert.equal(fs.statSync(file).size, size);
  return file;
}
function roundedOrder(n, type) {
  const board = { width: 2440, height: 1220 };
  const parts = [];
  for (let i = 0; i < n; i += 1) {
    const width = type === "regular" ? 100 : 50 + (i * 37 % 251);
    const height = type === "regular" ? 50 : 50 + (i * 53 % 251);
    parts.push({ id: `C${n}-P${String(i + 1).padStart(6, "0")}`, width, height, allow_rotate: false, material: "CAP", thickness: 1 });
  }
  const totalArea = parts.reduce((s, p) => s + p.width * p.height, 0);
  const count = Math.max(2, Math.ceil(totalArea / (board.width * board.height * 0.65)) + 2);
  const inventory = Array.from({ length: count }, (_, i) => ({ id: `C${n}-B${String(i + 1).padStart(4, "0")}`, kind: "new_board", origin_board_id: `C${n}-B${String(i + 1).padStart(4, "0")}`, source_batch_id: "INITIAL", width: board.width, height: board.height, material: "CAP", thickness: 1 }));
  return { schema_version: 1, kind: "multi_board_order", opening_inventory: inventory, added_new_boards: [], order: { batch_id: `CAP-${n}`, parts, rules: { kerf: 3, max_stages: 3 }, remnant_trim: { mode: "no_retrim" }, recovery: { min_width: 100, min_height: 100, min_area: "0", allow_swap_dimensions: false } } };
}
try {
  // 1. --compact preserves the full plan JSON semantics on a small plan.
  const smallOut = path.join(work, "small-pretty.json");
  const smallCompact = path.join(work, "small-compact.json");
  let r = run(["plan", "--input", "examples/case_a_3stage_order.json", "--cut-strategy", "vertical-first", "--output", smallOut]);
  assert.equal(r.status, 0, r.stderr);
  r = run(["plan", "--input", "examples/case_a_3stage_order.json", "--cut-strategy", "vertical-first", "--compact", "--output", smallCompact]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stderr, "");
  ck("--compact output parses to the same complete JSON as default output", () => {
    assert.deepEqual(JSON.parse(fs.readFileSync(smallCompact, "utf8")), JSON.parse(fs.readFileSync(smallOut, "utf8")));
    assert.ok(fs.statSync(smallCompact).size < fs.statSync(smallOut).size);
  });

  // 2. A 5000-part order produces a >4 MiB pretty plan and a <4 MiB compact plan.
  const order5000 = path.join(work, "order5000.json");
  write(order5000, JSON.stringify(roundedOrder(5000, "regular")));
  const pretty5000 = path.join(work, "plan5000-pretty.json");
  const compact5000 = path.join(work, "plan5000-compact.json");
  r = run(["plan", "--input", order5000, "--cut-strategy", "vertical-first", "--stock-strategy", "remnant-first", "--output", pretty5000]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(fs.statSync(pretty5000).size > MAX, `expected pretty >4MiB, got ${fs.statSync(pretty5000).size}`);
  assert.match(r.stderr, /exceeds the 4,194,304-byte CLI --plan read limit/);
  assert.match(r.stderr, /--compact/);
  r = run(["plan", "--input", order5000, "--cut-strategy", "vertical-first", "--stock-strategy", "remnant-first", "--compact", "--output", compact5000]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stderr, "");
  ck("5000-part generated plan: pretty >4 MiB warns, compact is <4 MiB, same JSON", () => {
    assert.equal(r.stderr, "");
    assert.ok(fs.statSync(compact5000).size <= MAX, `compact size ${fs.statSync(compact5000).size}`);
    assert.deepEqual(JSON.parse(fs.readFileSync(compact5000, "utf8")), JSON.parse(fs.readFileSync(pretty5000, "utf8")));
  });

  // 3. The compact 5000-part plan can be re-read by the unmodified 4 MiB validate entry.
  r = run(["validate", "--input", order5000, "--plan", compact5000]);
  const v5000 = JSON.parse(r.stdout);
  ck("compact 5000-part plan passes validate --plan with the 4 MiB limit", () => {
    assert.equal(r.status, 0, r.stderr);
    assert.equal(v5000.is_valid, true);
    assert.equal(v5000.result.is_valid, true);
    assert.equal(v5000.result.area_balance_error, "0");
    assert.equal(v5000.result.recomputed_stats.delivered_part_count, 5000);
    assert.equal(v5000.result.recomputed_stats.unplaced_part_count, 0);
  });
  const prettyValidate = run(["validate", "--input", order5000, "--plan", pretty5000]);
  ck("pretty 5000-part plan remains rejected by the 4 MiB read limit (not silently accepted)", () => {
    assert.equal(prettyValidate.status, 1);
    assert.match(prettyValidate.stderr, /FILE_TOO_LARGE/);
  });

  // 4. Exact raw-byte boundary for an odd-sized order (4194303/4194304/4194305).
  const baseOrder = fs.readFileSync(path.join(repoRoot, "examples", "case_a_3stage_order.json"), "utf8");
  const orderBoundary = {};
  for (const size of [MAX - 1, MAX, MAX + 1]) orderBoundary[size] = writePadded(path.join(work, `order-${size}.json`), baseOrder, size);
  const oMinus = run(["check", "--input", orderBoundary[MAX - 1]]);
  const oExact = run(["check", "--input", orderBoundary[MAX]]);
  const oPlus = run(["check", "--input", orderBoundary[MAX + 1]]);
  ck("order file raw-byte boundary 4194303/4194304/4194305", () => {
    assert.equal(oMinus.status, 0, oMinus.stderr);
    assert.equal(oExact.status, 0, oExact.stderr);
    assert.equal(oPlus.status, 1);
    assert.match(oPlus.stderr, /FILE_TOO_LARGE/);
  });

  // 5. Exact raw-byte boundary for a valid plan passed via --plan.
  const basePlan = fs.readFileSync(smallOut, "utf8");
  const planBoundary = {};
  for (const size of [MAX - 1, MAX, MAX + 1]) planBoundary[size] = writePadded(path.join(work, `plan-${size}.json`), basePlan, size);
  const pMinus = run(["validate", "--input", "examples/case_a_3stage_order.json", "--plan", planBoundary[MAX - 1]]);
  const pExact = run(["validate", "--input", "examples/case_a_3stage_order.json", "--plan", planBoundary[MAX]]);
  const pPlus = run(["validate", "--input", "examples/case_a_3stage_order.json", "--plan", planBoundary[MAX + 1]]);
  ck("--plan raw-byte boundary 4194303/4194304/4194305", () => {
    assert.equal(pMinus.status, 0, pMinus.stderr);
    assert.equal(pExact.status, 0, pExact.stderr);
    assert.equal(pPlus.status, 1);
    assert.match(pPlus.stderr, /FILE_TOO_LARGE/);
  });

  // 6. MAX_PARTS=10000 regular order: compact output can still exceed 4 MiB;
  // it must warn, preserve the full plan, and not be mislabeled as readable.
  const order10000 = path.join(work, "order10000.json");
  write(order10000, JSON.stringify(roundedOrder(10000, "regular")));
  const compact10000 = path.join(work, "plan10000-compact.json");
  r = run(["plan", "--input", order10000, "--cut-strategy", "vertical-first", "--stock-strategy", "remnant-first", "--compact", "--output", compact10000]);
  const compact10000Size = fs.statSync(compact10000).size;
  ck("10000-part compact plan still exceeds 4 MiB: warning + no truncation + validate rejects", () => {
    assert.equal(r.status, 0, r.stderr);
    assert.ok(compact10000Size > MAX, `expected compact >4MiB, got ${compact10000Size}`);
    assert.match(r.stderr, /still exceeds the 4,194,304-byte CLI --plan read limit/);
    assert.match(r.stderr, /without truncation/);
    const v = run(["validate", "--input", order10000, "--plan", compact10000]);
    assert.equal(v.status, 1);
    assert.match(v.stderr, /FILE_TOO_LARGE/);
  });

  // 7. The reviewer's exact boundary: compact plan content is 4,194,304 bytes.
  //    --output writes exactly that and must not warn; stdout adds its final LF
  //    (4,194,305 actual bytes) and must warn even though the in-memory JSON
  //    string alone is exactly at the limit.
  const longId = "X".repeat(4_193_357);
  const boundaryOrder = { schema_version: 1, kind: "single_board_order", board: { width: 100, height: 100 }, rules: { kerf: 0, max_stages: 2 }, parts: [{ id: longId, width: 100, height: 100, allow_rotate: false }] };
  const boundaryOrderPath = write(path.join(work, "boundary-order.json"), JSON.stringify(boundaryOrder));
  const boundaryOut = path.join(work, "boundary-out.json");
  r = run(["plan", "--input", boundaryOrderPath, "--compact", "--output", boundaryOut]);
  ck("exact 4,194,304-byte compact file writes silently and is readable", () => {
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stderr, "");
    assert.equal(fs.statSync(boundaryOut).size, MAX);
    const v = run(["validate", "--input", boundaryOrderPath, "--plan", boundaryOut]);
    assert.equal(v.status, 0, v.stderr);
  });
  const stdoutRun = spawnSync(process.execPath, [cli, "plan", "--input", boundaryOrderPath, "--compact"], { cwd: repoRoot, encoding: null, timeout: 180000, maxBuffer: 128 * 1024 * 1024 });
  const stdoutPlan = path.join(work, "boundary-stdout.json");
  if (stdoutRun.stdout) fs.writeFileSync(stdoutPlan, stdoutRun.stdout);
  ck("stdout trailing LF is counted: 4,194,305 actual bytes triggers warning", () => {
    assert.equal(stdoutRun.status, 0, stdoutRun.stderr?.toString?.() || "");
    assert.equal(stdoutRun.stdout.length, MAX + 1);
    assert.ok(fs.existsSync(stdoutPlan));
    assert.equal(fs.statSync(stdoutPlan).size, MAX + 1);
    assert.match(stdoutRun.stderr.toString(), /4194305 UTF-8 bytes/);
    assert.match(stdoutRun.stderr.toString(), /still exceeds the 4,194,304-byte CLI --plan read limit/);
    const v = run(["validate", "--input", boundaryOrderPath, "--plan", stdoutPlan]);
    assert.equal(v.status, 1);
    assert.match(v.stderr, /FILE_TOO_LARGE/);
  });

  console.log(`ALL_CAPACITY_REGRESSIONS_PASSED=${passed}`);
} finally {
  try { fs.rmSync(work, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); } catch (_) {}
}
