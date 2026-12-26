#!/usr/bin/env node
// Phase 6B.2.5 independent stock-provenance reference model.
//
// The expected answer is computed by the small explicit model below, not by
// tools of the production validator. The production check command is invoked
// only to observe actual behavior. All generated cases isolate provenance:
// material/thickness/grain are constant, stock IDs are unique, actual parents
// are Consumed, and no current-available area exists, so no other rule can
// determine the expected result.
import assert from "node:assert/strict";
import crypto from "node:crypto";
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
const jsonArg = process.argv.indexOf("--json");
const jsonOut = jsonArg >= 0 ? path.resolve(process.argv[jsonArg + 1]) : null;
const work = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-provenance-model-"));

const BOARD_CONFIGS = [
  { name: "none", actual: [] },
  { name: "B1", actual: ["B1"] },
  { name: "both", actual: ["B1", "B2"] },
];
const ORIGINS = ["B1", "B2"];
const PARENTS = ["B1", "B2", "M1", "M2", "R1", "R2"];

function newBoard(id) {
  return { id, kind: "new_board", origin_board_id: id, source_batch_id: "INITIAL", width: 1000, height: 500, material: "OAK", thickness: 18, grain: "none", status: "consumed" };
}
function remnant(id, node, origin, parent) {
  return { id, kind: "reusable_remnant", origin_board_id: origin, source_batch_id: "PRIOR", width: 397, height: 500, material: "OAK", thickness: 18, grain: "none", parent_stock_id: parent, source_node_id: node, is_trimmed: true, status: "consumed" };
}
function orderFor() {
  return {
    schema_version: 1,
    kind: "multi_board_order",
    opening_inventory: [],
    added_new_boards: [],
    order: {
      batch_id: "T",
      parts: [{ id: "Q", width: 397, height: 500, allow_rotate: false, material: "OAK", thickness: 18, grain: "none" }],
      rules: { kerf: 3, max_stages: 2 },
      remnant_trim: { mode: "no_retrim" },
      recovery: { min_width: 100, min_height: 100, min_area: "0", allow_swap_dimensions: false },
    },
  };
}

/**
 * Independent reference model. It knows only:
 *  - actual stock IDs belong to the origin declared on their row (NewBoard is self);
 *  - any origin_board_id is a root and belongs to itself;
 *  - a parent_stock_id belongs to the same origin as its child;
 *  - actual parent edges must be acyclic (a self-parent is a cycle).
 * Missing nodes are represented by symbolic IDs, exactly as their references
 * appear; no historical dimensions or tree shapes are invented.
 */
function referenceValid(actualBoards, r1Origin, r1Parent, r2Origin, r2Parent) {
  const actual = new Map();
  for (const b of actualBoards) actual.set(b, { origin: b, parent: null, remnant: false });
  actual.set("R1", { origin: r1Origin, parent: r1Parent, remnant: true });
  actual.set("R2", { origin: r2Origin, parent: r2Parent, remnant: true });
  const originOf = new Map();
  function assign(id, origin) {
    if (originOf.has(id)) return originOf.get(id) === origin;
    originOf.set(id, origin);
    return true;
  }
  for (const [id, rec] of actual) {
    if (!assign(id, rec.origin)) return false;
    if (!assign(rec.origin, rec.origin)) return false; // origin board is its own root
    if (rec.parent !== null) {
      if (rec.parent === id) return false; // self parent / direct cycle
      if (!assign(rec.parent, rec.origin)) return false; // parent belongs to child's origin
    }
  }
  for (const [id, rec] of actual) {
    if (!rec.remnant) continue;
    let cur = id;
    const seen = new Set();
    while (actual.has(cur)) {
      if (seen.has(cur)) return false;
      seen.add(cur);
      const p = actual.get(cur).parent;
      if (p === null || !actual.has(p)) break;
      cur = p;
    }
  }
  return true;
}

function makeCase(boardCfg, o1, p1, o2, p2, reversed) {
  const items = [];
  for (const b of boardCfg.actual) items.push(newBoard(b));
  // Isolate the role oracle from positive-cut shrinkage on known edges.
  items.push({ ...remnant("R1", 2, o1, p1), width: p1 === "R2" ? 396 : 397 });
  items.push({ ...remnant("R2", 3, o2, p2), width: p2 === "R1" ? 396 : 397 });
  if (reversed) items.reverse();
  const doc = orderFor();
  doc.opening_inventory = items;
  return { doc, expected: referenceValid(boardCfg.actual, o1, p1, o2, p2) };
}

