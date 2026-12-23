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
  8. `"strategy_comparison"` — single-batch multi-strategy deterministic comparison + quantitative metrics
  9. `"cross_batch_strategy_comparison"` — multi-batch sequential 3-strategy comparison with per-batch breakdown & cumulative non-double-counted cross-batch utilization
  10. `"cut_replay"` — step-by-step cut replay data (single-board or multi-board)
  11. `"protocol_error"` — structured error payload emitted on syntax/schema violations

## 2. Units, Exact Integer & Int64 Precision Rules

- **Linear dimensions** (`width`, `height`, `thickness`, `kerf`, `trim_*`, `position`, `x`, `y`): `Int32` in integer millimeters (`mm`). Safe upper bounds: `0 < width, height, thickness <= 1_000_000`, `0 <= kerf <= 100_000`, `0 <= trim_* <= 1_000_000`. Non-integer JSON numbers (decimals or exponents) are rejected with `NonIntegerNumber`.
- **Areas & cumulative Int64 totals** (`board_area`, `usable_area`, `trim_loss`, `parts_area`, `kerf_loss`, `remnant_area`, `min_area`, `area_balance_error`, all `BatchStats` area fields): `Int64` in integer square millimeters (`mm²`), capped by `MAX_SAFE_AREA = 9_000_000_000_000_000_000`.
- **JS Precision Guard**: All `Int64` outputs are encoded as **canonical decimal strings** (e.g. `"9007199254740993"`, `"9000000000000000000"`) and parsed digit-by-digit without IEEE-754 `Double` conversion. On input, canonical decimal strings are always accepted; raw JSON integer numbers are only accepted within `[-9007199254740991, 9007199254740991]` (`±(2^53 - 1)`), and raw numbers outside that range are rejected with `UnsafeJsonNumberPrecision`.

## 3. Strict Parsing, Limits & Error Policies

- **Encoding & Raw-Byte Limits**:
  - **Strict UTF-8**: CLI reads raw bytes and decodes via fatal UTF-8 (`TextDecoder("utf-8", { fatal: true, ignoreBOM: true })`). Invalid byte sequences (`0xFF`, truncated multi-byte sequences, invalid continuation bytes, overlong encodings) are rejected with `INVALID_UTF8` (exit code `1`) — never silently replaced with `U+FFFD`. Valid UTF-8 encoded `U+FFFD` (`EF BF BD`) and valid Chinese text are preserved verbatim.
  - **UTF-8 BOM Policy**: Leading UTF-8 BOM (`EF BB BF`) is explicitly rejected (`UTF8_BOM_NOT_ALLOWED`, per RFC 8259 §8.1) rather than silently stripped.
  - **Independent Input Limits**: CLI/browser file input is capped at 4,194,304 raw bytes (4 MiB). The protocol parser independently caps `src.length()` at 4,194,304 (`InputTooLarge`).
  - `MAX_JSON_DEPTH = 64` → `NestingTooDeep`
  - `MAX_JSON_ARRAY_LEN = 20_000` → `ArrayTooLarge`
  - `MAX_JSON_OBJECT_FIELDS = 20_000` → `ObjectTooLarge`
- **Duplicate JSON object keys**: Strictly rejected at any nesting depth with `DuplicateJsonKey` and exact JSONPath (e.g. `$.board.width`).
- **Unknown fields**: Decoded schema objects reject unrecognized keys with `UnknownField`. The sole exception described here is an optional top-level `validation` member when reading an existing plan or ledger. Its value is an advisory summary and is ignored in these entry points:
  - `single_board_plan` — CLI `validate`, `svg`, `replay`, and the Wasm external single-board validation entry point.
  - `multi_board_plan` — CLI `validate`, `svg`, and `replay`.
  - `cross_batch_ledger` — CLI `batch --plan`, with or without `--input`.
  - These decoders accept any JSON value for the optional summary, including an object with unrecognized keys. Strict JSON syntax, duplicate-key checks, and parser limits still apply throughout the document. All other decoded schema fields retain their existing checks. Independent validation and replay use the actual order, cuts, inventory and ledger data as applicable. The accompanying summary carries no validation authority.
- **Identifiers**: Unicode `White_Space`-only strings (including ASCII space, `U+00A0`, `U+3000`) are rejected by engine validators; valid Chinese, English, special characters, and internal spaces are preserved verbatim without trimming.
  - Within one `cross_batch_order` or `cross_batch_ledger`, every `batches[i].order.batch_id` must be unique, including empty batches. Duplicate IDs are rejected at the repeated field with `ValidationError`. Part identifiers remain local to each batch and may recur in later batches.
