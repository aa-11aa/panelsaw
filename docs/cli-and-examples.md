# PanelSaw CLI & Judge Demo Examples Guide

## 1. Running the CLI

All CLI subcommands run via the MoonBit JS target on Node.js:

```bash
moon run --target js cmd/panelsaw -- --help
moon run --target js cmd/panelsaw -- --version
```

### Exit Codes

Repeated options are argument errors (exit 1), even when their values agree. Only `validate`, `svg`, `replay` and `batch` accept `--plan`. Use `check` for the order alone. Use `validate --input order.json --plan plan.json` to check a proposed cut plan against its order.

An empty argument, a value starting with `--`, `-h` or `-v` cannot stand in for a filename. For example, `--output --force` reports a missing path and writes nothing. Use an explicit path such as `--output ./--force` to write a file with that name.

Running the CLI without arguments prints the same help as `--help` and exits with code 0. An unknown command exits with code 1.

- `0`: Command succeeded under its own criteria (see below).
- `1`: CLI usage/argument error, missing/unreadable input file, output file already exists (without `--force`), input/output path collision, write failure, or JSON protocol parse/schema error.
- `2`: Planning missed complete delivery, comparison found no recommendable strategy, or an input check or independent validation failed.

After successful parsing and output writing, the command-specific criteria are:

- `plan` returns 0 for a complete, independently valid plan. `batch --input` without `--plan` returns 0 if every batch is complete and the sequence validates. Partial delivery returns 2.
- `compare` returns 0 if a strategy is recommended (`best_strategy_id` is present and non-null), even with unplaced parts. For complete delivery, check the recommended row's `unplaced_part_count` and, for cross-batch comparisons, batch statuses and `aborted`. No recommendation returns 2.
- `batch --plan` returns 0 if the ledger validates, including a valid partial ledger. With `--input` it checks against the external order. Without `--input` it checks internal ledger consistency. A successful check does not certify full delivery.
- `check`, `validate`, `svg`, and `replay` return 0 for a valid input or result as applicable, and 2 when the respective independent check fails.

### Safety Guarantees

- Data subcommands write JSON or SVG to stdout (or to the requested output file). Independent validation or incomplete planning may emit a structured report or an SVG marked INVALID and return exit code 2. Usage, I/O, and protocol errors go to stderr. `--help` and `--version` print human-readable text to stdout.
- `check` identifies the decoded order's actual kind and reports order-input validity with feasibility unproven. `validate` retains plan-level conclusions. The single-board replay JSON downloaded from the web workbench can be supplied directly to `validate --plan` alongside its corresponding order.
- Existing output files are never overwritten unless `--force` is explicitly passed.
- Output path pointing to ANY input file (`--input` or `--plan`) is strictly rejected BEFORE writing, **even when `--force` is passed** (resolving relative/absolute paths, Windows case aliases, symlinks/junctions, and hard links).
- Input files are read as raw bytes (4 MiB limit), reject UTF-8 BOM (`EF BB BF`), and use fatal UTF-8 decoding (rejecting invalid bytes instead of silently substituting `U+FFFD`).
- The CLI finishes writing a temporary sibling before publishing the output. By default it creates a hard link at the requested path so only one concurrent writer can claim a new name. On filesystems without hard links this returns an I/O error. Use stdout or choose a filesystem with hard-link support. Explicit `--force` uses atomic rename and permits replacement.
- `plan --compact` emits the same plan JSON without formatting whitespace; default `plan` output remains pretty JSON. Outputs larger than the 4 MiB `--plan` read limit are still written but produce a stderr warning; if the compact form still exceeds 4 MiB the warning says so and the content is not truncated. A generated plan must fit the 4 MiB `--plan` limit to be re-read by `validate/svg/replay/batch`.
- `check` on a `multi_board_order` validates the opening inventory, each added new board, and the post-admission inventory consistency (so a new board cannot neutralize an existing historical-remnant conflict). It does not run the planner.
- SVG rendering keeps the JSON identifiers unchanged and displays XML-1.0-invalid control scalars as deterministic visible `\u{...}` escapes, so successful SVG exports remain parseable XML.

## 2. Reproducible Demo Workflows

An empty `cross_batch_order.batches` array is a valid CLI no-op when the initial inventory passes validation. The browser workbench requires a nonempty sequence with a nonempty parts array per batch. For `remnant_trim.mode = "explicit_retrim"`, supply `trim_left`, `trim_right`, `trim_top`, and `trim_bottom` inside that object, including zero values.