function actualValid(doc) {
  const file = path.join(work, "case.json");
  fs.writeFileSync(file, JSON.stringify(doc));
  const r = spawnSync(process.execPath, [cli, "check", "--input", file], { encoding: "utf8", timeout: 180000, maxBuffer: 16 * 1024 * 1024 });
  if (r.status !== 0 && r.status !== 2) throw new Error(`CLI check unexpected exit ${r.status}: ${r.stderr}`);
  let parsed = null;
  try { parsed = JSON.parse(r.stdout); } catch (_) {}
  return { valid: r.status === 0 && parsed?.is_valid === true, status: r.status, codes: parsed?.result?.issues?.map((i) => i.code) ?? [] };
}

const cases = [];
for (const boardCfg of BOARD_CONFIGS) {
  for (const o1 of ORIGINS) {
    for (const p1 of PARENTS) {
      for (const o2 of ORIGINS) {
        for (const p2 of PARENTS) {
          cases.push({ boardCfg: boardCfg.name, o1, p1, o2, p2 });
        }
      }
    }
  }
}
const stats = {
  model: "independent stock-provenance role constraints (actual entities + symbolic missing nodes)",
  boards: BOARD_CONFIGS.map((x) => x.name),
  origins: ORIGINS,
  parents: PARENTS,
  generated_cases: cases.length,
  order_variants_per_case: 2,
  evaluations: cases.length * 2,
  expected_valid: 0,
  expected_invalid: 0,
  false_accepts: 0,
  false_rejects: 0,
  order_differences: 0,
  cases_with_false_accept: [],
  cases_with_false_reject: [],
  cases_with_order_difference: [],
};
try {
  for (const c of cases) {
    const boardCfg = BOARD_CONFIGS.find((x) => x.name === c.boardCfg);
    const fwd = makeCase(boardCfg, c.o1, c.p1, c.o2, c.p2, false);
    const rev = makeCase(boardCfg, c.o1, c.p1, c.o2, c.p2, true);
    assert.equal(fwd.expected, rev.expected);
    const actualFwd = actualValid(fwd.doc);
    const actualRev = actualValid(rev.doc);
    if (fwd.expected) stats.expected_valid += 1; else stats.expected_invalid += 1;
    const anyFalseAccept = (!fwd.expected && (actualFwd.valid || actualRev.valid));
    const anyFalseReject = (fwd.expected && (!actualFwd.valid || !actualRev.valid));
    if (anyFalseAccept) {
      stats.false_accepts += 1;
      if (stats.cases_with_false_accept.length < 10) stats.cases_with_false_accept.push({ ...c, actual_fwd: actualFwd, actual_rev: actualRev });
    }
    if (anyFalseReject) {
      stats.false_rejects += 1;
      if (stats.cases_with_false_reject.length < 10) stats.cases_with_false_reject.push({ ...c, actual_fwd: actualFwd, actual_rev: actualRev });
    }
    if (actualFwd.valid !== actualRev.valid) {
      stats.order_differences += 1;
      if (stats.cases_with_order_difference.length < 10) stats.cases_with_order_difference.push({ ...c, actual_fwd: actualFwd, actual_rev: actualRev });
    }
  }
  stats.digest = crypto.createHash("sha256").update(JSON.stringify(stats)).digest("hex");
  console.log(JSON.stringify(stats, null, 2));
  if (jsonOut) {
    fs.mkdirSync(path.dirname(jsonOut), { recursive: true });
    fs.writeFileSync(jsonOut, JSON.stringify(stats, null, 2));
  }
  assert.equal(stats.false_accepts, 0);
  assert.equal(stats.false_rejects, 0);
  assert.equal(stats.order_differences, 0);
  console.log(`ALL_PROVENANCE_MODEL_PASSED cases=${stats.generated_cases} evaluations=${stats.evaluations} valid=${stats.expected_valid} invalid=${stats.expected_invalid}`);
} finally {
  try { fs.rmSync(work, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); } catch (_) {}
}
