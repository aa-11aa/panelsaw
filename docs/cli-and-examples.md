# PanelSaw CLI & Judge Demo Examples Guide

## 1. Running the CLI

All CLI subcommands run via the MoonBit JS target on Node.js:

```bash
moon run --target js cmd/panelsaw -- --help
moon run --target js cmd/panelsaw -- --version
```

### Exit Codes

- `0`: Command succeeded (complete plan, valid input check, valid plan verification, or export completed).
- `1`: CLI usage/argument error, missing/unreadable input file, output file already exists (without `--force`), input/output path collision, write failure, or JSON protocol parse/schema error.
- `2`: Valid input/request, but planning returned `partial` or `no_plan_found`, or independent validation failed (`is_valid = false`).

### Safety Guarantees

- `stdout` receives only machine-readable JSON or SVG; errors go exclusively to `stderr`.
- Existing output files are never overwritten unless `--force` is explicitly passed.
- Output path pointing to ANY input file (`--input` or `--plan`) is strictly rejected BEFORE writing, **even when `--force` is passed** (resolving relative/absolute paths, Windows case aliases, symlinks/junctions, and hard links).
- Input files are read as raw bytes (4 MiB limit), reject UTF-8 BOM (`EF BB BF`), and use fatal UTF-8 decoding (rejecting invalid bytes instead of silently substituting `U+FFFD`).
- File writes use sibling temp file + atomic rename so failures never leave half-written outputs.
- `plan --compact` emits the same plan JSON without formatting whitespace; default `plan` output remains pretty JSON. Outputs larger than the 4 MiB `--plan` read limit are still written but produce a stderr warning; if the compact form still exceeds 4 MiB the warning says so and the content is not truncated. A generated plan must fit the 4 MiB `--plan` limit to be re-read by `validate/svg/replay/batch`.
- `check` on a `multi_board_order` validates the opening inventory, each added new board, and the post-admission inventory consistency (so a new board cannot neutralize an existing historical-remnant conflict). It does not run the planner.
- SVG rendering keeps the JSON identifiers unchanged and displays XML-1.0-invalid control scalars as deterministic visible `\u{...}` escapes, so successful SVG exports remain parseable XML.

## 2. Reproducible Demo Workflows

### Case A: 2-Stage vs 3-Stage Through-Cut (`1000×600`, kerf `3`)

```bash
moon run --target js cmd/panelsaw -- check --input examples/case_a_3stage_order.json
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
moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json --output out/case_d_diag.json
moon run --target js cmd/panelsaw -- svg --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json --output out/case_d_invalid.svg
moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_through_cut_conflict_plan.json
```

### Case E: True Cross-Batch Three-Strategy Comparison (`RemnantFirst` vs `NewStockFirst` vs `BestFit`)

```bash
moon run --target js cmd/panelsaw -- compare --input examples/case_e_cross_batch_compare.json --output out/case_e_cross_compare.json
```

### Automated CLI Regression Suite

```bash
moon build --target js
node scripts/cli_regression.mjs
```
