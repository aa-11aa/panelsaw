# PanelSaw

[![CI](https://github.com/aa-11aa/panelsaw/actions/workflows/ci.yml/badge.svg)](https://github.com/aa-11aa/panelsaw/actions/workflows/ci.yml)

**Staged Guillotine Panel Cutting Planner, Cross-Order Remnant Reuse Engine & Independent Replay Validator** (`0.1.13`)

- **GitHub Repository**: https://github.com/aa-11aa/panelsaw
- **Live Wasm Web Workbench**: https://aa-11aa.github.io/panelsaw/
- **MoonBit Module**: `aa-11aa/panelsaw` (`0.1.13`, MIT License).
- **Versions**: [Changelog](CHANGELOG.md) · [Mooncakes](https://mooncakes.io/docs/aa-11aa/panelsaw)

## Overview

PanelSaw is a pure-MoonBit library (zero third-party core dependencies, JS + standard linear-memory Wasm) for rectangular sheet/panel cutting under industrial **2-stage / 3-stage guillotine** constraints:

- **Exact Integer Geometry**: Dimensions in `Int32` mm (`<= 1_000_000`), areas in `Int64` mm² (`MAX_SAFE_AREA = 9_000_000_000_000_000_000`), zero floating-point tolerance.
- **Staged Through-Cut Planning**: Deterministic `VerticalFirst` and `HorizontalFirst` single-board strategies with per-cut kerf loss, four-side trim preprocessing, and grain/rotation constraints.
- **Independent Cut-by-Cut Replay Validator**: Replays external plans directly against caller-supplied order constraints (`validate_plan_against`, `validate_batch_transition`, `validate_multi_batch_sequence`) with strict `0 mm²` area conservation.
- **Cross-Order Remnant Reuse & Multi-Strategy Comparison**: Tracks stock lineage (`NewBoard → ReusableRemnant → Scrap`), enforces strict `>=` recovery thresholds, and compares `NewStockFirst`, `RemnantFirst`, and `BestFit` on isolated inventory snapshots using `BusinessScore`.
- **Protocol v1, CLI, Static SVG & Wasm Web Workbench**: Strict JSON Protocol v1 (`protocol/`), step-by-step replay (`replay/`), offline SVG renderer (`render/`), Node.js CLI (`cmd/panelsaw/`), and standard linear-memory Wasm browser bridge (`web_bridge/` + `web/`).

## Check a result

**Two equal strips.** On a 403 × 997 mm board with 3 mm kerf, six fixed 200 mm wide parts fit in two strips. Lengths 597, 197 and 197 fill one strip. Lengths 497, 297 and 197 fill the other. If a partial layout has two equal strips, all compatible pieces have that width and their orientations are fixed, the planner tries up to 65,536 sum transitions per eligible stock evaluation. Grain may fix an orientation even if the order permits rotation. A replacement must fit all pieces. Run `moon test --target js --frozen -j 1 paired_strips_test.mbt` to check both directions and the kerf boundaries.

**Order-wide selection.** After a successful pair retry on a stock candidate, multi-board planning also tries the same stock and cut strategies without regrouping. Compare the entire batch or cross-batch order by delivered count, new stock area, scrap, kerf and cuts, retaining the paired layout on ties. This can save a new board or preserve offcuts needed later. A single call to `plan_batch` cannot anticipate later orders. See [the two-order example](docs/limitations-and-scope.md#4-启发式与全局最优).

**A shared capacity check.** Consider a 2 × 4 board cut into two 2 × 2 pieces. Five available 1 × 1 offcuts each naming a distinct missing parent cannot fit. Each parent would need at least two cells and would have no room for another such parent alongside its own offcut. Four 1 × 2 parents with one offcut each do fit. This check has run before planning since 0.1.11.

**Missing intermediate cuts.** A 100 × 100 board can produce two 50 × 100 strips directly. If each strip instead names a different missing parent below that board, neither separate nor nested parents fit. PanelSaw has rejected that history since version 0.1.10. Two 49 × 100 strips can still come from separate 50 × 100 parents. Supply the original records when a historical plan no longer validates. See [the scope of inventory checks](docs/limitations-and-scope.md#7-历史库存的真实性边界).

Open the [workbench](https://aa-11aa.github.io/panelsaw/) and replay all six cuts of the three-stage sample. The three finished parts use 526100 mm². Add 9240 mm² of kerf loss and 64660 mm² of remnants to recover the original 600000 mm². The [command-line walkthrough](README.md) also shows a plan that fails at cut 3.

A valid plan can still be partial. Check the delivered and requested counts in the drawing and the `delivery` object in the CLI replay. For older exports without that field, compare the original order with the validated plan.

Editing dimensions leaves the previous drawing on screen for comparison. Run the planner again before downloading. Downloads also pause while a new file is being read.

## Toolchain Requirements

- **MoonBit**: `moonc >= 1.0.0-rc3` (CI pins RC3).
  ```bash
  curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash -s -- "1.0.0-rc3+59b6157b9"
  ```
- **Node.js**: `22+` (verified & pinned in CI on `v24.21.0`).

## Standalone Consumer Quickstart

### Option A: Versioned Module Dependency (`0.1.13`)

Run the command in the consumer module and check the resolved version in `moon.mod`. Use Option B for the local maintenance checkout.

```sh
moon add aa-11aa/panelsaw@0.1.13
```

To pin version 0.1.13 in `moon.mod`:
```
import { "aa-11aa/panelsaw@0.1.13" }
```

### Option B: Local Workspace / Unpacked Archive

Place PanelSaw at `my_workspace/panelsaw/` and create `my_workspace/moon.work` + `my_workspace/consumer/`:

1. `my_workspace/moon.work`:
```
members = ["panelsaw", "consumer"]
```

2. `my_workspace/consumer/moon.mod`:
```
name = "local/panelsaw_demo"
version = "0.1.0"
import { "aa-11aa/panelsaw@0.1.13" }
```

`local/panelsaw_demo`'s `version = "0.1.0"` is the independent consumer project's own version. `aa-11aa/panelsaw@0.1.13` is the local workspace library version.

3. `my_workspace/consumer/moon.pkg`:
```
import { "aa-11aa/panelsaw" }
pkgtype(kind: "executable")
```

4. `my_workspace/consumer/main.mbt`:
```moonbit nocheck
///|
fn main {
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::simple(3, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 500, allow_rotate: false, },
    { id: "P2", width: 597, height: 500, allow_rotate: false, },
  ]
  let (plan, validation) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  println(
    "valid=\{validation.is_valid} err=\{validation.area_balance_error} cuts=\{plan.stats.cut_count} parts_area=\{plan.stats.parts_area} kerf=\{plan.stats.kerf_loss}",
  )
}
```

5. Run on both JS and Wasm:
```bash
cd my_workspace/consumer
moon run --target js .
moon run --target wasm .
```

Expected output (identical on JS and Wasm):
```text
valid=true err=0 cuts=1 parts_area=498500 kerf=1500
```

## Stage Scope, Limits & Interfaces

- **Incomplete history**: Live remnants of the same board must be disjoint even across different parent IDs. Allow space for each missing cutting generation. A successful check only establishes the tested necessary conditions. If capacity remains unresolved, supply the missing parent and consumption records before retrying.

- **`max_stages` scope**: applies to each stock item's single cut plan, not to an order or an original board's full lifecycle. A same-batch recovered remnant is a new stock and restarts at stage 1; the full origin-board chain may therefore exceed 2 or 3 stages. No origin-board lifecycle stage budget is provided.
- **Stage 3 semantics**: The built-in planner's `max_stages=3` third stage is used only for trimming excess primary-span within strips (see `planner.mbt`); it is not a general third productive stage. The independent validator checks geometry, direction, stage limits and executability per tree and does not require the third stage to be one finished part + one remnant; a legal final cut with finished parts on both sides is accepted (the built-in planner may still return `Partial`). The original 2GCSP allows a final trimming stage; external solver configurations must be checked from their certificates, not only parameter names. External board-count comparisons are model-specific; no general superiority or fair-ranking claim is made.
- **Heuristics**: all strategies are deterministic heuristics and do not guarantee global optimality. `Partial`/`NoPlanFound` do not prove mathematical infeasibility.
- **`BestFit` priority**: `placed_count` desc → `scrap_area` asc → `util_bps` desc → `loss_area` asc → `cut_count` asc → `ReusableRemnant` preference → `stock.id` asc; this is a local candidate order.
- **Case E**: `90.00% = 450,000 / 500,000` (consumed new-board area); `45.00% = 450,000 / 1,000,000` (two new boards). On the same initial `1,000,000 mm²`, all strategies deliver `450,000` = 45%. RemnantFirst leaves `500,000 mm²` unused full board and `47,000 mm²` scrap; BestFit/NewStockFirst leave `547,000 mm²` reusable remnant. Case-specific; not a 50% material-cost saving.
- **Historical inventory**: for external historical remnants without the original cutting trees, the validator checks source metadata, uniqueness, each known parent's historical direct-child area bound, and—when an intermediate parent is absent—the known origin board's status (must be a Consumed NewBoard), material/thickness/grain/dimensions and the checked Int64 sum of currently Available descendants (consumed intermediate stock and its active descendants are never double-counted). Direct children of one missing parent must share snapshot-decidable origin/material metadata. **All remnant descendants sharing one `origin_board_id` must agree on material, thickness and grain**, even when their direct parents differ, are missing, or the origin board snapshot is absent; different descendant dimensions are not treated as an origin conflict. **Stock-ID provenance covers actual entities and missing historical reference IDs**: each ID belongs to exactly one origin board, an origin-board ID is its own root, and `parent_stock_id` must share its child's origin. This rejects an origin also appearing as another board's descendant, and decidable cycles or contradictory roles through missing nodes. New remnant IDs reserve both existing stock IDs and missing historical `parent_stock_id`/`origin_board_id` references: old numbering is kept when free, otherwise a deterministic available suffix is used without modifying historical references. These remain necessary conditions; geometric realizability and authenticity depend on the input provider.
- **File/browser capacity**: CLI input files and `--plan` remain limited to 4 MiB (4,194,304 bytes); page order import has the same 4 MiB limit. `plan --compact` emits no-whitespace JSON; default pretty output and compact output warn when larger than the 4 MiB `--plan` read limit and never truncate. The page accepts orders only, not plan files, and 5,000-part browser import is not a claimed stable capability.
- **Interface coverage**: CLI provides `check/plan/validate/compare/svg/replay/batch`; Web provides built-in examples, single/multi/cross order import, replay, remnant view, three-strategy compare and conflict diagnostics, not full CLI export/plan-import coverage.

## Verified Benchmarks & Scope

- **Case A (3-stage vs 2-stage)**: `1000×600`, kerf `3` → 3-stage delivers `3/3` in `6` cuts (`526,100` parts, `9,240` kerf, `64,660` remnant, `0 mm²` error); 2-stage delivers `2/3` (`Partial`, unplaced `[P2]`).
- **Case B (Cross-Order Remnant Reuse)**: `1000×500` → Order A delivers `600×500` + `397×500` reusable remnant (`198,500`) → Order B reuses that remnant (`0` new board area) to deliver `300×500` + `94×500` scrap (`47,000`). Ledger: `500,000 = 300,000 + 150,000 + 1,500 + 1,500 + 47,000` (`0 mm²` error).
- **Case E (Cross-Batch 3-Strategy Comparison)**: On this specific 2-batch case, `RemnantFirst` achieves `90.00%` cross-batch utilization (`450,000 / 500,000` external input) vs `45.00%` (`450,000 / 1,000,000`) for `BestFit` and `NewStockFirst`. Case-specific result; not a universal improvement claim.
- **First-part rotation**. For a partial plan, the planner can try the other permitted orientation of the first sorted part once. Both orientations must fit. Only a complete result replaces the original. On the fixed benchmark, 10 of 360 two-batch business scores improved and 11 fell. See [workload results](CHANGELOG.md) for the material trade-offs.
- **Batch Suite**: `120` distinct ID-free business scenarios × `2` batches × `3` stock strategies (VerticalFirst only) = `720` planning runs: 683 Complete, 19 Partial, 18 NoPlanFound. Independent replay and area accounting passed on all 702 Complete/Partial plans. Partial and NoPlanFound leave order feasibility unproven. The built-in third stage trims excess spans only.

## Verification Commands (MoonBit RC3)

```bash
moon check --target js --deny-warn
moon check --target wasm --deny-warn
moon build --target js
moon build --target wasm
moon build --target wasm --release
moon test --target js
moon test --target wasm
moon fmt --check
moon run --target js cmd/main
moon run --target wasm cmd/main
```

## Known Limitations

- Heuristic planners do not claim global optimality; `Partial` / `NoPlanFound` does not prove mathematical infeasibility.
- No CNC / G-code machine control.
- `cmd/panelsaw` is JS/Node.js-only; all library, protocol, replay, render, and Wasm bridge packages support both JS and Wasm.

## License & Provenance

MIT License (`Copyright (c) 2026 aa-11aa`). Pure MoonBit standard-library implementation with no copied third-party source code. See [README.md](README.md) and `docs/` for full Chinese documentation.
