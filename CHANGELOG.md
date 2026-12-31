# Changelog

All notable changes to PanelSaw are documented here. This project remains on JSON Protocol v1; the entries below distinguish release content from unchanged scope boundaries.

## 0.1.13

- After a successful two-strip regrouping in multi-board planning, compare the whole batch or sequence with a second run without regrouping. Use the existing business score and keep the regrouped plan on ties. Single-board planning is unchanged.
- Generate the CLI ledger, Web details and strategy metrics from the chosen history. Preserve future stock IDs and stop on input or validation errors. No new CLI flags or JSON document types.
- Cover grain constraints, both axes, reversed order, tied scores, remnant use, stock shortages and later input errors. If both runs run out of stock, only independently validated prefixes enter the comparison. The selected diagnostic ledger is still invalid.

## 0.1.12

- Retry a partial layout with two equal strips when all pieces have the strip width and rotation is disabled. Check the two groups together, including the last kerf on each strip. Use the new assignment only if every piece fits. Stop after 65,536 sum transitions and retain the original plan if the search is inconclusive.
- Test both cutting directions, trim offsets, exact fits, unusable end gaps and fallback behavior. Public interfaces and the independent validator are unchanged.

## 0.1.11

- Check missing-parent area margins against eligible slots and count large live remnants by distinct missing parent. For example, two 3 × 5 slots cannot hold three 2 × 3 remnants, even if another slot is available only to smaller pieces.
- If both existing placements fail, try placing groups with a single eligible slot first. Every group must still fit within the original capacity and eligibility constraints.
- Add positive and negative inventory tests. The cut planner, search limits and JSON v1 fields remain unchanged. An unresolved history still blocks delivery without proving infeasibility.

## 0.1.10

- Check the space needed by missing parent boards together. On a 100 × 100 board, two 50 × 100 live remnants can be direct children of the board. If each names a different missing parent, there is no room for both intermediate cuts. Preflight and replay now report `ParentChildrenAreaExceeded` for this contradiction, even when another leaf is present. The checks also cover groups competing for several recorded boards and minimum area for missing generations.
- Keep valid histories with nested parents, shared parents or exact fits in a known residual slot. For example, two 49 × 100 strips can each come from a 50 × 100 parent. The check allows zero historical kerf and uses only necessary conditions. It does not reconstruct missing cut trees.
- Old plans and ledgers using a contradictory inventory may fail revalidation. Restore the actual parent records and recheck the original order. Public API signatures, protocol v1, the planning heuristics and the stage limits are unchanged.

## 0.1.9

- When the first strip leaves an incomplete plan and the first part fits both ways, try rotating that part once. Keep the second plan only if it delivers every part. Part order, grain restrictions, stage limits, and plan validation still apply.
- A 400 × 400 usable board with a 3 mm kerf now fits a rotatable 220 × 217 part and a fixed 217 × 177 part in two stages. The first part rotates to 217 × 220. Both parts fit the 217 mm strip because 220 + 3 + 177 = 400.
- The 240 single-board runs have 129 complete plans, up from 125. The 720 batch runs have 683 complete, 19 partial, and 18 without a plan. In this workload one more part is delivered and new board consumption falls by 5,557,522 mm². Scrap rises by 111,032 mm², kerf loss by 6,712 mm² and the cut count by two. Across 360 pairs of batches, 10 business scores improve, 11 decline, and 339 stay the same. Results depend on the order and available stock.
- Previously saved plans can still be replayed under their original rules. Use the earlier planner to reproduce the exact layout from a previous release.

## 0.1.8

