# PanelSaw Web Workbench & MoonBit Wasm Integration (Phase 3B)

## 1. Architecture

The comparison view distinguishes a proven capacity contradiction from `HistoryCapacityUnresolved`. For unresolved stock, supply the missing parent and consumption records before retrying. Delivery is blocked while this decision is pending.

For browser tests use the Node.js version pinned in `.github/workflows/ci.yml`. Set `PANELSAW_BROWSER` to the executable to test a specific browser. Both suites stop if that file is unavailable. Leave the variable unset for automatic detection.

PanelSaw's browser workbench (`web/`) is a 100% static, zero-framework, zero-CDN application powered directly by the compiled **MoonBit standard linear-memory WebAssembly 1.0** module (`web_bridge.wasm`, zero external Wasm imports).

- **MoonBit Wasm Engine (`web_bridge/`)**: Declared with `pkgtype(kind: "foreign_library")` and `#export_name` attributes (`in_reset`, `in_push_u16`, `run_op`, `out_len`, `out_get_u16`). Uses a lossless UTF-16 code-unit Int32 ABI with zero dependency on experimental Wasm-GC flags, designed for standard Wasm-capable browsers. The local candidate was verified in Chrome.
- **Zero Duplicate Logic**: All staged guillotine planning, multi-board / cross-batch remnant reuse, strategy comparison, independent replay validation, step-by-step replay construction, and static SVG generation execute inside the sealed MoonBit engine compiled to Wasm.
- **Browser Layer (`web/`)**: Pure HTML/CSS/ES-Module JS handling only user input, parameter editing, interactive proportional SVG canvas (zoom/pan, complete cut & leaf tables without truncation), local JSON import/export, and SVG download. All user data stays strictly in the browser.
- **GitHub Pages Ready**: All asset fetches (`./assets/web_bridge.wasm`, `./examples/*.json`) use relative paths so the static `web/dist/` directory works both on local HTTP preview and under GitHub Pages subpaths.

### Import execution and limits

- Switching modes or samples and returning to the same order restores its unsent fields, including invalid text. Drafts live only on the page. Replacing that order or resetting the demo discards its draft.
- While a selected file is being read, JSON and SVG downloads are disabled. A later edit or a second file selection takes priority over the pending read. A failed import leaves the previous order in place. Its downloads remain disabled if that order still has unsent edits.

- Editing the order keeps the previous drawing and ledger available for reference. The status changes to “参数已改，待重算” and both downloads stay disabled until a new run. Invalid fields keep downloads disabled. Browsing a stock record, batch or strategy does not submit or discard the edited values.
- In Case E, changing direction and pressing the run button both submit the displayed P1 width. Try 3000 mm and change direction. The strategies should abort. Reset to 600 mm to restore the example.
- Use the left and right arrow keys, Home or End to move between mode tabs. Press Enter or Space to activate the focused mode. Arrow keys alone leave the current order untouched.

- A valid local order import uses the current selected cut direction for its protocol/compute preflight and reuses that same full engine result for the immediately following replay/compare render. It does not call the same full planning/comparison op twice for one file.
- The cached result is tied to the order object, dataset, and cut direction; it is cleared on consumption, mode change, parameter change, direction change, import failure, and a newer file request. A successful result is never reused after its matching conditions change.
- Raw-byte, UTF-8, BOM, and JSON/kind checks still run before state is committed. A file rejected for encoding, syntax or protocol errors preserves the previous valid result. When the engine accepts an order document and returns an invalid-input or aborted execution report, the workbench displays that current report and refreshes the replay controls, strategy metrics and downloads. Rapid consecutive file selections use a request sequence so an earlier read cannot overwrite a later selection.
- Local file import has the same 4 MiB (4,194,304-byte) raw-byte limit as the CLI. The page accepts only `single_board_order` / `multi_board_order` / `cross_batch_order`; **plan document import is not supported** (plans can be downloaded, not imported back into this page).
- In the single-board form, a stage limit outside 2 or 3 remains visible as invalid. Select a supported value before replanning. An unchanged valid form preserves the imported stage limit, margins, kerf and rotation settings.
- The browser checks file size before reading. If you edit the order, switch modes, choose a preset, reset the demo or import another file while a read is pending, the earlier file can no longer replace the current result or display an error.
- If the Wasm engine starts but example files fail to load, import a local order to continue. Presets stay disabled until a successful page reload.
- Single-board replay downloads a `single_board_plan`. With the corresponding order, use CLI `validate --input order.json --plan panelsaw_replay_result.json`. Remnant mode downloads an execution envelope containing a ledger. Comparison mode exports the strategy comparison and its details. Conflict mode exports a diagnostic envelope. SVG downloads contain the current rendered illustration.
- CLI `check` and `batch` accept a valid empty cross-batch sequence. Browser import requires at least one batch and at least one part per batch for interactive display. A rejected file preserves the last accepted result.
- Browser multi-board import has been exercised up to 2,000 parts; 5,000-part browser imports are not claimed as a stable capability. Use the CLI or split orders for larger runs.

## 2. Build & Local Preview Commands

```bash
# 1. Compile the MoonBit Wasm browser engine (release)
moon build --target wasm --release

# 2. Assemble the static web bundle into web/dist/
node scripts/build_web.mjs

# 3. Start local zero-dependency HTTP preview server
node scripts/serve_web.mjs --port 4173
# Open http://127.0.0.1:4173/
```

## 3. Automated Verification

```bash
# Build JS CLI & Wasm web engine, then verify 100% Wasm-vs-CLI parity across Cases A-E + early abort
moon build --target js
moon build --target wasm --release
node scripts/build_web.mjs
node scripts/cli_regression.mjs
node scripts/wasm_cli_parity.mjs
node scripts/browser_regression.mjs
node scripts/browser_import_regression.mjs
node scripts/cli_capacity_regression.mjs
```
