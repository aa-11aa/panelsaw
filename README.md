# PanelSaw

**Staged Guillotine Panel Cutting Planner & Independent Cut-by-Cut Replay Validator** (Phase 1)

PanelSaw is a pure-MoonBit library for rectangular sheet / panel cutting under industrial 2-stage and 3-stage guillotine process constraints. It focuses on a problem often missed by pure 2D packing: a set of parts may geometrically fit inside a stock sheet without overlap, yet still be unexecutable under staged through-cut rules, saw blade kerf, and four-side edge trimming.

## Phase 1 Scope

- Exact integer domain model (lengths in `Int32` mm, areas in `Int64` mm², promoted before multiplication, with explicit input bounds to prevent overflow).
- Four-side trim preprocessing (`trim_loss = board_area - usable_area`, corners never double-counted).
- Explicit guillotine `CutTree` and ordered `Cut` execution sequence with per-cut kerf accounting and leaf classification (`FinishedPart` vs `Remnant`).
- Two deterministic staged guillotine planning strategies:
  - `VerticalFirst` (Stage 1 Vertical strips → Stage 2 Horizontal cuts → optional Stage 3 Vertical width trim).
  - `HorizontalFirst` (Stage 1 Horizontal strips → Stage 2 Vertical cuts → optional Stage 3 Horizontal height trim).
- Independent cut-by-cut replay validator with explicit trust boundaries:
  - `validate_plan_against(board, rules, parts, plan)`: enforces caller-supplied external order constraints (`board`, `rules`, `parts`), rejecting plans that alter board size, kerf, trim, or stage limits even if internally self-consistent.
  - `validate_plan(plan, parts)`: validates internal cut replay, tree consistency, demand matching, and exact `0 mm²` area conservation using `plan.board` and `plan.rules`.

## Module Layout

- `model.mbt`: Core domain types, bounds constants, structured validation error codes, and formatting helpers.
- `geometry.mbt`: Exact `Int64` area arithmetic, half-open rectangle predicates, four-side trim calculation, and input validation.
- `cut_tree.mbt`: Read-only `CutTree` query helpers and human-readable plan summary formatting.
- `planner.mbt`: Deterministic `VerticalFirst` and `HorizontalFirst` staged guillotine planners (2-stage and 3-stage).
- `validator.mbt`: Independent cut-by-cut replay validator (`validate_plan`).
- `panelsaw.mbt`: Top-level library facade (`plan_and_validate`).
- `panelsaw_test.mbt`, `validator_test.mbt`, `batch_test.mbt`: Benchmarks, normal cases, counterexamples, independence tests, and 120-input (240-run) batch verification.
- `cmd/main/main.mbt`: Minimal runnable demonstration executable.

## Quick Verification Commands

```bash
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
