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
- Trackable `StockItem` / `Inventory` model supporting new boards, reusable remnants, material/thickness/grain compatibility, strict threshold-based recovery classification (`RecoveryRules`, `>=` boundaries, configurable dimension-swapping with directional grain protection), no-double-trim remnant policy (`NoRetrim` / `ExplicitRetrim`), full lineage tracing (`trace_lineage`), snapshot isolation (`Inventory::clone`), and atomic validated commits (`Inventory::commit_batch`).
- Multi-board / multi-remnant heuristic planner (`plan_batch`) and deterministic multi-strategy comparison (`compare_strategies`) across three distinct stock selection strategies:
  - `NewStockFirst` (baseline prioritizing new boards)
  - `RemnantFirst` (prioritizing compatible reusable remnants)
  - `BestFit` (evaluating actual guillotine cut outcomes across all compatible stock to optimize parts delivered, scrap, utilization, losses, and cut count)
- Independent cross-batch validator (`validate_batch_transition`, `validate_multi_batch_sequence`) verifying every board sub-plan via Phase 1 `validate_plan_against`, checking stock uniqueness, double consumption, fabricated stock, material/thickness/grain alignment, remnant classification, lineage acyclicity, event logs, closing inventory parity, overflow-safe `Int64` accumulation, and exact `0 mm²` single-batch & cumulative multi-batch area conservation.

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
