#!/usr/bin/env node
// Persistent automated CLI regression suite for PanelSaw Phase 3A / 3A.1.
// Uses isolated temporary copies in os.tmpdir() — never mutates repository examples.
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const cliJs = path.join(repoRoot, "_build", "js", "debug", "build", "cmd", "panelsaw", "panelsaw.js");
if (!fs.existsSync(cliJs)) {
  console.error("Missing compiled CLI artifact. Run `moon build --target js` first.");
  process.exit(1);
}

function sha256File(p) {
  return crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex");
}

function runCli(args, cwd = repoRoot) {
  return spawnSync(process.execPath, [cliJs, ...args], {
    cwd,
    encoding: "utf8",
  });
}

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "panelsaw-cli-reg-"));
let passed = 0;

function check(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS [${passed}] ${name}`);
}

try {
  check("an option following --output is never used as an implicit filename", () => {
    const args = ["plan", "--input", path.join(repoRoot, "examples/case_a_3stage_order.json"), "--output"];
    const r = runCli([...args, "--force"], tmpDir);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /Missing value for --output/);
    assert.equal(fs.existsSync(path.join(tmpDir, "--force")), false);
    const explicit = runCli([...args, "./--force"], tmpDir);
    assert.equal(explicit.status, 0);
    assert.equal(JSON.parse(fs.readFileSync(path.join(tmpDir, "--force"), "utf8")).kind, "single_board_plan");
  });

  check("failed output replacement leaves no intermediate plan on disk", () => {
    const dir = fs.mkdtempSync(path.join(tmpDir, "output-"));
    const target = path.join(dir, "existing");
    fs.mkdirSync(target);
    const r = runCli(["plan", "--input", "examples/case_a_3stage_order.json", "--output", target, "--force"]);
    assert.equal(r.status, 1);
    assert.equal(r.stdout, "");
    assert.equal(fs.statSync(target).isDirectory(), true);
    assert.deepEqual(fs.readdirSync(dir), ["existing"]);
  });

  check("a competing writer cannot replace a completed file without --force", () => {
    const dir = fs.mkdtempSync(path.join(tmpDir, "race-"));
    const target = path.join(dir, "result.json");
    const args = ["--input", "examples/case_a_3stage_order.json", "--output", target];
    // Schedule a second CLI after the first has created its temporary file.
    // Both writers use the real filesystem, including the final publication.
    const run = `
      const fs = require("node:fs");
      const { spawnSync } = require("node:child_process");
      const open = fs.openSync;
      fs.openSync = (file, flags, ...rest) => {
        const fd = open(file, flags, ...rest);
        if (flags === "wx" && file.endsWith(".tmp")) {
          fs.openSync = open;
          const plan = spawnSync(process.execPath, [process.argv[1], "plan", ...process.argv.slice(3)]);
          if (plan.status !== 0) throw new Error("competing plan failed");
          process.stdout.write(fs.readFileSync(process.argv.at(-1)));
        }
        return fd;
      };
      require(process.argv[1]);
    `;
    const check = spawnSync(process.execPath, ["-e", run, cliJs, "check", ...args],
      { cwd: repoRoot, encoding: "utf8" });
    assert.equal(check.status, 1);
    assert.match(check.stderr, /already exists/);
    assert.equal(JSON.parse(check.stdout).kind, "single_board_plan");
    assert.equal(fs.readFileSync(target, "utf8"), check.stdout);
    const original = sha256File(target);
    assert.equal(runCli(["check", ...args]).status, 1);
    assert.equal(sha256File(target), original);
    assert.equal(runCli(["check", ...args, "--force"]).status, 0);
    assert.equal(JSON.parse(fs.readFileSync(target, "utf8")).kind, "validation_report");
    assert.deepEqual(fs.readdirSync(dir), ["result.json"]);
  });

  check("an empty invocation shows help, an unknown command is a usage error", () => {
    const empty = runCli([]);
    const help = runCli(["--help"]);
    assert.equal(empty.status, 0);
    assert.equal(help.status, 0);
    assert.ok(help.stdout.length > 0);
    assert.equal(empty.stdout, help.stdout);
    assert.equal(runCli(["unknown-command"]).status, 1);
  });
  check("single-batch ranking describes validity before score and the final ID tie-break", () => {
    const r = runCli(["compare", "--input", "examples/case_c_compare_order.json"]);
    assert.equal(r.status, 0);
    assert.match(JSON.parse(r.stdout).ranking_rule, /^valid-first \(complete or partial\), BusinessScore.*strategy_id asc/);
  });
  // === 1. Cross-batch external authoritative order validation ===
  const ledgerPath = path.join(tmpDir, "case_b_ledger.json");
  const genB = runCli([
    "batch",
    "--input",
    "examples/case_b_cross_order.json",
    "--stock-strategy",
    "remnant-first",
    "--output",
    ledgerPath,
  ]);
  assert.equal(genB.status, 0, genB.stderr);

  check("batch --input original --plan ledger passes with external_authoritative_order", () => {
    const r = runCli(["batch", "--input", "examples/case_b_cross_order.json", "--plan", ledgerPath]);
    assert.equal(r.status, 0);
    const j = JSON.parse(r.stdout);
    assert.equal(j.is_valid, true);
    assert.equal(j.validation_scope, "external_authoritative_order");
  });

  check("batch --plan ledger alone explicitly reports ledger_internal_self_consistency_only", () => {
    const r = runCli(["batch", "--plan", ledgerPath]);
    assert.equal(r.status, 0);
    const j = JSON.parse(r.stdout);
    assert.equal(j.is_valid, true);
    assert.equal(j.validation_scope, "ledger_internal_self_consistency_only");
  });

  const baseOrderObj = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_b_cross_order.json"), "utf8"));

  check("batch --input (width 600->601) --plan old_ledger exits 2", () => {
    const mod = structuredClone(baseOrderObj);
    mod.batches[0].order.parts[0].width = 601;
    const p = path.join(tmpDir, "b_601.json");
    fs.writeFileSync(p, JSON.stringify(mod, null, 2));
    const r = runCli(["batch", "--input", p, "--plan", ledgerPath]);
    assert.equal(r.status, 2);
    const j = JSON.parse(r.stdout);
    assert.equal(j.is_valid, false);
    assert.equal(j.validation_scope, "external_authoritative_order");
  });

  check("batch --input (kerf 3->4) --plan old_ledger exits 2", () => {
    const mod = structuredClone(baseOrderObj);
    mod.batches[0].order.rules.kerf = 4;
    const p = path.join(tmpDir, "b_kerf4.json");
    fs.writeFileSync(p, JSON.stringify(mod, null, 2));
    const r = runCli(["batch", "--input", p, "--plan", ledgerPath]);
    assert.equal(r.status, 2);
    assert.equal(JSON.parse(r.stdout).is_valid, false);
  });

  check("batch --input (inventory width modified) --plan old_ledger exits 2", () => {
    const mod = structuredClone(baseOrderObj);
    mod.initial_inventory[0].width = 1200;
    const p = path.join(tmpDir, "b_inv.json");
    fs.writeFileSync(p, JSON.stringify(mod, null, 2));
    const r = runCli(["batch", "--input", p, "--plan", ledgerPath]);
    assert.equal(r.status, 2);
    assert.equal(JSON.parse(r.stdout).is_valid, false);
  });

  check("batch --input (batch deleted) --plan old_ledger exits 2", () => {
    const mod = structuredClone(baseOrderObj);
    mod.batches = [mod.batches[0]];
    const p = path.join(tmpDir, "b_del.json");
    fs.writeFileSync(p, JSON.stringify(mod, null, 2));
    const r = runCli(["batch", "--input", p, "--plan", ledgerPath]);
    assert.equal(r.status, 2);
    assert.equal(JSON.parse(r.stdout).is_valid, false);
  });

  check("batch --input (batch order swapped) --plan old_ledger exits 2", () => {
    const mod = structuredClone(baseOrderObj);
    mod.batches = [mod.batches[1], mod.batches[0]];
    const p = path.join(tmpDir, "b_swap.json");
    fs.writeFileSync(p, JSON.stringify(mod, null, 2));
    const r = runCli(["batch", "--input", p, "--plan", ledgerPath]);
    assert.equal(r.status, 2);
    assert.equal(JSON.parse(r.stdout).is_valid, false);
  });

  check("batch --input missing.json --plan ledger exits 1", () => {
    const r = runCli(["batch", "--input", path.join(tmpDir, "missing.json"), "--plan", ledgerPath]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /Cannot read input file/);
  });

  // === 2. Input file overwrite protection (SHA-256 verified) ===
  const copyOrder = path.join(tmpDir, "copy_order.json");
  fs.copyFileSync(path.join(repoRoot, "examples/case_b_cross_order.json"), copyOrder);
  const origOrderHash = sha256File(copyOrder);
  const origLedgerHash = sha256File(ledgerPath);

  check("batch refuses overwriting --input even with --force (SHA-256 unchanged)", () => {
    const r = runCli(["batch", "--input", copyOrder, "--plan", ledgerPath, "--output", copyOrder, "--force"]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /same file as an input path/);
    assert.equal(sha256File(copyOrder), origOrderHash);
  });

  check("batch refuses overwriting --plan even with --force (SHA-256 unchanged)", () => {
    const r = runCli(["batch", "--input", copyOrder, "--plan", ledgerPath, "--output", ledgerPath, "--force"]);
    assert.equal(r.status, 1);
    assert.equal(sha256File(ledgerPath), origLedgerHash);
  });

  if (process.platform === "win32") {
    check("Windows case-alias overwrite of --input is rejected (SHA-256 unchanged)", () => {
      const upperAlias = path.join(tmpDir, "COPY_ORDER.JSON");
      const r = runCli(["batch", "--input", copyOrder, "--plan", ledgerPath, "--output", upperAlias, "--force"]);
      assert.equal(r.status, 1);
      assert.equal(sha256File(copyOrder), origOrderHash);
    });
  }

  check("hardlink alias overwrite of --input is rejected (SHA-256 unchanged)", () => {
    const hl = path.join(tmpDir, "copy_order_hardlink.json");
    fs.linkSync(copyOrder, hl);
    const r = runCli(["batch", "--input", copyOrder, "--plan", ledgerPath, "--output", hl, "--force"]);
    assert.equal(r.status, 1);
    assert.equal(sha256File(copyOrder), origOrderHash);
  });

  // === 3. Strict UTF-8 decoding, BOM rejection, and valid U+FFFD preservation ===
  const baseA = fs.readFileSync(path.join(repoRoot, "examples/case_a_3stage_order.json"));
  const baseAText = baseA.toString("utf8");

  function writeReplacedPartId(filename, rawBytesForId) {
    const p = path.join(tmpDir, filename);
    const marker = Buffer.from('"P1"', "utf8");
    const idx = baseA.indexOf(marker);
    assert.ok(idx > 0);
    const out = Buffer.concat([
      baseA.subarray(0, idx + 1),
      rawBytesForId,
      baseA.subarray(idx + 3),
    ]);
    fs.writeFileSync(p, out);
    return p;
  }

  check("invalid UTF-8 byte 0xFF exits 1 with INVALID_UTF8 and creates no output", () => {
    const p = writeReplacedPartId("utf8_ff.json", Buffer.from([0x50, 0xff]));
    const out = path.join(tmpDir, "utf8_ff_out.json");
    const r = runCli(["plan", "--input", p, "--output", out]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /INVALID_UTF8/);
    assert.equal(fs.existsSync(out), false);
  });

  check("truncated multi-byte UTF-8 (E4 B8) exits 1 with INVALID_UTF8", () => {
    const p = writeReplacedPartId("utf8_trunc.json", Buffer.from([0x50, 0xe4, 0xb8]));
    const r = runCli(["check", "--input", p]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /INVALID_UTF8/);
  });

  check("invalid continuation byte (C3 28) exits 1 with INVALID_UTF8", () => {
    const p = writeReplacedPartId("utf8_cont.json", Buffer.from([0x50, 0xc3, 0x28]));
    const r = runCli(["check", "--input", p]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /INVALID_UTF8/);
  });

  check("overlong UTF-8 encoding (C0 AF) exits 1 with INVALID_UTF8", () => {
    const p = writeReplacedPartId("utf8_overlong.json", Buffer.from([0x50, 0xc0, 0xaf]));
    const r = runCli(["check", "--input", p]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /INVALID_UTF8/);
  });

  check("UTF-8 BOM (EF BB BF) is explicitly rejected with UTF8_BOM_NOT_ALLOWED", () => {
    const p = path.join(tmpDir, "utf8_bom.json");
    fs.writeFileSync(p, Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), baseA]));
    const r = runCli(["check", "--input", p]);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /UTF8_BOM_NOT_ALLOWED/);
  });

  check("valid UTF-8 Chinese part ID succeeds and is preserved verbatim", () => {
    const p = path.join(tmpDir, "utf8_zh.json");
    fs.writeFileSync(p, baseAText.replace('"P1"', '"门板-甲1"'), "utf8");
    const r = runCli(["plan", "--input", p]);
    assert.equal(r.status, 0);
    assert.ok(r.stdout.includes("门板-甲1"));
  });

  check("valid UTF-8 encoded U+FFFD (EF BF BD) succeeds and is preserved verbatim", () => {
    const p = writeReplacedPartId("utf8_valid_fffd.json", Buffer.from([0x50, 0xef, 0xbf, 0xbd]));
    const r = runCli(["plan", "--input", p]);
    assert.equal(r.status, 0);
    assert.ok(r.stdout.includes("P\uFFFD"));
  });

  check("cross-batch check validates declarations without predicting future cuts", () => {
    const file = path.join(tmpDir, "cross_additions.json");
    const board = (id) => ({ ...baseOrderObj.initial_inventory[0], id, origin_board_id: id });
    const verify = (first, second, code, batch = "ORDER-B", opening = baseOrderObj.initial_inventory) => {
      const doc = structuredClone(baseOrderObj);
      doc.initial_inventory = opening;
      doc.batches[0].added_new_boards = first;
      doc.batches[1].added_new_boards = second;
      // The first order cannot be filled. Static checks still apply to the second.
      doc.batches[0].order.parts[0].width = 5000;
      fs.writeFileSync(file, JSON.stringify(doc));
      const r = runCli(["check", "--input", file]);
      assert.equal(r.status, code ? 2 : 0, r.stderr || r.stdout);
      const report = JSON.parse(r.stdout);
      assert.equal(report.is_valid, !code);
      if (code) assert.ok(report.result.issues.some(
        (i) => i.code === code && (batch === null || i.batch_id === batch)), r.stdout);
    };
    const x = board("X");
    verify([x], [board("Y")], null);
    verify([], [{ ...x, width: 0 }], "InvalidStockItem");
    verify([], [{ ...x, status: "consumed" }], "StockStateMismatch");
    verify([], [{ ...x, origin_board_id: "OTHER" }], "LineageOriginMismatch");
    verify([], [board("B1")], "DuplicateStockId");
    verify([], [x, x], "DuplicateStockId");
    verify([x], [x], "DuplicateStockId");
    const rem = { ...board("R"), kind: "reusable_remnant", parent_stock_id: "X",
      origin_board_id: "X", source_node_id: 2, is_trimmed: true };
    verify([], [rem], "StockStateMismatch");
    verify([], [], null, null, [rem]);
    verify([], [x], "ParentStillAvailable", null, [rem]);
  });

  check("check reports order input scope for valid and invalid orders", () => {
    const paths = ["case_a_3stage_order.json", "case_c_compare_order.json", "case_b_cross_order.json"];
    for (const name of paths) {
      const doc = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples", name), "utf8"));
      const file = path.join(tmpDir, "scope-" + name);
      for (const valid of [true, false]) {
        if (!valid) (doc.parts || doc.order?.parts || doc.batches[0].order.parts)[0].width = 0;
        fs.writeFileSync(file, JSON.stringify(doc));
        const r = runCli(["check", "--input", file]);
        assert.equal(r.status, valid ? 0 : 2, r.stderr || r.stdout);
        const j = JSON.parse(r.stdout);
        assert.equal(j.target_kind, doc.kind);
        assert.equal(j.validation_scope, "order_input_only");
        assert.equal(j.is_valid, valid);
        assert.equal(j.conclusion_scope, valid ? "order_input_valid_feasibility_unproven" : "order_input_invalid_feasibility_unproven");
      }
    }
  });

  check("duplicate batch IDs reject empty operations and ledgers; part IDs remain batch-local", () => {
    const order = structuredClone(baseOrderObj);
    const file = path.join(tmpDir, "duplicate-batch.json");
    order.batches[1].order.batch_id = order.batches[0].order.batch_id;
    for (const empty of [false, true]) {
      if (empty) for (const batch of order.batches) batch.order.parts = [];
      fs.writeFileSync(file, JSON.stringify(order));
      for (const command of ["check", "batch", "compare"]) {
        const r = runCli([command, "--input", file]);
        assert.equal(r.status, 1, r.stderr || r.stdout);
        assert.match(r.stderr, /batches\[1\]\.order\.batch_id/);
      }
    }
    const ledger = JSON.parse(fs.readFileSync(ledgerPath, "utf8"));
    ledger.batches[1].order.batch_id = ledger.batches[0].order.batch_id;
    const invalidLedger = path.join(tmpDir, "duplicate-ledger.json");
    fs.writeFileSync(invalidLedger, JSON.stringify(ledger));
    for (const input of [[], ["--input", "examples/case_b_cross_order.json"]]) {
      const r = runCli(["batch", "--plan", invalidLedger, ...input]);
      assert.equal(r.status, 1, r.stderr || r.stdout);
      assert.match(r.stderr, /batches\[1\]\.order\.batch_id/);
    }
    const control = structuredClone(baseOrderObj);
    control.batches[1].order.parts[0].id = control.batches[0].order.parts[0].id;
    fs.writeFileSync(file, JSON.stringify(control));
    for (const command of ["check", "batch", "compare"]) {
      const r = runCli([command, "--input", file]);
      assert.equal(r.status, 0, r.stderr || r.stdout);
    }
  });

  // === 4. True cross-batch 3-strategy compare ===
  check("compare on cross_batch_order computes exact cross-batch utilization without double-counting internal remnants", () => {
    const r = runCli(["compare", "--input", "examples/case_e_cross_batch_compare.json"]);
    assert.equal(r.status, 0);
    const j = JSON.parse(r.stdout);
    assert.equal(j.kind, "cross_batch_strategy_comparison");
    assert.match(j.ranking_rule, /^valid-first \(sequence\), BusinessScore.*strategy_id asc/);
    assert.equal(j.batch_count, 2);
    assert.equal(j.best_strategy_id, "RemnantFirst+VerticalFirst");
    const rem = j.strategies.find((s) => s.stock_strategy === "remnant-first");
    const nsf = j.strategies.find((s) => s.stock_strategy === "new-first");
    assert.ok(rem && nsf);
    assert.equal(rem.consumed_new_board_area, "500000");
    assert.equal(rem.processed_material_area, "698500");
    assert.equal(rem.external_input_material_area, "500000");
    assert.equal(rem.cross_batch_utilization, "0.9000");
    assert.equal(rem.area_balance_error, "0");
    assert.equal(rem.batches.length, 2);
    assert.equal(nsf.consumed_new_board_area, "1000000");
    assert.equal(nsf.external_input_material_area, "1000000");
    assert.equal(nsf.cross_batch_utilization, "0.4500");
    assert.equal(nsf.area_balance_error, "0");
  });

  console.log(`ALL_CLI_REGRESSIONS_PASSED=${passed}`);
} finally {
  fs.rmSync(tmpDir, { recursive: true, force: true });
}
