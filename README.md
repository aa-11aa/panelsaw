# PanelSaw

**Staged Guillotine Panel Cutting Planner, Multi-Board Remnant Reuse Engine & Independent Replay Validator** (Phase 1 + Phase 2)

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

## Module Layout

- `model.mbt`: Phase 1 domain types, safe bounds, structured validation codes, and formatting helpers.
- `geometry.mbt`: Exact `Int64` area arithmetic, half-open rectangle predicates, four-side trim calculation, and input validation.
- `cut_tree.mbt`: Read-only `CutTree` query helpers and plan summary formatting.
- `planner.mbt`: Deterministic `VerticalFirst` and `HorizontalFirst` single-board staged guillotine planners.
- `validator.mbt`: Independent single-board cut-by-cut replay validator (`validate_plan_against`, `validate_plan`).
- `inventory_model.mbt`: Phase 2 domain types (grain, stock items, recovery rules, batch orders, strategies, events, stats, cross-batch validation codes).
- `inventory.mbt`: Overflow-safe `checked_add_i64`, `classify_remnant`, grain/trim rules, in-memory `Inventory`, lineage tracing, and atomic validated commit.
- `multi_planner.mbt`: Multi-board / multi-remnant planner (`plan_batch`) and deterministic strategy comparator (`compare_strategies`).
- `batch_validator.mbt`: Independent cross-batch & multi-batch ledger validator (`validate_batch_transition`, `validate_multi_batch_sequence`).
- `panelsaw.mbt`: Top-level library facade (`plan_and_validate`).
- `panelsaw_test.mbt`, `validator_test.mbt`, `batch_test.mbt`, `phase2_cases_test.mbt`, `phase2_batch_test.mbt`: Complete unit, counterexample, lineage, and batch verification suites.
- `cmd/main/main.mbt`: Minimal runnable demonstration executable for Phase 1 & Phase 2.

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
```

## License

MIT
