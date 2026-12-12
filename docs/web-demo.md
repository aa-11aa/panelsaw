# PanelSaw Web Workbench & MoonBit Wasm Integration (Phase 3B)

## 1. Architecture

PanelSaw's browser workbench (`web/`) is a 100% static, zero-framework, zero-CDN application powered directly by the compiled **MoonBit standard linear-memory WebAssembly 1.0** module (`web_bridge.wasm`, ~394 KB, zero external Wasm imports).

- **MoonBit Wasm Engine (`web_bridge/`)**: Declared with `pkgtype(kind: "foreign_library")` and `#export_name` attributes (`in_reset`, `in_push_u16`, `run_op`, `out_len`, `out_get_u16`). Uses a lossless UTF-16 code-unit Int32 ABI with zero dependency on experimental Wasm-GC flags, ensuring broad compatibility across Chrome, Edge, Firefox, and Safari.
- **Zero Duplicate Logic**: All staged guillotine planning, multi-board / cross-batch remnant reuse, strategy comparison, independent replay validation, step-by-step replay construction, and static SVG generation execute inside the sealed MoonBit engine compiled to Wasm.
- **Browser Layer (`web/`)**: Pure HTML/CSS/ES-Module JS handling only user input, parameter editing, interactive proportional SVG canvas (zoom/pan, complete cut & leaf tables without truncation), local JSON import/export, and SVG download. All user data stays strictly in the browser.
- **GitHub Pages Ready**: All asset fetches (`./assets/web_bridge.wasm`, `./examples/*.json`) use relative paths so the static `web/dist/` directory works both on local HTTP preview and under GitHub Pages subpaths.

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
```
