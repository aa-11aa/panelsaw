# PanelSaw

**Staged Guillotine Panel Cutting Planner, Multi-Board Remnant Reuse Engine, Independent Replay Validator, Protocol v1, CLI & Wasm Browser Workbench** (Phase 1 + Phase 2 + Phase 3A + Phase 3B)

PanelSaw is a pure-MoonBit library for rectangular sheet / panel cutting under industrial 2-stage and 3-stage guillotine process constraints, multi-board / multi-remnant inventory tracking, and exact integer area conservation.

## Capabilities

### Phase 1 (Single-Board Core & Independent Validator)
- Exact integer domain model (lengths in `Int32` mm, areas in `Int64` mm², promoted before multiplication, with explicit input bounds to prevent overflow).
- Four-side trim preprocessing (`trim_loss = board_area - usable_area`, corners never double-counted).
- Explicit guillotine `CutTree` and ordered `Cut` execution sequence with per-cut kerf accounting and leaf classification (`FinishedPart` vs `Remnant`).
- Two deterministic single-board staged guillotine strategies: `VerticalFirst` and `HorizontalFirst` (covering 2-stage and 3-stage cutting).
- Independent cut-by-cut replay validator with explicit trust boundaries:
  - `validate_plan_against(board, rules, parts, plan)`: enforces caller-supplied external order constraints (`board`, `rules`, `parts`), rejecting plans that alter board size, kerf, trim, or stage limits even if internally self-consistent.
  - `validate_plan(plan, parts)`: validates internal cut replay, tree consistency, demand matching, and exact `0 mm²` area conservation using `plan.board` and `plan.rules`.

### Phase 2 (Cross-Order Remnant Reuse, Multi-Board Planning & Cross-Batch Validation)
- Trackable `StockItem` / `Inventory` model supporting new boards, reusable remnants, material/thickness/grain compatibility, strict threshold-based recovery classification (`RecoveryRules`, `>=` boundaries, configurable dimension-swapping with directional grain protection), no-double-trim remnant policy (`NoRetrim` / `ExplicitRetrim`), full lineage tracing (`trace_lineage`), independent integrity checking (`validate_inventory_integrity` preventing parent-child double counting, scrapped parents, oversized remnants, direct-child cumulative area overflow, sibling batch conflicts, missing/invalid source nodes or blank identifiers, collision-free structural nested-map `(parent, batch, node)` source uniqueness, and lineage cycles), snapshot isolation (`Inventory::clone`), and atomic validated commits (`Inventory::commit_batch`).
  - *Historical Inventory Verification Boundary*: For external historical remnants whose parent board or original `CutTree` is absent from the current snapshot, `validate_inventory_integrity` enforces required non-blank source metadata (`parent_stock_id`, `source_batch_id`, `source_node_id >= 1`), source-key uniqueness, and direct-child cumulative area `<= parent_area` (whenever the parent is present). Because area bounds are a necessary condition rather than a geometric proof, historical snapshots without original cut trees cannot independently prove geometric realizability of prior cuts.
- Multi-board / multi-remnant heuristic planners (`plan_batch_with_additions`, `plan_batch`) and deterministic multi-strategy comparison (`compare_strategies_with_additions`, `compare_strategies`) supporting both existing inventory and newly added boards in the same batch across three distinct stock selection strategies:
  - `NewStockFirst` (baseline prioritizing new boards)
  - `RemnantFirst` (prioritizing compatible reusable remnants)
  - `BestFit` (evaluating actual guillotine cut outcomes across all compatible stock to optimize parts delivered, scrap, utilization, losses, and cut count)
- Unified 5-metric business comparison (`BusinessScore`, `compare_business_scores`: delivered parts → new board area → scrap → kerf → cuts) separating true business ties from automatic deterministic ID tie-breaking, plus ID-free scenario deduplication (`scenario_business_signature`).
- Checked overflow-safe `Int64` arithmetic (`checked_add_i64`, `checked_add_many_i64`, `checked_mul_i64`, `checked_util_bps`) across inventory, planner, and validator.
- Independent cross-batch validator (`validate_batch_transition`, `validate_multi_batch_sequence`) verifying opening/post-addition/closing inventory integrity, every board sub-plan via Phase 1 `validate_plan_against`, stock uniqueness, double consumption, fabricated stock, material/thickness/grain alignment, remnant classification, lineage acyclicity, event logs, closing inventory parity, and exact `0 mm²` single-batch & cumulative multi-batch area conservation.