- Keep edited order fields when switching views. The workbench disables downloads during edits and pending imports. A delayed read cannot overwrite a newer selection or a later edit.
- Let keyboard users move between mode tabs and keep the visible Case E width when changing direction. Browser tests check actual downloads against the active orders.
- Split protocol v1 by document type and add a [validation walkthrough](docs/protocol-v1.md). A regression test checks external order binding even when a board needs no cuts. The existing public library signatures and planning rules are unchanged.
- Separate verified cuts from fulfilled demand in SVG and workbench summaries. Order-bound CLI and web replays now include a [delivery summary](docs/protocol-v1.md#reading-delivery-in-replay-output). Readers with fixed output key lists should allow the new field. Invalid plans have no verified delivery.
- Identify the differing field for stock records that look the same by ID and size. This covers both initial stock and boards added during a batch.

## 0.1.7

- Keep the first completed output when concurrent CLI commands select the same new path. Default file output requires hard-link support. Use stdout when the destination filesystem lacks it. Only an explicit `--force` can replace another output.

- Show an imported invalid stage limit as entered. Replanning waits for the user to choose 2 or 3.

- Browser regression tests now stop when a requested executable is unavailable. With no override, both suites share the same browser discovery logic.

- Reject conflicting fields on cut nodes and inventory events, and nonzero remnant margins under `no_retrim`. Earlier versions silently ignored these values. See [protocol v1](docs/protocol-v1.md#4-enumerations--optional-defaults) for compatible inputs.

- Preserve four-decimal utilization and reuse ratios in comparison reports when scaling a valid area by 10,000 would overflow. Ranking, planning and the public checked arithmetic helpers are unchanged.

- Report a missing CLI option value before file access. A failed write or rename now attempts to remove its temporary file. Use an explicit path such as `./--force` for a filename that looks like a flag.

- Check the 4 MiB limit before reading a local order. A late import can no longer undo a reset, mode change or form edit. If sample files fail to load, local import stays available and unavailable presets are disabled.

- Use the second cutting stage for final trims when a single strip spans the full usable width or height. Exact fits keep priority, including rotated pieces. The stage limit and external validator remain unchanged.

- Reject repeated CLI options and reject --plan on check, plan and compare before reading or writing files. Previously, the last repeated value took precedence and these three commands ignored an external plan.

## 0.1.6

- Describe validity, business score and the final strategy ID tie-break in both comparison reports. The `ranking_rule` text changes. Scoring, recommendations and JSON Protocol v1 remain unchanged.
- Document no-argument help, RC3 string ordering and the grain restriction on remnant threshold swapping. Add CLI regression checks for help and ranking descriptions.
- Update checkout and Node setup in the verification and Pages workflows.

## 0.1.5

- Pin the compiler to MoonBit RC3 in CI and the web deployment. Check the library on Linux, Windows and macOS.
- Exercise 72 single-cut orders with independent area calculations across both axes. Reject a changed kerf against the original rules. Check recovery at the width, height and area boundaries with and without grain.
- Keep the planner, validator, public API, scoring and JSON Protocol v1 unchanged.

## 0.1.4

- Check shared axis capacity for direct siblings, simultaneous available stock from the same origin, and stock forced into one residual slot. The check also catches sets of three or more rectangles that fit pairwise but cannot coexist.
- Require room for a distinct missing parent between a known ancestor and its single child. Some previously accepted snapshots will now need corrected lineage. Zero-kerf siblings may still jointly fill their own parent.
- Retry a failed tightest-slot assignment with the roomiest eligible slot first. This can verify larger histories without increasing the backtracking limits. An unverified assignment still blocks delivery.

## 0.1.3

- Historical reusable stock must strictly shrink along at least one fixed axis. Same-parent sibling pairs must admit separation on one axis in their known parent or candidate ancestor. Zero-kerf siblings may fill their known parent; an absent intermediate parent still needs its own strict descent. Existing snapshots encoding unchanged transfers as new remnants need corrected records.
- Comparison and Web diagnostics distinguish pending capacity verification from established inventory contradictions while retaining protocol v1.

- Bound provably disjoint historical stock by its maximum weighted dimension antichain and exclude disconnected groups blocked on both axes by a known direct child. Preserve legal descendant slots and exact-fit boundaries.

- Historical nesting requires a single recorded consumed child to meet area, width and height together. Joint threshold checks supplement the scalar bounds at the root and within forced residual slots.
- Static preview and browser test servers use canonical directory containment and listen on IPv4 loopback. Documentation clarifies command-line and browser input differences, explicit retrimming and download formats.

## 0.1.2

- Validate missing-parent groups against remaining capacity in connected consumed ancestors. Count only provably disjoint history and available leaves forced into the same ancestor; preserve consistent incomplete history.
- Reject contradictory stock kind / `is_trimmed` values while retaining explicit remnant retrimming. Require unique batch IDs throughout one cross-batch order or ledger, including empty operations.
- Single-board web downloads now emit a `single_board_plan` document directly usable by CLI validation. Order preflight reports identify the actual order kind and distinguish order input validity from plan validation.
- External replay reserves all historical stock references, verifies exact board-level part ownership, and sequential planning reserves future board IDs. Joint missing-parent capacity checks use size-count bounds, constructive placement and bounded search. Unresolved capacity blocks inventory use with a distinct diagnostic.
- Regression coverage includes 96 MoonBit tests per target, the 432-case independent provenance model, and real browser download validation.
- Reject provably disjoint historical stock whose combined area exceeds its origin or a shared residual slot. Invalid multi-board planning reports recompute the actual preflight cause while preserving protocol v1 plan projection.
- Historical area bounds accumulate deterministic sets of mutually non-nesting missing-parent groups and available leaves proven outside the set.
- Area, width and height threshold sweeps verify mutually exclusive historical stock independently of traversal order. Small selected sets also receive bounded residual-slot assignment checks.
- Threshold slot checks use the simultaneously non-nesting groups. Larger active sets still receive count and constructive assignment checks, with a distinct diagnostic for unresolved capacity.
- Local module and CLI version 0.1.2; protocol v1 is retained. The 720-run synthetic suite uses VerticalFirst only: 682 Complete, 20 Partial, 18 NoPlanFound; 702 plans independently replayed with zero replay or area failures. The built-in third stage is trimming only. Incomplete planning leaves order feasibility unproven.

## 0.1.1

> Changes relative to 0.1.0. See [Mooncakes](https://mooncakes.io/docs/aa-11aa/panelsaw) for published versions.

### Fixed

- **Browser layout and diagnostics**: desktop layouts at 16 resolution/mode combinations no longer overflow, clip or overlap controls; the Case D conflict panel renders diagnostics derived from the live engine fields.
- **Browser import recomputation**: import result reuse and request ordering prevent duplicate engine calls and stale results; invalid raw-byte imports do not replace the previous valid result, and rapid consecutive imports resolve to the latest file.
- **Stock provenance integrity**: known-origin checks now cover missing intermediate parents and historical references; added boards and zero-batch sequences are validated against the initial inventory; same-origin remnant descendants must agree on material, thickness and grain regardless of missing parents; current available descendant area is counted once. Unified stock-ID provenance now applies actual entities, missing origin IDs and historical parent references under one origin constraint.
- **Empty-batch validation**: a multi-batch sequence validates its opening inventory before iterating batches, so an empty batch cannot skip an invalid opening snapshot.
- **SVG/XML output**: XML 1.0-invalid scalar characters are rendered as visible escapes in SVG identifiers while JSON plan IDs remain unchanged.
- **Automatic remnant IDs**: generated remnant IDs reserve existing stock IDs, historical `parent_stock_id`/`origin_board_id` references (including absent entities) and IDs allocated in the current round; old names are kept when free, otherwise a deterministic suffix is used without rewriting historical references.
- **Cross-batch input checks and accounting**: the CLI preflight validates all declared new boards and reserves stock IDs across batches. Strategy comparisons count the external area of committed stock consumption, including initial remnants, without charging failed or skipped additions or re-counting internal remnants.
- **Workbench failure and editing state**: an aborted result refreshes the replay controls, strategy table and downloads. Completed batches remain available for review. The single-board ID editor preserves special characters through reversible escaping and avoids duplicate default IDs after deletion and addition.
- **Imported comparison orders**: imported data is kept separate from the built-in Case C/E examples and their demonstration controls, including when switching back or reimporting.

### Added

- `plan --compact` emits no-whitespace JSON; default and compact outputs warn when the actual emitted bytes exceed the 4 MiB `--plan` read limit, including the trailing LF written to stdout, and never truncate content.
- An independent stock-provenance reference model (`scripts/stock_provenance_model_regression.mjs`) enumerates small actual/missing-node inventories in forward and reversed order and compares the production `check` result with an independent role-constraint model. The current suite covers 432 generated cases and 864 evaluations with zero false accepts, false rejects or order differences.
- Additional permanent regressions for inventory lineage, empty batches, remnant-ID collisions, SVG/XML characters, browser wait/bootstrap, missing-node provenance roles and cross-batch external-input accounting. The MoonBit suite now contains 76 tests per target, all passing on JS and Wasm. Browser import regressions also cover aborted-result refresh, ID editing and imported-order isolation.

### Compatibility

- JSON Protocol v1 and the public library interface remain compatible; no core planning heuristic, cut-stage rule or scoring rule was changed for this release.
- `--version` reports `panelsaw 0.1.1 (protocol v1)`. The obsolete development-stage marker is removed.
- Versioned dependency and local workspace examples target 0.1.1. Version 0.1.0 is retained as the historical baseline.

### Scope boundaries (unchanged)

- `max_stages` applies to each inventory item's cut plan, not to an order or an original board's full lifecycle.
- A remnant re-used in the same batch is a new stock and restarts its stage count at stage 1.
- The built-in planner's third stage is only for trimming excess primary spans.
- The independent validator checks geometry, direction, stage limits and executability per tree; it does not require a particular distribution of finished parts/remnant in the final stage.
- All planners are deterministic heuristics and do not guarantee a global optimum; `Partial`/`NoPlanFound` does not prove mathematical infeasibility.
- Case E's 90%/45% figures apply only to that sample and its specified denominators; they are not a general performance ranking or a 50% material-cost-saving claim.
- Historical inventories without the original cutting trees cannot be proven geometrically realizable from snapshot metadata alone.
- CLI input/`--plan` files and browser order imports retain the 4 MiB (4,194,304-byte) limit; the browser workbench is not claimed to support plan-file import or 5,000-part imports as a stable capability.

## 0.1.0 — historical baseline

The prior baseline established exact integer 2-/3-stage guillotine planning, independent cut-by-cut replay validation with zero area tolerance, cross-order remnant recovery and reuse, three-strategy comparison, JSON Protocol v1, the Node.js CLI, static SVG rendering and the Wasm browser workbench. 0.1.1 superseded this historical release.
