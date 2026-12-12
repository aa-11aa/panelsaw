# PanelSaw JSON Protocol v1 Specification

## 1. Versioning & Envelope

Every top-level PanelSaw JSON document MUST be a JSON object carrying:

- `schema_version` (`integer`, required): MUST equal `1`. Any other value is rejected with `UnsupportedSchemaVersion`.
- `kind` (`string`, required): Discriminator identifying one of the supported document schemas:
  1. `"single_board_order"` — single-board planning problem input
  2. `"multi_board_order"` — multi-board/remnant inventory + batch order input
  3. `"cross_batch_order"` — multi-batch sequential order input
  4. `"single_board_plan"` — single-board cutting plan + optional independent validation
  5. `"multi_board_plan"` — multi-board cutting plan + closing inventory + optional validation
  6. `"cross_batch_ledger"` — multi-batch execution ledger + cumulative cross-batch validation
  7. `"validation_report"` — standalone independent validation report
  8. `"strategy_comparison"` — multi-strategy deterministic comparison + quantitative metrics
  9. `"cut_replay"` — step-by-step cut replay data (single-board or multi-board)
  10. `"protocol_error"` — structured error payload emitted on syntax/schema violations

## 2. Units, Exact Integer & Int64 Precision Rules

- **Linear dimensions** (`width`, `height`, `thickness`, `kerf`, `trim_*`, `position`, `x`, `y`): `Int32` in integer millimeters (`mm`). Safe upper bounds: `0 < width, height, thickness <= 1_000_000`, `0 <= kerf <= 100_000`, `0 <= trim_* <= 1_000_000`. Non-integer JSON numbers (decimals or exponents) are rejected with `NonIntegerNumber`.
- **Areas & cumulative Int64 totals** (`board_area`, `usable_area`, `trim_loss`, `parts_area`, `kerf_loss`, `remnant_area`, `min_area`, `area_balance_error`, all `BatchStats` area fields): `Int64` in integer square millimeters (`mm²`), capped by `MAX_SAFE_AREA = 9_000_000_000_000_000_000`.
- **JS Precision Guard**: All `Int64` outputs are encoded as **canonical decimal strings** (e.g. `"9007199254740993"`, `"9000000000000000000"`) and parsed digit-by-digit without IEEE-754 `Double` conversion. On input, canonical decimal strings are always accepted; raw JSON integer numbers are only accepted within `[-9007199254740991, 9007199254740991]` (`±(2^53 - 1)`), and raw numbers outside that range are rejected with `UnsafeJsonNumberPrecision`.

## 3. Strict Parsing, Limits & Error Policies

- **Limits**:
  - `MAX_JSON_CHARS = 4_194_304` (4 MiB) → `InputTooLarge`
  - `MAX_JSON_DEPTH = 64` → `NestingTooDeep`
  - `MAX_JSON_ARRAY_LEN = 20_000` → `ArrayTooLarge`
  - `MAX_JSON_OBJECT_FIELDS = 20_000` → `ObjectTooLarge`
- **Duplicate JSON object keys**: Strictly rejected at any nesting depth with `DuplicateJsonKey` and exact JSONPath (e.g. `$.board.width`).
- **Unknown fields**: Strictly rejected on all schema objects with `UnknownField` so field typos are never silently ignored.
- **Identifiers**: Unicode `White_Space`-only strings (including ASCII space, `U+00A0`, `U+3000`) are rejected by engine validators; valid Chinese, English, special characters, and internal spaces are preserved verbatim without trimming.
- **Validation Conclusion Scope**: `validation_report.conclusion_scope` explicitly distinguishes `"plan_valid"` from `"plan_unexecutable_order_feasibility_unproven"`, ensuring an unexecutable plan is never mislabeled as proving the entire order infeasible.

## 4. Enumerations & Optional Defaults

| Field | Legal Values | Default (if optional) |
| --- | --- | --- |
| `direction` | `"vertical"`, `"horizontal"` | required |
| `strategy` / `cut_strategy` | `"vertical-first"`, `"horizontal-first"` | required / CLI default `"vertical-first"` |
| `stock_strategy` | `"new-first"`, `"remnant-first"`, `"best-fit"` | required / CLI default `"remnant-first"` |
| `status` (plan) | `"complete"`, `"partial"`, `"invalid_input"`, `"no_plan_found"` | required |
| `kind` (stock) | `"new_board"`, `"reusable_remnant"` | required |
| `status` (stock) | `"available"`, `"consumed"`, `"scrapped"` | `"available"` |
| `grain` | `"none"`, `"horizontal"`, `"vertical"` | `"none"` |
| `allow_rotate` | `true`, `false` | `false` |
| `trim_left/right/top/bottom` | `Int32 >= 0` | `0` |
| `remnant_trim.mode` | `"no_retrim"`, `"explicit_retrim"` | `"no_retrim"` |
| `recovery.allow_swap_dimensions` | `true`, `false` | `false` |

## 5. Quantitative Metrics Definitions (`strategy_comparison`)

- **Single-batch material utilization** (`single_batch_utilization`):
  `delivered_parts_area / (consumed_new_board_area + consumed_remnant_area)`. Encoded as 4-decimal ratio string (e.g. `"0.7523"`) or `null` when denominator is `0`.
- **Cross-batch material utilization** (`cross_batch_utilization`):
  `cumulative_delivered_parts_area / external_input_material_area`. Internal remnants generated and re-consumed within the window are NOT double-counted in the denominator. Returns `null` when denominator is `0`.
- **Remnant reuse rate** (`remnant_reuse_rate`):
  `consumed_opening_remnant_area / opening_available_remnant_area`. Only remnants already `available` in the opening inventory snapshot are counted in the numerator and denominator; newly generated remnants within the same batch window are excluded. Returns `null` when `opening_available_remnant_area == 0`.
- **Strategy Ranking**: Strictly uses the Phase 2 `BusinessScore` order: `delivered_part_count` desc → `consumed_new_board_area` asc → `scrap_area` asc → `kerf_loss` asc → `total_cuts` asc → stable `strategy_id` asc.