### Phase 3A (JSON Protocol v1, Step-by-Step Replay, Static SVG & Scriptable CLI)
- **PanelSaw JSON Protocol v1 (`protocol/`, JS + Wasm)**: Pure-MoonBit strict JSON parser & typed codecs (`schema_version = 1`) with duplicate-key rejection, unknown-field rejection, nesting/size/array limits, exact decimal-string `Int64` encoding (zero `Double` rounding above `2^53 - 1`), and structured JSON-path diagnostics.
- **Step-by-Step Cut Replay (`replay/`, JS + Wasm)**: Incremental cut-by-cut replay model (`Step 0` + cut deltas + `reconstruct_frame` supporting forward, jump, and backward inspection) with per-step active-panel `0 mm²` area conservation and independent validator parity.
- **Static SVG Generator (`render/`, JS + Wasm)**: Pure-MoonBit proportional SVG renderer with four-side trim, kerf regions (plus visual hairline guides when narrow), finished parts, classified reusable remnants & hatched scrap, numbered stage-tagged cut lines, XML escaping, zero scripts/external assets, and prominent `INVALID / 校验失败` diagnostics on invalid plans.
- **Scriptable CLI (`cmd/panelsaw/`, JS + Node.js)**: Thin `extern "js"` file/CLI/exit-code adapter wrapping the pure-MoonBit engine (`check`, `plan`, `validate`, `compare`, `svg`, `replay`, `batch`), with strict `stdout`/`stderr` separation, `--force` overwrite protection, same-path protection, and deterministic exit codes (`0` / `1` / `2`).
- **Examples & Docs (`examples/`, `docs/`)**: Public synthetic judge demonstration inputs (Cases A–E), [Protocol v1 specification](docs/protocol-v1.md), [CLI & Examples guide](docs/cli-and-examples.md), and [Web Workbench & Wasm guide](docs/web-demo.md).

### Phase 3B (Interactive Browser Workbench powered by MoonBit Wasm)
- **Standard Linear-Memory Wasm Engine (`web_bridge/`, JS + Wasm)**: MoonBit `foreign_library` exporting a lossless UTF-16 Int32 ABI (`in_reset`, `in_push_u16`, `run_op`, `out_len`, `out_get_u16`) with zero external Wasm imports and zero experimental Wasm-GC requirements.
- **Static Industrial Workbench (`web/`)**: Pure HTML/CSS/ES-Module JS (zero framework, zero CDN, GitHub Pages subpath ready) covering real step-by-step cut playback (Case A), cross-order remnant lineage & area ledger (Case B), 3-strategy comparison & cross-batch early-abort diagnostics (Cases C & E), unexecutable cut conflict diagnostics (Case D), live parameter editing, local JSON import/export, and SVG download.
- **Build, Preview & Parity Scripts (`scripts/`)**: `build_web.mjs`, `serve_web.mjs`, `cli_regression.mjs` (20 cases), and `wasm_cli_parity.mjs` (8 Wasm-vs-CLI exact parity checks).

## Module Layout

### Core Engine (JS + Wasm)
- `model.mbt`: Phase 1 domain types, safe bounds, structured validation codes, and formatting helpers.
- `geometry.mbt`: Exact `Int64` area arithmetic, half-open rectangle predicates, four-side trim calculation, and input validation.
- `cut_tree.mbt`: Read-only `CutTree` query helpers and plan summary formatting.
- `planner.mbt`: Deterministic `VerticalFirst` and `HorizontalFirst` single-board staged guillotine planners.
- `validator.mbt`: Independent single-board cut-by-cut replay validator (`validate_plan_against`, `validate_plan`).
- `inventory_model.mbt`: Phase 2 domain types (grain, stock items, recovery rules, batch orders, strategies, events, stats, cross-batch validation codes).
- `inventory.mbt`: Overflow-safe `checked_add_i64`, `classify_remnant`, grain/trim rules, in-memory `Inventory`, lineage tracing, and atomic validated commit.
- `multi_planner.mbt`: Multi-board / multi-remnant planner (`plan_batch`, `plan_batch_with_additions`) and deterministic strategy comparator (`compare_strategies`, `compare_strategies_with_additions`).
- `batch_validator.mbt`: Independent cross-batch & multi-batch ledger validator (`validate_batch_transition`, `validate_multi_batch_sequence`).
- `panelsaw.mbt`: Top-level library facade (`plan_and_validate`).
- `panelsaw_test.mbt`, `validator_test.mbt`, `batch_test.mbt`, `phase2_cases_test.mbt`, `phase2_batch_test.mbt`: Phase 1 & Phase 2 unit, counterexample, lineage, and 120-scenario / 720-run batch suites.
- `cmd/main/main.mbt`: Minimal runnable demonstration executable for Phase 1 & Phase 2 (JS + Wasm).

### Phase 3A Packages & Assets
- `replay/` (JS + Wasm): `replay.mbt`, `replay_test.mbt` — incremental step-by-step cut replay data & frame reconstructor.
- `protocol/` (JS + Wasm): `json_strict.mbt`, `codec.mbt`, `protocol_test.mbt` — PanelSaw JSON Protocol v1 strict parser & exact `Int64` codecs.
- `render/` (JS + Wasm): `svg.mbt`, `svg_test.mbt`, `perturbation_test.mbt` — static SVG generator, XML safety checks, and real-engine perturbation tests.
- `cmd/panelsaw/` (`supported_targets = "js"`): `platform_js.mbt`, `main.mbt` — Node.js CLI entry point.
- `examples/`: Synthetic demo JSON inputs for Cases A, B, C, and D.
- `docs/`: `protocol-v1.md` and `cli-and-examples.md`.

## Verification Commands (`moonc v1.0.0-rc2+`)

```bash
moon version --all
moon check --target js --deny-warn
moon check --target wasm --deny-warn
moon build --target js
moon build --target wasm
moon test --target js
moon test --target wasm
moon fmt --check
moon run --target js cmd/main
moon run --target wasm cmd/main
moon run --target js cmd/panelsaw -- --help
```

## License

MIT