- **Validation Conclusion & Authority Scope**:
  - `validation_report.conclusion_scope` explicitly distinguishes `"plan_valid"` from `"plan_unexecutable_order_feasibility_unproven"`, ensuring an unexecutable plan is never mislabeled as proving the entire order infeasible.
  - CLI `check` reports the actual `target_kind` (`single_board_order`, `multi_board_order`, or `cross_batch_order`). For a decoded order it emits `order_input_valid_feasibility_unproven` or `order_input_invalid_feasibility_unproven`; preflight checks do not establish a cutting plan or order feasibility. Protocol decoding errors remain protocol errors.
  - `check` uses `validation_scope="order_input_only"`. Browser cross-batch reports use `ledger_internal_self_consistency_only`. Aborted snapshots include a failed attempt and cannot serve as successful ledgers. The legacy `executed_batch_count` counts attempted batches, including the failed batch; `skipped_batch_ids` lists unattempted batches. Delivered/unplaced statistics describe attempted batches only.
  - `validation_report.validation_scope` (on batch/ledger reports) explicitly distinguishes `"external_authoritative_order"` (`batch --input orders.json --plan ledger.json`, which checks initial inventory, batch order/IDs, added boards, parts, rules, recovery, and replays against the external order) from `"ledger_internal_self_consistency_only"` (`batch --plan ledger.json` alone).

## 4. Enumerations & Optional Defaults

| Field | Legal Values | Default (if optional) |
| --- | --- | --- |
| `direction` | `"vertical"`, `"horizontal"` | required |
| `strategy` / `cut_strategy` | `"vertical-first"`, `"horizontal-first"` | required / CLI default `"vertical-first"` |
| `stock_strategy` | `"new-first"`, `"remnant-first"`, `"best-fit"` | required / CLI default `"remnant-first"` |
| `status` (plan) | `"complete"`, `"partial"`, `"invalid_input"`, `"no_plan_found"` | required |
| `kind` (stock) | `"new_board"`, `"reusable_remnant"` | required |
| `is_trimmed` (stock) | `false` for `"new_board"`, `true` for `"reusable_remnant"` | inferred from kind |
| `status` (stock) | `"available"`, `"consumed"`, `"scrapped"` | `"available"` |
| `grain` | `"none"`, `"horizontal"`, `"vertical"` | `"none"` |
| `allow_rotate` | `true`, `false` | `false` |
| `trim_left/right/top/bottom` | `Int32 >= 0` | `0` |
| `remnant_trim.mode` | `"no_retrim"`, `"explicit_retrim"` | `"no_retrim"` |
| `recovery.allow_swap_dimensions` | `true`, `false` | `false` |

The strategy fields declared in plans and ledger records identify the claimed planning strategy. Independent validation checks the applicable order constraints, cut executability and inventory consistency. It does not establish that the claimed heuristic generated the plan.

Historical inventory with missing parents is accepted when the available constraints are consistent. For a known consumed origin, each missing-parent sibling group must fit the residual area of at least one connected consumed ancestor after subtracting known direct children. The checker also sums currently available leaves forced into the same ancestor and uses provably disjoint root-area lower bounds. Historical consumed ancestors and their descendants can overlap across missing links and are never unconditionally summed. These are necessary conditions; missing cut trees preclude proving geometric realizability. Explicit remnant retrimming is controlled by `remnant_trim.mode`, independently of the stock's `is_trimmed` flag.

## 5. Quantitative Metrics Definitions (`strategy_comparison`)

- **Single-batch material utilization** (`single_batch_utilization`):
  `delivered_parts_area / (consumed_new_board_area + consumed_remnant_area)`. Encoded as 4-decimal ratio string (e.g. `"0.7523"`) or `null` when denominator is `0`.
- **Cross-batch material utilization** (`cross_batch_utilization`):
  `cumulative_delivered_parts_area / external_input_material_area`. Internal remnants generated and re-consumed within the window are NOT double-counted in the denominator. Returns `null` when denominator is `0`.
- **Remnant reuse rate** (`remnant_reuse_rate`):
  `consumed_opening_remnant_area / opening_available_remnant_area`. Only remnants already `available` in the opening inventory snapshot are counted in the numerator and denominator; newly generated remnants within the same batch window are excluded. Returns `null` when `opening_available_remnant_area == 0`.
- **Strategy Ranking**: Strictly uses the Phase 2 `BusinessScore` order: `delivered_part_count` desc → `consumed_new_board_area` asc → `scrap_area` asc → `kerf_loss` asc → `total_cuts` asc → stable `strategy_id` asc.

Recovered remnant IDs must be fresh relative to all admitted stock IDs and historical parent/origin references, even if no entity exists for a historical reference. Sequential planning additionally reserves all declared future new-board IDs. Each assignment claims exactly its delivered finished parts; partial delivery is expressed at batch level. For disconnected history, joint capacity checks use mutually exclusive currently available leaf groups. A necessary count bound checks up to 128 descending distinct area thresholds against the union of eligible residual slots; a successful best-fit assignment establishes capacity consistency even for larger histories. If necessary, bounded search examines up to 20 groups and 10,000 states. An exhausted search proves a capacity contradiction only if all assignments were ruled out. If the budget or group limit prevents a decision, `HistoryCapacityUnresolved` blocks planning and independent validation until the history can be verified; this diagnostic does not assert mathematical or geometric infeasibility.