### Case A: 2-Stage vs 3-Stage Through-Cut (`1000×600`, kerf `3`)

```bash
moon run --target js cmd/panelsaw -- check --input examples/case_a_3stage_order.json
# The 2-stage example is expected to return exit code 2 (partial delivery).
moon run --target js cmd/panelsaw -- plan --input examples/case_a_2stage_order.json --cut-strategy vertical-first --output out/case_a_2stage_plan.json
moon run --target js cmd/panelsaw -- plan --input examples/case_a_3stage_order.json --cut-strategy vertical-first --output out/case_a_3stage_plan.json
moon run --target js cmd/panelsaw -- validate --input examples/case_a_3stage_order.json --plan out/case_a_3stage_plan.json
moon run --target js cmd/panelsaw -- svg --input examples/case_a_3stage_order.json --plan out/case_a_3stage_plan.json --output out/case_a_3stage.svg
moon run --target js cmd/panelsaw -- replay --input examples/case_a_3stage_order.json --plan out/case_a_3stage_plan.json --output out/case_a_3stage_replay.json
```

### Case B: Cross-Order Remnant Reuse (`1000×500 -> 600×500 -> 397×500 -> 300×500 -> 94×500 scrap`)

```bash
moon run --target js cmd/panelsaw -- batch --input examples/case_b_cross_order.json --stock-strategy remnant-first --output out/case_b_ledger.json
# External authoritative order validation:
moon run --target js cmd/panelsaw -- batch --input examples/case_b_cross_order.json --plan out/case_b_ledger.json
# Internal ledger self-consistency check only:
moon run --target js cmd/panelsaw -- batch --plan out/case_b_ledger.json
moon run --target js cmd/panelsaw -- plan --input examples/case_b_order_a.json --stock-strategy remnant-first --output out/case_b_plan_a.json
moon run --target js cmd/panelsaw -- svg --input examples/case_b_order_a.json --plan out/case_b_plan_a.json --output out/case_b_order_a.svg
moon run --target js cmd/panelsaw -- plan --input examples/case_b_order_b.json --stock-strategy remnant-first --output out/case_b_plan_b.json
moon run --target js cmd/panelsaw -- svg --input examples/case_b_order_b.json --plan out/case_b_plan_b.json --output out/case_b_order_b.svg
```

### Case C: Three-Strategy Quantitative Comparison (`NewStockFirst` vs `RemnantFirst` vs `BestFit`)

```bash
moon run --target js cmd/panelsaw -- compare --input examples/case_c_compare_order.json --output out/case_c_compare.json
moon run --target js cmd/panelsaw -- plan --input examples/case_c_compare_order.json --stock-strategy remnant-first --output out/case_c_remnant_plan.json
moon run --target js cmd/panelsaw -- svg --input examples/case_c_compare_order.json --plan out/case_c_remnant_plan.json --output out/case_c_remnant.svg
```

### Case D: Non-Overlapping Layout with Unexecutable Cut Sequence

```bash
# The three commands in this example are expected to return exit code 2.
moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json --output out/case_d_diag.json
moon run --target js cmd/panelsaw -- svg --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json --output out/case_d_invalid.svg
moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_through_cut_conflict_plan.json
```

### Case E: True Cross-Batch Three-Strategy Comparison (`RemnantFirst` vs `NewStockFirst` vs `BestFit`)

```bash
moon run --target js cmd/panelsaw -- compare --input examples/case_e_cross_batch_compare.json --output out/case_e_cross_compare.json
```

### Automated CLI Regression Suite

From the repository root, reproduce the fixed planning workload with `moon run --target js cmd/main` and `moon run --target wasm cmd/main`. Compare the two outputs. The built-in 120 scenarios use two batches and three stock strategies with vertical-first cuts. Replay and area accounting cover the 702 complete or partial plans among 720 runs. These synthetic cases measure consistency on the included workload, not industrial performance or global optimality.

For historical stock, run `moon test --target js` and `moon test --target wasm`. The exhaustive small reference enumerates 6,561 ordered four-item samples from nine width/height combinations and checks all 15 nonempty subsets per sample against the area bound. To reproduce the separate 432-case provenance-role suite, run `moon build --target js` followed by `node scripts/stock_provenance_model_regression.mjs`. That suite checks identity and lineage constraints, not geometric packing.

```bash
moon build --target js
node scripts/cli_regression.mjs
```
