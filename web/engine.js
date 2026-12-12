// Pure WebAssembly loader & UTF-16 ABI client for PanelSaw MoonBit engine.
// Zero planning, validation, inventory, or SVG logic is implemented in JavaScript.

export const OP = Object.freeze({
  SINGLE_VERTICAL: 1,
  SINGLE_HORIZONTAL: 2,
  MULTI_NEW_V: 3,
  MULTI_REM_V: 4,
  MULTI_BEST_V: 5,
  MULTI_COMPARE_V: 6,
  CROSS_BATCH_REM_V: 7,
  CROSS_BATCH_COMPARE_V: 8,
  VALIDATE_SINGLE_EXT: 9,
  MULTI_NEW_H: 10,
  MULTI_REM_H: 11,
  MULTI_BEST_H: 12,
  CROSS_BATCH_COMPARE_H: 13,
  MULTI_COMPARE_H: 14,
  CROSS_BATCH_NEW_V: 15,
  CROSS_BATCH_BEST_V: 16,
});

export class PanelSawWasmEngine {
  constructor(exportsObj, wasmUrl, byteLength) {
    this.exports = exportsObj;
    this.wasmUrl = wasmUrl;
    this.byteLength = byteLength;
    this.backend = "MoonBit Wasm (linear-memory 1.0)";
    this.callCount = 0;
  }

  static async load(wasmUrl = "./assets/web_bridge.wasm") {
    const resp = await fetch(wasmUrl);
    if (!resp.ok) {
      throw new Error(`无法加载 Wasm 引擎 (${resp.status} ${resp.statusText}): ${wasmUrl}`);
    }
    const bytes = await resp.arrayBuffer();
    const mod = await WebAssembly.compile(bytes);
    const inst = await WebAssembly.instantiate(mod, {
      spectest: { print_char: () => {} },
    });
    const ex = inst.exports;
    if (typeof ex._start === "function") {
      ex._start();
    }
    for (const fn of ["in_reset", "in_push_u16", "run_op", "out_len", "out_get_u16"]) {
      if (typeof ex[fn] !== "function") {
        throw new Error(`Wasm 模块缺少必要导出函数: ${fn}`);
      }
    }
    return new PanelSawWasmEngine(ex, wasmUrl, bytes.byteLength);
  }

  callRaw(opCode, payloadStr) {
    const ex = this.exports;
    ex.in_reset();
    for (let i = 0; i < payloadStr.length; i += 1) {
      ex.in_push_u16(payloadStr.charCodeAt(i));
    }
    const outLen = ex.run_op(opCode);
    const chunks = [];
    const CHUNK = 4096;
    for (let i = 0; i < outLen; i += CHUNK) {
      const end = Math.min(outLen, i + CHUNK);
      const codes = new Array(end - i);
      for (let j = i; j < end; j += 1) {
        codes[j - i] = ex.out_get_u16(j);
      }
      chunks.push(String.fromCharCode(...codes));
    }
    this.callCount += 1;
    return chunks.join("");
  }

  callJson(opCode, payloadObjOrStr) {
    const payload = typeof payloadObjOrStr === "string"
      ? payloadObjOrStr
      : JSON.stringify(payloadObjOrStr);
    const raw = this.callRaw(opCode, payload);
    return JSON.parse(raw);
  }

  planSingle(orderObj, cutStrategy = "vertical-first") {
    const op = cutStrategy === "horizontal-first" ? OP.SINGLE_HORIZONTAL : OP.SINGLE_VERTICAL;
    return this.callJson(op, orderObj);
  }

  validateSingleExternal(orderObj, planObj) {
    const payload = `${JSON.stringify(orderObj)}\u0000${JSON.stringify(planObj)}`;
    return this.callJson(OP.VALIDATE_SINGLE_EXT, payload);
  }

  compareMulti(orderObj, cutStrategy = "vertical-first") {
    const op = cutStrategy === "horizontal-first" ? OP.MULTI_COMPARE_H : OP.MULTI_COMPARE_V;
    return this.callJson(op, orderObj);
  }

  execCrossBatch(orderObj, stockStrategy = "remnant-first") {
    const op = stockStrategy === "new-first"
      ? OP.CROSS_BATCH_NEW_V
      : stockStrategy === "best-fit"
        ? OP.CROSS_BATCH_BEST_V
        : OP.CROSS_BATCH_REM_V;
    return this.callJson(op, orderObj);
  }

  compareCrossBatch(orderObj, cutStrategy = "vertical-first") {
    const op = cutStrategy === "horizontal-first" ? OP.CROSS_BATCH_COMPARE_H : OP.CROSS_BATCH_COMPARE_V;
    return this.callJson(op, orderObj);
  }
}
