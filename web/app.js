import { PanelSawWasmEngine } from "./engine.js";
import { describeDiagnostic, describeIssueLocation } from "./diagnostics.js";

const SVG_NS = "http://www.w3.org/2000/svg";
const MAX_DIMENSION = 1_000_000;
const MAX_KERF = 100_000;
const MAX_TRIM = 1_000_000;
const MAX_SAFE_AREA_BIGINT = 9_000_000_000_000_000_000n;
const MAX_INT64_BIGINT = 9_223_372_036_854_775_807n;

function parseStrictInt32(raw, label, minVal, maxVal) {
  const s = String(raw ?? "").trim();
  if (s === "") {
    return { ok: false, error: `${label} 不能为空。` };
  }
  if (!/^-?\d+$/.test(s)) {
    return {
      ok: false,
      error: `${label} 必须为精确整数（拒绝小数、科学计数法或非法字符）："${s}"`,
    };
  }
  const v = BigInt(s);
  if (v < BigInt(minVal) || v > BigInt(maxVal)) {
    return {
      ok: false,
      error: `${label} 超出允许范围 [${minVal}, ${maxVal}]：实际为 ${s}`,
    };
  }
  return { ok: true, value: Number(v) };
}

function parseStrictInt64Decimal(raw, label, minBig, maxBig) {
  const s = String(raw ?? "").trim();
  if (s === "") {
    return { ok: false, error: `${label} 不能为空。` };
  }
  if (!/^-?\d+$/.test(s)) {
    return {
      ok: false,
      error: `${label} 必须为精确十进制整数（拒绝小数或非法字符）："${s}"`,
    };
  }
  const v = BigInt(s);
  if (v < minBig) {
    return {
      ok: false,
      error: `${label} 不允许小于 ${minBig.toString()}：实际为 ${s}`,
    };
  }
  if (v > MAX_INT64_BIGINT) {
    return {
      ok: false,
      error: `${label} 超出 Int64 最大值 (${MAX_INT64_BIGINT.toString()})：实际为 ${s}`,
    };
  }
  if (v > maxBig) {
    return {
      ok: false,
      error: `${label} 超出协议安全面积上限 (${maxBig.toString()})：实际为 ${s}`,
    };
  }
  return { ok: true, value: v.toString() };
}

function escHtml(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function fmtPct(ratioStr) {
  if (ratioStr === null || ratioStr === undefined) return "N/A (分母为 0)";
  const n = Number(ratioStr);
  if (!Number.isFinite(n)) return String(ratioStr);
  return `${(n * 100).toFixed(2)}%`;
}

function svgEl(tag, attrs = {}, text = null) {
  const el = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) {
    el.setAttribute(k, String(v));
  }
  if (text !== null) el.textContent = String(text);
  return el;
}

function downloadBlob(filename, content, mime) {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

// Reconstruct active panels at any step [0..N] strictly from MoonBit CutReplay data.
// Future cuts never appear prematurely.
function reconstructReplayFrame(replayBody, stepIdx) {
  const steps = replayBody.steps || [];
  const target = Math.max(0, Math.min(stepIdx, steps.length));
  if (!replayBody.usable_rect) {
    return { step: 0, panels: [], currentCut: null, pastCuts: [], cumKerf: "0", activeArea: "0" };
  }
  const active = new Map();
  const rootArea = BigInt(replayBody.usable_rect.width) * BigInt(replayBody.usable_rect.height);
  active.set(0, {
    node_id: 0,
    rect: replayBody.usable_rect,
    area: rootArea.toString(),
    role: "active",
    part_id: null,
    rotated: null,
    remnant_id: null,
  });

  const pastCuts = [];
  let currentCut = null;
  let cumKerf = "0";
  for (let i = 0; i < target; i += 1) {
    const st = steps[i];
    active.delete(st.parent_id);
    active.set(st.first_child_id, {
      node_id: st.first_child_id,
      rect: st.first_child_rect,
      area: (BigInt(st.first_child_rect.width) * BigInt(st.first_child_rect.height)).toString(),
      role: "active",
      part_id: null,
      rotated: null,
      remnant_id: null,
    });
    active.set(st.second_child_id, {
      node_id: st.second_child_id,
      rect: st.second_child_rect,
      area: (BigInt(st.second_child_rect.width) * BigInt(st.second_child_rect.height)).toString(),
      role: "active",
      part_id: null,
      rotated: null,
      remnant_id: null,
    });
    pastCuts.push(st);
    currentCut = st;
    cumKerf = st.cumulative_kerf_loss;
  }

  let panels;
  if (target === steps.length && replayBody.is_valid && Array.isArray(replayBody.final_leaves)) {
    panels = replayBody.final_leaves;
  } else {
    panels = Array.from(active.values()).sort((a, b) => a.node_id - b.node_id);
  }
  const activeArea = panels.reduce((acc, p) => acc + BigInt(p.area), 0n).toString();
  return { step: target, panels, currentCut, pastCuts, cumKerf, activeArea };
}

const state = {
  engine: null,
  mode: "replay",
  // null means the visible inputs were submitted to the engine.
  draft: null,
  dockTab: "cuts",
  examples: {},

  // Mode 1 (Case A) editable state
  singleOrder: null,
  singleCutStrategy: "vertical-first",
  singleResult: null,
  pendingSingleResult: null,
  pendingSingleStrategy: null,
  pendingSingleOrder: null,

  // Mode 2 (Case B) editable state
  remnantOrder: null,
  remnantResult: null,
  remnantBatchIdx: 0,
  selectedStockId: null,

  // Mode 3 (Case C / E) state
  compareDataset: "case_e", // "case_e" | "case_c" | "imported"
  compareCutStrategy: "vertical-first",
  compareOrderE: null,
  compareOrderC: null,
  compareImportedOrder: null,
  compareResult: null,
  pendingCompareResult: null,
  pendingCompareStrategy: null,
  pendingCompareDataset: null,
  pendingCompareOrder: null,
  selectedCompareStrategy: "remnant-first",
  selectedCompareBatchIdx: 0,

  // Mode 4 (Case D) state
  conflictKind: "cut", // "cut" | "stage" | "valid"
  conflictResult: null,

  // Active canvas & replay state
  activeReplayBody: null,
  activeBoardList: [],
  activeBoardIdx: 0,
  activeSvgText: "",
  activeJsonResult: null,
  currentStep: 0,
  playTimer: null,

  // Pan & zoom
  zoom: 1,
  panX: 0,
  panY: 0,
};

let importRequestSeq = 0;
let readingFile = false;
let resultBadge = { kind: "neutral", text: "待校验" };

function setReadingFile(pending) {
  if (readingFile === pending) return;
  readingFile = pending;
  renderBadge();
  syncDownloads();
}

// A delayed File read (including a failed one) must not replace a newer edit.
function supersedeFileRead() {
  importRequestSeq++;
  setReadingFile(false);
}

function clearPendingImportResults() {
  state.pendingSingleResult = null;
  state.pendingSingleStrategy = null;
  state.pendingSingleOrder = null;
  state.pendingCompareResult = null;
  state.pendingCompareStrategy = null;
  state.pendingCompareDataset = null;
  state.pendingCompareOrder = null;
}

const dom = {
  engineBadge: document.getElementById("engine-badge"),
  validBadge: document.getElementById("valid-badge"),
  globalError: document.getElementById("global-error"),
  leftTitle: document.getElementById("left-title"),
  leftBody: document.getElementById("left-body"),
  rightBody: document.getElementById("right-body"),
  canvasTitle: document.getElementById("canvas-title"),
  canvasSubtitle: document.getElementById("canvas-subtitle"),
  canvasAlert: document.getElementById("canvas-alert"),
  boardSelectorWrap: document.getElementById("board-selector-wrap"),
  boardSelector: document.getElementById("board-selector"),
  cutSvg: document.getElementById("cut-svg"),
  canvasViewport: document.getElementById("canvas-viewport"),
  zoomLabel: document.getElementById("zoom-label"),
  stepSlider: document.getElementById("step-slider"),
  stepIndicator: document.getElementById("step-indicator"),
  stepSummary: document.getElementById("step-summary"),
  btnPlay: document.getElementById("btn-play-toggle"),
  playSpeed: document.getElementById("play-speed"),
  dockContent: document.getElementById("dock-content"),
  dockExtraTab: document.getElementById("dock-extra-tab"),
  fileImport: document.getElementById("file-import-json"),
};

function stopPlayback() {
  if (state.playTimer !== null) {
    clearInterval(state.playTimer);
    state.playTimer = null;
  }
  dom.btnPlay.textContent = "播放";
}

// When a control redraws its own panel, keep keyboard navigation at that
// control. Do not move focus for unrelated programmatic clicks.
function bindPanelAction(button, action, key = "id") {
  button.addEventListener("click", () => {
    const focused = document.activeElement === button;
    action();
    if (focused && !button.isConnected) {
      const value = CSS.escape(button.getAttribute(key));
      document.querySelector(`button[${key}="${value}"]`)?.focus({ preventScroll: true });
    }
  });
}

function showGlobalError(msg) {
  if (!msg) {
    dom.globalError.classList.add("hidden");
    dom.globalError.textContent = "";
  } else {
    dom.globalError.classList.remove("hidden");
    dom.globalError.textContent = msg;
  }
}

function setValidBadge(kind, text) {
  if (state.draft) {
    kind = state.draft.error ? "err" : "warn";
    text = state.draft.error ? "输入非法" : "参数已改，待重算";
  }
  resultBadge = { kind, text };
  renderBadge();
}

function renderBadge() {
  dom.validBadge.className = `badge badge-${readingFile ? "loading" : resultBadge.kind}`;
  dom.validBadge.textContent = readingFile ? "正在读取订单，暂停下载" : resultBadge.text;
}

function showCanvasAlert(type, msg) {
  if (state.draft) {
    type = state.draft.error ? "err" : "warn";
    msg = (state.draft.error ? `输入非法：${state.draft.error}。` : "")
      + "参数尚未重算。当前展示上次结果，重新运行后可下载。";
  }
  if (!msg) {
    dom.canvasAlert.className = "canvas-alert hidden";
    dom.canvasAlert.textContent = "";
  } else {
    dom.canvasAlert.className = `canvas-alert alert-${type}`;
    dom.canvasAlert.textContent = msg;
  }
}

async function fetchExampleJson(name) {
  const resp = await fetch(`./examples/${name}`);
  if (!resp.ok) throw new Error(`加载示例失败: ${name} (${resp.status})`);
  return resp.json();
}

function updateDebugHandle() {
  window.__PANELSAW_DEBUG__ = {
    backend: state.engine ? state.engine.backend : "unavailable",
    wasmUrl: state.engine ? state.engine.wasmUrl : null,
    wasmBytes: state.engine ? state.engine.byteLength : 0,
    callCount: state.engine ? state.engine.callCount : 0,
    mode: state.mode,
    currentStep: state.currentStep,
    lastResult: state.activeJsonResult,
  };
}

// === Interactive proportional SVG canvas renderer (safe SVG DOM, zero raw HTML) ===
function renderCanvas() {
  const svg = dom.cutSvg;
  svg.replaceChildren();
  const rep = state.activeReplayBody;
  if (!rep || !rep.board) {
    const t = svgEl("text", { x: 450, y: 270, "text-anchor": "middle", fill: "#64748b", "font-size": 14 }, "当前无可视化板材（请检查输入或库存状态）");
    svg.appendChild(t);
    renderReplayStatus(null, null);
    return;
  }

  const defs = svgEl("defs");
  const pat = svgEl("pattern", { id: "web-scrap-hatch", width: 8, height: 8, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" });
  pat.appendChild(svgEl("rect", { width: 8, height: 8, fill: "#f1f5f9" }));
  pat.appendChild(svgEl("line", { x1: 0, y1: 0, x2: 0, y2: 8, stroke: "#94a3b8", "stroke-width": 2 }));
  defs.appendChild(pat);
  svg.appendChild(defs);

  const vw = 900;
  const vh = 520;
  svg.setAttribute("viewBox", `0 0 ${vw} ${vh}`);

  const padX = 56;
  const padY = 44;
  const maxW = vw - padX * 2;
  const maxH = vh - padY * 2;
  const scale = Math.min(maxW / rep.board.width, maxH / rep.board.height);
  const drawW = rep.board.width * scale;
  const drawH = rep.board.height * scale;
  const ox = (vw - drawW) / 2;
  const oy = (vh - drawH) / 2;

  const gRoot = svgEl("g", {
    transform: `translate(${(vw / 2 + state.panX).toFixed(2)} ${(vh / 2 + state.panY).toFixed(2)}) scale(${state.zoom.toFixed(3)}) translate(${(-vw / 2).toFixed(2)} ${(-vh / 2).toFixed(2)})`,
  });
  svg.appendChild(gRoot);

  // Raw board outer rect (trim margin)
  gRoot.appendChild(svgEl("rect", {
    x: ox, y: oy, width: drawW, height: drawH,
    fill: "#e2e8f0", stroke: "#334155", "stroke-width": 1.6,
  }));

  // Usable area
  if (rep.usable_rect) {
    const u = rep.usable_rect;
    gRoot.appendChild(svgEl("rect", {
      x: ox + u.x * scale, y: oy + u.y * scale,
      width: u.width * scale, height: u.height * scale,
      fill: "#ffffff", stroke: "#94a3b8", "stroke-width": 1,
    }));
  }

  const frame = reconstructReplayFrame(rep, state.currentStep);
  const firstIssue = !rep.is_valid && rep.validation && rep.validation.issues && rep.validation.issues.length > 0
    ? rep.validation.issues[0]
    : null;

  // Render panels at current step
  for (let i = 0; i < frame.panels.length; i += 1) {
    const p = frame.panels[i];
    const px = ox + p.rect.x * scale;
    const py = oy + p.rect.y * scale;
    const pw = p.rect.width * scale;
    const ph = p.rect.height * scale;

    let fill = "#fef9c3";
    let stroke = "#a16207";
    let label = `N${p.node_id}`;
    if (p.role === "finished_part") {
      fill = "#dbeafe"; stroke = "#1d4ed8";
      label = `${displayPartId(p.part_id)}${p.rotated ? " [R]" : ""}`;
    } else if (p.role === "reusable_remnant") {
      fill = "#dcfce7"; stroke = "#15803d";
      label = `余料 ${p.remnant_id || `N${p.node_id}`}`;
    } else if (p.role === "scrap") {
      fill = "url(#web-scrap-hatch)"; stroke = "#64748b";
      label = "废料";
    } else if (p.role === "unclassified_remnant") {
      fill = "#dcfce7"; stroke = "#15803d";
      label = `余料 N${p.node_id}`;
    }

    // Highlight conflict parent panel if invalid
    if (firstIssue && firstIssue.parent_id === p.node_id) {
      fill = "#fee2e2";
      stroke = "#dc2626";
    }

    const rEl = svgEl("rect", {
      x: px, y: py, width: pw, height: ph,
      fill, stroke, "stroke-width": firstIssue && firstIssue.parent_id === p.node_id ? 2.5 : 1.2,
    });
    const titleEl = svgEl("title", {}, `${label} | ${p.rect.width}×${p.rect.height} mm | 面积 ${p.area} mm² | 坐标 (${p.rect.x}, ${p.rect.y})`);
    rEl.appendChild(titleEl);
    gRoot.appendChild(rEl);

    if (pw >= 86 && ph >= 38) {
      const maxChars = Math.max(4, Math.min(20, Math.floor(pw / 7.5) - 1));
      const shown = label.length > maxChars ? `${label.slice(0, maxChars - 1)}…` : label;
      gRoot.appendChild(svgEl("text", {
        x: px + pw / 2, y: py + ph / 2 - 4,
        "text-anchor": "middle", "font-size": 11, "font-weight": "700", fill: "#0f172a",
      }, shown));
      gRoot.appendChild(svgEl("text", {
        x: px + pw / 2, y: py + ph / 2 + 12,
        "text-anchor": "middle", "font-size": 10, fill: "#334155",
      }, `${p.rect.width}×${p.rect.height}`));
    } else if (pw >= 24 && ph >= 18) {
      gRoot.appendChild(svgEl("text", {
        x: px + pw / 2, y: py + ph / 2 + 3.5,
        "text-anchor": "middle", "font-size": 9, "font-weight": "700", fill: "#0f172a",
      }, `N${p.node_id}`));
    }
  }

  // Highlight current step's parent outline (dashed amber/red)
  if (frame.currentCut) {
    const pr = frame.currentCut.parent_rect;
    gRoot.appendChild(svgEl("rect", {
      x: ox + pr.x * scale, y: oy + pr.y * scale,
      width: pr.width * scale, height: pr.height * scale,
      fill: "none", stroke: "#d97706", "stroke-width": 2.2, "stroke-dasharray": "6,4",
    }));
  }

  // Render executed cuts (past + current)
  const placedBadges = [];
  for (let i = 0; i < frame.pastCuts.length; i += 1) {
    const st = frame.pastCuts[i];
    const isCurrent = i === frame.pastCuts.length - 1;
    const kx = ox + st.kerf_rect.x * scale;
    const ky = oy + st.kerf_rect.y * scale;
    const kw = st.kerf_rect.width * scale;
    const kh = st.kerf_rect.height * scale;

    if (st.kerf > 0) {
      gRoot.appendChild(svgEl("rect", {
        x: kx, y: ky, width: kw, height: kh,
        fill: isCurrent ? "#fb923c" : "#fed7aa",
        stroke: isCurrent ? "#c2410c" : "#ea580c",
        "stroke-width": isCurrent ? 1.4 : 0.7,
      }));
    }
    const isV = st.direction === "vertical";
    const x1 = isV ? kx + kw / 2 : kx;
    const y1 = isV ? ky : ky + kh / 2;
    const x2 = isV ? kx + kw / 2 : kx + kw;
    const y2 = isV ? ky + kh : ky + kh / 2;
    gRoot.appendChild(svgEl("line", {
      x1, y1, x2, y2,
      stroke: isCurrent ? "#dc2626" : "#ea580c",
      "stroke-width": isCurrent ? 2.4 : 1.2,
      "stroke-dasharray": isCurrent ? "none" : "4,3",
    }));

    // Collision-avoided step badge
    const baseX = (x1 + x2) / 2;
    const baseY = (y1 + y2) / 2;
    let bx = baseX;
    let by = baseY;
    for (const off of [0, -24, 24, -48, 48, -72, 72]) {
      const cx = isV ? baseX : Math.max(kx + 12, Math.min(kx + kw - 12, baseX + off));
      const cy = isV ? Math.max(ky + 12, Math.min(ky + kh - 12, baseY + off)) : baseY;
      const hit = placedBadges.some(([px, py]) => (cx - px) ** 2 + (cy - py) ** 2 < 576);
      if (!hit) { bx = cx; by = cy; break; }
    }
    placedBadges.push([bx, by]);
    const stageColor = st.stage === 1 ? "#ea580c" : st.stage === 2 ? "#0284c7" : "#7c3aed";
    gRoot.appendChild(svgEl("circle", {
      cx: bx, cy: by, r: isCurrent ? 11 : 9,
      fill: isCurrent ? "#dc2626" : stageColor,
      stroke: "#ffffff", "stroke-width": 1.6,
    }));
    gRoot.appendChild(svgEl("text", {
      x: bx, y: by + 3.2,
      "text-anchor": "middle", "font-size": 9, "font-weight": "700", fill: "#ffffff",
    }, String(st.step)));
  }

  // Board outer dimension text
  gRoot.appendChild(svgEl("text", {
    x: ox + drawW / 2, y: oy - 10,
    "text-anchor": "middle", "font-size": 12, "font-weight": "600", fill: "#334155",
  }, `原板 ${rep.board.width} × ${rep.board.height} mm | 锯缝 ${rep.rules.kerf} mm | 上限 ${rep.rules.max_stages}-stage`));

  renderReplayStatus(rep, frame);
}

// The report can contain failed strategies even when this batch has no board.
function renderReplayStatus(rep, frame) {
  const totalSteps = rep?.steps?.length || 0;
  const step = frame?.step ?? 0;
  for (const control of document.querySelectorAll("#replay-bar button, #play-speed, #step-slider")) {
    control.disabled = totalSteps === 0;
  }
  dom.stepSlider.max = String(totalSteps);
  dom.stepSlider.value = String(step);
  dom.stepIndicator.textContent = `Step ${step} / ${totalSteps}`;
  if (!rep) {
    dom.stepSummary.textContent = "当前无可回放板材";
  } else if (frame.currentCut) {
    const c = frame.currentCut;
    const dirZh = c.direction === "vertical" ? "纵切 (V)" : "横切 (H)";
    dom.stepSummary.textContent = `第 ${c.step} 刀 | Stage ${c.stage} ${dirZh} | 父板 N${c.parent_id} 位置 ${c.position}mm → 子板 N${c.first_child_id}, N${c.second_child_id} | 本刀锯缝 ${c.step_kerf_loss} mm²`;
  } else {
    dom.stepSummary.textContent = `Step 0 初始可用区 (${rep.usable_rect ? `${rep.usable_rect.width}×${rep.usable_rect.height}` : "无效"} mm) · 尚未落刀`;
  }

  dom.zoomLabel.textContent = `${Math.round(state.zoom * 100)}%`;
  renderDockTable();
}

function syncDownloads() {
  const result = state.activeJsonResult;
  const blocked = readingFile || !!state.draft;
  document.getElementById("btn-download-svg").disabled = blocked || !state.activeSvgText;
  document.getElementById("btn-download-json").disabled = blocked ||
    (state.mode === "replay" ? !result?.plan : !result);
}

function setActiveReplay(replayBody, boardList = [], boardIdx = 0, svgText = "", jsonResult = null, jumpToEnd = true) {
  stopPlayback();
  state.activeReplayBody = replayBody;
  state.activeBoardList = boardList;
  state.activeBoardIdx = boardIdx;
  state.activeSvgText = replayBody?.board ? svgText : "";
  state.activeJsonResult = jsonResult;
  syncDownloads();
  const total = replayBody && replayBody.steps ? replayBody.steps.length : 0;
  state.currentStep = jumpToEnd ? total : 0;

  dom.boardSelector.replaceChildren();
  if (boardList.length > 1) {
    dom.boardSelectorWrap.classList.remove("hidden");
    boardList.forEach((b, idx) => {
      const opt = document.createElement("option");
      opt.value = String(idx);
      opt.textContent = b.stock_id ? `板材 #${idx + 1}: ${b.stock_id}` : `板材 #${idx + 1}`;
      if (idx === boardIdx) opt.selected = true;
      dom.boardSelector.appendChild(opt);
    });
  } else {
    dom.boardSelectorWrap.classList.add("hidden");
  }
  renderCanvas();
  updateDebugHandle();
}

// === Dock bottom table (complete cuts & leaves, zero 18-cut/16-leaf truncation) ===
function renderDockTable() {
  const rep = state.activeReplayBody;
  if (state.dockTab === "cuts") {
    const steps = (rep && rep.steps) || [];
    if (steps.length === 0) {
      dom.dockContent.innerHTML = `<p class="muted">当前方案共 0 刀。</p>`;
      return;
    }
    const rows = steps.map((s) => {
      const cls = s.step === state.currentStep ? "clickable row-active" : "clickable";
      return `<tr class="${cls}" data-jump-step="${s.step}">
        <td class="mono">#${s.step}</td>
        <td class="mono">Stage ${s.stage}</td>
        <td>${s.direction === "vertical" ? "纵切 (V)" : "横切 (H)"}</td>
        <td class="mono">N${s.parent_id} (${s.parent_rect.width}×${s.parent_rect.height})</td>
        <td class="mono">${s.position} mm</td>
        <td class="mono">N${s.first_child_id} (${s.first_child_rect.width}×${s.first_child_rect.height})</td>
        <td class="mono">N${s.second_child_id} (${s.second_child_rect.width}×${s.second_child_rect.height})</td>
        <td class="mono">${s.step_kerf_loss}</td>
        <td class="mono">${s.cumulative_kerf_loss}</td>
        <td class="mono">${s.step_area_balance_error}</td>
      </tr>`;
    }).join("");
    dom.dockContent.innerHTML = `<table class="data-table">
      <thead><tr><th>刀次</th><th>阶段</th><th>方向</th><th>父板</th><th>位置</th><th>子板 A</th><th>子板 B</th><th>本刀锯缝(mm²)</th><th>累计锯缝(mm²)</th><th>误差</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>`;
    dom.dockContent.querySelectorAll("tr[data-jump-step]").forEach((tr) => {
      tr.addEventListener("click", () => {
        stopPlayback();
        state.currentStep = Number(tr.dataset.jumpStep);
        renderCanvas();
      });
    });
  } else if (state.dockTab === "panels") {
    const frame = rep ? reconstructReplayFrame(rep, state.currentStep) : { panels: [] };
    if (frame.panels.length === 0) {
      dom.dockContent.innerHTML = `<p class="muted">无叶节点数据。</p>`;
      return;
    }
    const roleLabel = (r) => ({
      finished_part: "成品",
      reusable_remnant: "可回收余料",
      scrap: "不可回收废料",
      unclassified_remnant: "剩余板",
      active: "待切活动子板",
    }[r] || r);
    const rows = frame.panels.map((p) => `<tr>
      <td class="mono">N${p.node_id}</td>
      <td>${escHtml(roleLabel(p.role))}</td>
      <td class="mono">${escHtml(p.part_id ? displayPartId(p.part_id) : p.remnant_id || "—")}</td>
      <td class="mono">${p.rect.width} × ${p.rect.height} mm</td>
      <td class="mono">(${p.rect.x}, ${p.rect.y})</td>
      <td class="mono">${p.area} mm²</td>
      <td>${p.rotated === true ? "已旋转 90°" : p.rotated === false ? "未旋转" : "—"}</td>
    </tr>`).join("");
    dom.dockContent.innerHTML = `<table class="data-table">
      <thead><tr><th>节点</th><th>类别</th><th>标识</th><th>尺寸</th><th>坐标</th><th>面积</th><th>旋转</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>`;
  } else {
    renderExtraDock();
  }
}

function renderExtraDock() {
  if (state.mode === "remnant" && state.remnantResult && state.remnantResult.ok) {
    const exec = state.remnantResult.execution;
    const rows = exec.ledger.batches.map((b, i) => {
      const replay = exec.batch_replays[i];
      const stats = replay?.is_valid && replay.validation.recomputed_stats;
      return `<tr>
      <td class="mono">${escHtml(b.order.batch_id)}</td>
      <td class="mono">${escHtml(b.plan.status)}</td>
      ${stats ? `<td class="mono">${stats.delivered_parts_area}</td>
      <td class="mono">${stats.consumed_new_board_area}</td>
      <td class="mono">${stats.consumed_remnant_area}</td>
      <td class="mono">${stats.recovered_remnant_area}</td>
      <td class="mono">${stats.kerf_loss}</td>
      <td class="mono">${stats.scrap_area}</td>`
      : '<td colspan="6">校验未通过，交付未确认</td>'}
      <td><button class="btn btn-sm" data-view-rem-batch="${i}">查看画布</button></td>
    </tr>`;
    }).join("");
    dom.dockContent.innerHTML = `<table class="data-table">
      <thead><tr><th>批次</th><th>状态</th><th>成品(mm²)</th><th>新板(mm²)</th><th>余料领用(mm²)</th><th>回收余料(mm²)</th><th>锯缝(mm²)</th><th>废料(mm²)</th><th>操作</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>`;
    dom.dockContent.querySelectorAll("button[data-view-rem-batch]").forEach((btn) => {
      bindPanelAction(btn, () => {
        state.remnantBatchIdx = Number(btn.dataset.viewRemBatch);
        syncRemnantCanvas();
      }, "data-view-rem-batch");
    });
  } else if (state.mode === "compare" && state.compareResult && state.compareResult.ok) {
    const cmp = state.compareResult.comparison;
    const isCross = cmp.kind === "cross_batch_strategy_comparison";
    const rows = cmp.strategies.map((s) => {
      const activeCls = s.stock_strategy === state.selectedCompareStrategy ? "clickable row-active" : "clickable";
      if (s.aborted || !s.is_valid) {
        const reason = s.aborted ? `已尝试 ${s.executed_batch_count}/${s.planned_batch_count} 批` : "校验未通过";
        return `<tr class="${activeCls} row-err" data-pick-strat="${escHtml(s.stock_strategy)}">
          <td class="mono">#${s.rank}</td><td class="mono">${escHtml(s.strategy_id)}</td>
          <td colspan="10">${reason}，交付总量未确认</td><td>FAIL</td></tr>`;
      }
      const utilStr = isCross ? fmtPct(s.cross_batch_utilization) : fmtPct(s.single_batch_utilization);
      const extOrReuse = isCross
        ? `${s.external_input_material_area} (加工 ${s.processed_material_area})`
        : fmtPct(s.remnant_reuse_rate);
      return `<tr class="${activeCls}" data-pick-strat="${escHtml(s.stock_strategy)}">
        <td class="mono">#${s.rank}</td>
        <td class="mono">${escHtml(s.strategy_id)}</td>
        <td class="mono">${s.delivered_part_count} / ${s.unplaced_part_count}</td>
        <td class="mono">${s.consumed_new_board_count} (${s.consumed_new_board_area})</td>
        <td class="mono">${s.consumed_remnant_count} (${s.consumed_remnant_area})</td>
        <td class="mono">${s.delivered_parts_area}</td>
        <td class="mono">${utilStr}</td>
        <td class="mono">${extOrReuse}</td>
        <td class="mono">${s.kerf_loss}</td>
        <td class="mono">${s.trim_loss}</td>
        <td class="mono">${s.scrap_area}</td>
        <td class="mono">${s.total_cuts}</td>
        <td class="mono">PASS (${s.area_balance_error})</td>
      </tr>`;
    }).join("");
    const col8 = isCross ? "外部投入(mm²)" : "余料复用率";
    dom.dockContent.innerHTML = `<table class="data-table">
      <thead><tr><th>排名</th><th>策略</th><th>交付/未交</th><th>新板(张/mm²)</th><th>余料(块/mm²)</th><th>成品(mm²)</th><th>${isCross ? "跨批次利用率" : "单批利用率"}</th><th>${col8}</th><th>锯缝</th><th>修边</th><th>废料</th><th>刀次</th><th>校验(误差)</th></tr></thead>
      <tbody>${rows}</tbody>
    </table>`;
    dom.dockContent.querySelectorAll("tr[data-pick-strat]").forEach((tr) => {
      tr.addEventListener("click", () => {
        state.selectedCompareStrategy = tr.dataset.pickStrat;
        state.selectedCompareBatchIdx = 0;
        syncCompareCanvas();
      });
    });
  } else {
    dom.dockContent.innerHTML = `<p class="muted">在「跨订单余料」或「三策略对比」模式下展示详细批次/策略对照表。</p>`;
  }
}

// =========================================================================
// MODE 1: Single-Board Step-by-Step Replay & Live Editor (Case A)
// =========================================================================
// Single-line inputs strip CR/LF and HTML replaces NUL. Escape the backslash
// itself so a literal backslash followed by n stays distinct from a newline.
const idEscapes = { "\\": "\\", "\n": "n", "\r": "r", "\t": "t", "\0": "0" };
const idChars = Object.fromEntries(Object.entries(idEscapes).map(([ch, code]) => [code, ch]));

function displayPartId(id) {
  return id.replace(/[\\\n\r\t\0]/g, ch => "\\" + idEscapes[ch]);
}

function readPartId(text) {
  return text.replace(/\\([\\nrt0])/g, (_, code) => idChars[code]);
}

function renderSingleModeLeft() {
  const o = state.singleOrder;
  const r = o.rules;
  dom.leftTitle.textContent = "单板分级工艺与需求编辑 (Case A)";
  const partRows = o.parts.map((p, idx) => `
    <div class="part-row" role="group" aria-label="板件 ${idx + 1}" data-pidx="${idx}">
      <input type="text" data-pf="id" value="${escHtml(displayPartId(p.id))}" aria-label="板件ID" aria-describedby="part-id-help" />
      <input type="text" inputmode="numeric" data-pf="width" value="${escHtml(p.width)}" aria-label="宽" />
      <input type="text" inputmode="numeric" data-pf="height" value="${escHtml(p.height)}" aria-label="高" />
      <label title="允许旋转90°" style="font-size:11px;display:flex;align-items:center;gap:2px;">
        <input type="checkbox" aria-label="允许旋转 90 度" data-pf="allow_rotate" ${p.allow_rotate ? "checked" : ""} />旋
      </label>
      <button class="btn btn-sm btn-danger" data-del-part="${idx}" aria-label="删除板件 ${idx + 1}" title="删除">×</button>
    </div>
  `).join("");

  dom.leftBody.innerHTML = `
    <div class="form-section">
      <h3>快速切换预设</h3>
      <div class="btn-row">
        <button class="btn btn-sm" id="preset-a-3stage">Case A (3-stage 完整)</button>
        <button class="btn btn-sm" id="preset-a-2stage">Case A (2-stage 部分)</button>
      </div>
    </div>
    <div class="form-section">
      <h3>原板与直切工艺</h3>
      <div class="grid-2">
        <div class="field"><label for="in-bw">原板宽 (mm)</label><input id="in-bw" type="text" inputmode="numeric" value="${escHtml(o.board.width)}" /></div>
        <div class="field"><label for="in-bh">原板高 (mm)</label><input id="in-bh" type="text" inputmode="numeric" value="${escHtml(o.board.height)}" /></div>
      </div>
      <div class="grid-2">
        <div class="field"><label for="in-kerf">锯缝 kerf (mm)</label><input id="in-kerf" type="text" inputmode="numeric" value="${escHtml(r.kerf)}" /></div>
        <div class="field"><label for="in-stages">最大阶段数</label>
          <select id="in-stages">
            <option value="2" ${r.max_stages === 2 ? "selected" : ""}>2-stage</option>
            <option value="3" ${r.max_stages === 3 ? "selected" : ""}>3-stage</option>
          </select>
        </div>
      </div>
      <div class="field"><label for="in-cut-strat">规划策略</label>
        <select id="in-cut-strat">
          <option value="vertical-first" ${state.singleCutStrategy === "vertical-first" ? "selected" : ""}>VerticalFirst (优先纵切)</option>
          <option value="horizontal-first" ${state.singleCutStrategy === "horizontal-first" ? "selected" : ""}>HorizontalFirst (优先横切)</option>
        </select>
      </div>
      <div class="grid-4">
        <div class="field"><label for="in-tl">左修边</label><input id="in-tl" type="text" inputmode="numeric" value="${escHtml(r.trim_left || 0)}" /></div>
        <div class="field"><label for="in-tr">右修边</label><input id="in-tr" type="text" inputmode="numeric" value="${escHtml(r.trim_right || 0)}" /></div>
        <div class="field"><label for="in-tt">上修边</label><input id="in-tt" type="text" inputmode="numeric" value="${escHtml(r.trim_top || 0)}" /></div>
        <div class="field"><label for="in-tb">下修边</label><input id="in-tb" type="text" inputmode="numeric" value="${escHtml(r.trim_bottom || 0)}" /></div>
      </div>
    </div>
    <div class="form-section">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:6px;">
        <h3 style="margin:0;">需求板件 (ID / 宽 / 高 / 旋转)</h3>
        <button class="btn btn-sm" id="btn-add-part">+ 新增板件</button>
      </div>
      <p class="muted" id="part-id-help">ID 中用 <code>\\n</code> 表示换行，<code>\\r</code> 表示回车，<code>\\t</code> 表示制表符，<code>\\0</code> 表示空字符。输入反斜线请写 <code>\\\\</code>。</p>
      ${partRows}
      <button class="btn btn-primary" id="btn-run-single" style="width:100%;margin-top:8px;">调用 MoonBit 引擎重新规划</button>
    </div>
  `;

  // A rejected order must keep its original limit until the user corrects it.
  if (r.max_stages !== 2 && r.max_stages !== 3) {
    const invalid = new Option(`${r.max_stages}（无效，请选择 2 或 3）`, String(r.max_stages), true, true);
    invalid.disabled = true;
    dom.leftBody.querySelector("#in-stages").add(invalid, 0);
  }
  dom.leftBody.querySelector("#preset-a-3stage").disabled = !state.examples.caseA3;
  dom.leftBody.querySelector("#preset-a-2stage").disabled = !state.examples.caseA2;
  for (const [stages, preset] of [[3, state.examples.caseA3], [2, state.examples.caseA2]]) {
    bindPanelAction(dom.leftBody.querySelector(`#preset-a-${stages}stage`), () => {
      state.singleCutStrategy = dom.leftBody.querySelector("#in-cut-strat").value;
      state.singleOrder = structuredClone(preset);
      renderSingleModeLeft();
      runSinglePlan();
    });
  }
  bindPanelAction(dom.leftBody.querySelector("#btn-add-part"), () => {
    const err = readSingleFormIntoState();
    if (err) { markDraft(err); return; }
    const parts = state.singleOrder.parts;
    const used = new Set(parts.map(p => p.id));
    let next = parts.length + 1;
    while (used.has(`P${next}`)) next++;
    parts.push({ id: `P${next}`, width: 200, height: 200, allow_rotate: false });
    renderSingleModeLeft();
    runSinglePlan();
  });
  dom.leftBody.querySelectorAll("button[data-del-part]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const err = readSingleFormIntoState();
      if (err) { markDraft(err); return; }
      const index = Number(btn.dataset.delPart);
      const focused = document.activeElement === btn;
      state.singleOrder.parts.splice(index, 1);
      renderSingleModeLeft();
      runSinglePlan();
      if (focused) {
        const ids = dom.leftBody.querySelectorAll('[data-pf="id"]');
        (ids[Math.min(index, ids.length - 1)] ?? dom.leftBody.querySelector("#btn-add-part")).focus();
      }
    });
  });
  dom.leftBody.querySelector("#btn-run-single").addEventListener("click", () => {
    const err = readSingleFormIntoState();
    if (err) { markDraft(err); return; }
    runSinglePlan();
  });
  ["#in-stages", "#in-cut-strat"].forEach((sel) => {
    dom.leftBody.querySelector(sel).addEventListener("change", () => {
      const err = readSingleFormIntoState();
      if (err) { markDraft(err); return; }
      runSinglePlan();
    });
  });
}

// A view switch can rebuild the form. Keep raw text, including invalid values,
// separate from the submitted order. Replacing the order also replaces its key.
const draftsByOrder = new WeakMap();

function formOrder() {
  if (state.mode === "replay") return state.singleOrder;
  if (state.mode === "remnant") return state.remnantOrder;
  if (state.mode === "compare") return currentCompareOrder();
  return null;
}

function saveDraft() {
  if (!state.draft) return;
  const { order, error, direction } = state.draft;
  // Adding or deleting a part submits the form, so row order is stable
  // for an unsubmitted draft on the same order.
  const values = Array.from(dom.leftBody.querySelectorAll("input, select"),
    field => field.type === "checkbox" ? field.checked : field.value);
  draftsByOrder.set(order, { error, values, direction });
  state.draft = null;
}

function restoreDraft() {
  const order = formOrder();
  const draft = draftsByOrder.get(order);
  if (!draft) return;
  draftsByOrder.delete(order);
  dom.leftBody.querySelectorAll("input, select").forEach((field, i) => {
    if (field.type === "checkbox") field.checked = draft.values[i];
    else field.value = draft.values[i];
  });
  markDraft(draft.error);
}

function markDraft(error = "") {
  stopPlayback();
  state.draft = { order: formOrder(), error, direction: state.compareCutStrategy };
  syncDownloads();
  showGlobalError(error ? `参数校验失败（未执行规划）：${error}` : "");
  setValidBadge();
  showCanvasAlert();
}

function readSingleFormIntoState() {
  const bw = parseStrictInt32(dom.leftBody.querySelector("#in-bw").value, "原板宽", 1, MAX_DIMENSION);
  if (!bw.ok) return bw.error;
  const bh = parseStrictInt32(dom.leftBody.querySelector("#in-bh").value, "原板高", 1, MAX_DIMENSION);
  if (!bh.ok) return bh.error;
  const kerf = parseStrictInt32(dom.leftBody.querySelector("#in-kerf").value, "锯缝 kerf", 0, MAX_KERF);
  if (!kerf.ok) return kerf.error;
  const stages = parseStrictInt32(dom.leftBody.querySelector("#in-stages").value, "最大阶段数", 2, 3);
  if (!stages.ok) return stages.error;
  const tl = parseStrictInt32(dom.leftBody.querySelector("#in-tl").value, "左修边", 0, MAX_TRIM);
  if (!tl.ok) return tl.error;
  const tr = parseStrictInt32(dom.leftBody.querySelector("#in-tr").value, "右修边", 0, MAX_TRIM);
  if (!tr.ok) return tr.error;
  const tt = parseStrictInt32(dom.leftBody.querySelector("#in-tt").value, "上修边", 0, MAX_TRIM);
  if (!tt.ok) return tt.error;
  const tb = parseStrictInt32(dom.leftBody.querySelector("#in-tb").value, "下修边", 0, MAX_TRIM);
  if (!tb.ok) return tb.error;

  const rows = dom.leftBody.querySelectorAll(".part-row");
  const nextParts = [];
  for (let i = 0; i < rows.length; i += 1) {
    const row = rows[i];
    const id = readPartId(row.querySelector('[data-pf="id"]').value);
    const pw = parseStrictInt32(row.querySelector('[data-pf="width"]').value, `板件 #${i + 1} 宽度`, 1, MAX_DIMENSION);
    if (!pw.ok) return pw.error;
    const ph = parseStrictInt32(row.querySelector('[data-pf="height"]').value, `板件 #${i + 1} 高度`, 1, MAX_DIMENSION);
    if (!ph.ok) return ph.error;
    nextParts.push({
      id,
      width: pw.value,
      height: ph.value,
      allow_rotate: row.querySelector('[data-pf="allow_rotate"]').checked,
    });
  }
  const o = state.singleOrder;
  o.board.width = bw.value;
  o.board.height = bh.value;
  o.rules.kerf = kerf.value;
  o.rules.max_stages = stages.value;
  o.rules.trim_left = tl.value;
  o.rules.trim_right = tr.value;
  o.rules.trim_top = tt.value;
  o.rules.trim_bottom = tb.value;
  state.singleCutStrategy = dom.leftBody.querySelector("#in-cut-strat").value;
  o.parts = nextParts;
  return null;
}

// Only call with verified totals. Validity alone does not imply a full order.
function deliveryText(done, missing) {
  return `${missing ? "部分" : "全部"}交付 ${done}/${done + missing} 件`;
}

function showDelivery(done, missing, scope, ids = []) {
  const summary = deliveryText(done, missing);
  if (!missing) {
    setValidBadge("ok", `校验 PASS · ${scope}${summary}`);
    showCanvasAlert("", "");
    return;
  }
  setValidBadge("warn", `校验通过 · ${scope}${summary}`);
  const preview = ids.slice(0, 3).map(id => {
    const chars = Array.from(displayPartId(id));
    return chars.length > 32 ? chars.slice(0, 32).join("") + "…" : chars.join("");
  });
  const detail = preview.length
    ? `${scope === "整单" ? "本批" : ""}未完成板件 [${preview.join("、")}${ids.length > 3 ? "…" : ""}]。`
    : "";
  showCanvasAlert("warn", `${scope}${summary}，未完成 ${missing} 件。${detail}请核对方案 JSON 中的缺件清单。`);
}

function batchDelivery(replay) {
  const stats = replay?.is_valid && replay.validation.recomputed_stats;
  return stats
    ? "本批" + deliveryText(stats.delivered_part_count, stats.unplaced_part_count)
    : "本批校验未通过，交付未确认";
}

function runSinglePlan() {
  if (!state.engine) return;
  state.draft = null;
  showGlobalError("");
  const hasPending = state.pendingSingleResult
    && state.pendingSingleOrder === state.singleOrder
    && state.pendingSingleStrategy === state.singleCutStrategy;
  const pendingResult = hasPending ? state.pendingSingleResult : null;
  clearPendingImportResults();
  const res = hasPending
    ? pendingResult
    : state.engine.planSingle(state.singleOrder, state.singleCutStrategy);
  state.singleResult = res;
  if (!res.ok) {
    setValidBadge("err", "输入非法");
    showCanvasAlert("err", `引擎拒绝输入: ${res.error_message}`);
    dom.rightBody.innerHTML = `<div class="ledger-box"><strong>错误码:</strong> <span class="mono">${escHtml(res.error_code)}</span><br/>${escHtml(res.error_message)}</div>`;
    setActiveReplay(null, [], 0, "", res, true);
    return;
  }

  const p = res.plan.plan;
  const v = res.validation;
  dom.canvasTitle.textContent = `单板逐刀回放 (${state.singleOrder.rules.max_stages}-stage · ${state.singleCutStrategy})`;
  const st = v.is_valid && v.result.recomputed_stats;
  if (!st) {
    const noPlan = p.status === "no_plan_found";
    const first = v.result.issues[0];
    setValidBadge(noPlan ? "warn" : "err", noPlan ? "当前策略未找到方案" : "校验失败");
    dom.canvasSubtitle.textContent = "校验未通过，交付未确认";
    showCanvasAlert(noPlan ? "warn" : "err", noPlan
      ? "当前策略未找到可行方案，订单可行性仍未确定。"
      : first ? `校验失败 [${first.code}] ${first.message}` : "校验失败");
    dom.rightBody.textContent = first ? `[${first.code}] ${first.message}` : "校验未通过";
    setActiveReplay(res.replay.replay, [res.replay.replay], 0, res.svg, res, true);
    return;
  }

  const ids = p.unplaced_part_ids;
  showDelivery(st.placed_part_count, ids.length, "单板", ids);
  dom.canvasSubtitle.textContent = `${deliveryText(st.placed_part_count, ids.length)} | 刀次 ${st.cut_count}`;
  const unplacedText = ids.map(displayPartId).join(", ") || "无";
  const utilPct = BigInt(st.board_area) > 0n
    ? `${(Number((BigInt(st.parts_area) * 10000n) / BigInt(st.board_area)) / 100).toFixed(2)}%`
    : "N/A";

  dom.rightBody.innerHTML = `
    <div class="kv-grid">
      <div class="kv-card ${p.status === "complete" ? "ok" : "warn"}"><div class="k">规划状态</div><div class="v">${escHtml(p.status)}</div></div>
      <div class="kv-card ok"><div class="k">独立校验</div><div class="v">PASS</div></div>
      <div class="kv-card"><div class="k">成品交付</div><div class="v">${st.placed_part_count} / ${state.singleOrder.parts.length}</div></div>
      <div class="kv-card"><div class="k">实际阶段 / 刀次</div><div class="v">${st.stages_used}-stage / ${st.cut_count} 刀</div></div>
    </div>
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">精确整数面积账本 (mm²)</div>
      <div class="ledger-row"><span>原板总面积</span><span class="mono">${st.board_area}</span></div>
      <div class="ledger-row"><span>四边修边损耗</span><span class="mono">${st.trim_loss}</span></div>
      <div class="ledger-row"><span>成品板件总面积</span><span class="mono">${st.parts_area}</span></div>
      <div class="ledger-row"><span>全部锯缝损耗</span><span class="mono">${st.kerf_loss}</span></div>
      <div class="ledger-row"><span>剩余矩形面积</span><span class="mono">${st.remnant_area}</span></div>
      <div class="ledger-row total"><span>面积守恒误差</span><span class="mono">${v.result.area_balance_error} mm²</span></div>
      <div class="ledger-row"><span>原板成品占比</span><span class="mono">${utilPct}</span></div>
    </div>
    <div class="ledger-box">
      <div class="ledger-row"><span>未完成板件</span><span class="mono">${escHtml(unplacedText)}</span></div>
      <div class="ledger-row"><span>校验范围</span><span class="mono">${escHtml(v.conclusion_scope)}</span></div>
    </div>
  `;

  setActiveReplay(res.replay.replay, [res.replay.replay], 0, res.svg, res, true);
}

// =========================================================================
// MODE 2: Cross-Order Remnant Reuse & Lineage (Case B)
// =========================================================================
function renderRemnantModeLeft() {
  const doc = state.remnantOrder;
  const rec = doc?.batches?.[0]?.order?.recovery || { min_width: 0, min_height: 0, min_area: "0" };
  dom.leftTitle.textContent = "跨订单余料复用与回收阈值 (Case B)";
  const stocksHtml = buildRemnantLineageList();
  dom.leftBody.innerHTML = `
    <div class="form-section">
      <h3>余料回收阈值（精确整数校验，禁止静默修正）</h3>
      <div class="grid-2">
        <div class="field"><label for="rem-min-w">最小回收宽 (mm)</label><input id="rem-min-w" type="text" inputmode="numeric" value="${escHtml(rec.min_width)}" /></div>
        <div class="field"><label for="rem-min-h">最小回收高 (mm)</label><input id="rem-min-h" type="text" inputmode="numeric" value="${escHtml(rec.min_height)}" /></div>
      </div>
      <div class="field"><label for="rem-min-a">最小回收面积 (mm², 精确 Int64)</label><input id="rem-min-a" type="text" inputmode="numeric" value="${escHtml(rec.min_area)}" /></div>
      <button class="btn btn-primary" id="btn-run-remnant" style="width:100%;">重新运行跨订单余料流转</button>
    </div>
    <div class="form-section">
      <h3>流转库存与余料追踪（点击查看来源链）</h3>
      ${stocksHtml}
    </div>
  `;
  bindPanelAction(dom.leftBody.querySelector("#btn-run-remnant"), () => {
    const mw = parseStrictInt32(dom.leftBody.querySelector("#rem-min-w").value, "最小回收宽", 0, MAX_DIMENSION);
    if (!mw.ok) { markDraft(mw.error); return; }
    const mh = parseStrictInt32(dom.leftBody.querySelector("#rem-min-h").value, "最小回收高", 0, MAX_DIMENSION);
    if (!mh.ok) { markDraft(mh.error); return; }
    const ma = parseStrictInt64Decimal(dom.leftBody.querySelector("#rem-min-a").value, "最小回收面积", 0n, MAX_SAFE_AREA_BIGINT);
    if (!ma.ok) { markDraft(ma.error); return; }
    for (const b of state.remnantOrder.batches) {
      b.order.recovery.min_width = mw.value;
      b.order.recovery.min_height = mh.value;
      b.order.recovery.min_area = ma.value;
    }
    runRemnantMode();
  });
  dom.leftBody.querySelectorAll(".flow-card[data-stock-id]").forEach((card) => {
    card.addEventListener("click", () => {
      state.selectedStockId = card.dataset.stockId;
      for (const row of dom.leftBody.querySelectorAll(".flow-card[data-stock-id]")) {
        row.classList.toggle("selected", row === card);
        row.setAttribute("aria-pressed", String(row === card));
      }
      renderRemnantRight();
    });
  });
}

function buildRemnantLineageList() {
  if (!state.remnantResult || !state.remnantResult.ok) return `<p class="muted">等待引擎执行...</p>`;
  const batches = state.remnantResult.execution.ledger.batches || [];
  const lastInv = batches.length > 0 ? batches[batches.length - 1].closing_inventory : [];
  if (lastInv.length === 0) return `<p class="muted">无库存记录</p>`;
  return lastInv.map((item) => {
    const sel = item.id === state.selectedStockId ? " selected" : "";
    const kindZh = item.kind === "new_board" ? "原始板材" : "回收余料";
    const stZh = item.status === "available" ? "可用" : item.status === "consumed" ? "已领用消费" : "已报废";
    return `<button type="button" class="flow-card${sel}" aria-pressed="${Boolean(sel)}" data-stock-id="${escHtml(item.id)}">
      <span style="display:flex;justify-content:space-between;">
        <strong class="mono">${escHtml(item.id)}</strong>
        <span class="muted">${kindZh} · ${stZh}</span>
      </span>
      <span class="mono" style="font-size:12px;margin-top:3px;">${item.width} × ${item.height} mm (${BigInt(item.width) * BigInt(item.height)} mm²)</span>
      <span class="muted">来源批次: ${escHtml(item.source_batch_id || "—")} | 父库存: ${escHtml(item.parent_stock_id || "原板")}</span>
    </button>`;
  }).join("");
}

function showBatchError(title, res) {
  setValidBadge("err", title);
  showCanvasAlert("err", res.error_message);
  dom.canvasTitle.textContent = title;
  dom.canvasSubtitle.textContent = "";
  dom.rightBody.textContent = res.error_message;
  setActiveReplay(null, [], 0, "", res);
}

function runRemnantMode() {
  if (!state.engine) return;
  state.draft = null;
  showGlobalError("");
  const res = state.engine.execCrossBatch(state.remnantOrder, "remnant-first");
  state.remnantResult = res;
  if (!res.ok) {
    renderRemnantModeLeft();
    showBatchError("跨批次输入错误", res);
    return;
  }
  const batches = res.execution.ledger.batches || [];
  const lastInv = batches.length > 0 ? batches[batches.length - 1].closing_inventory : [];
  if (!lastInv.some(it => it.id === state.selectedStockId)) {
    state.selectedStockId = (lastInv.find(it => it.kind === "reusable_remnant") ?? lastInv[0])?.id ?? null;
  }
  if (state.remnantBatchIdx >= batches.length) state.remnantBatchIdx = 0;

  renderRemnantModeLeft();
  syncRemnantCanvas();
}

function buildRemnantDiagnostic(exec) {
  const val = exec.validation;
  const issues = (val && val.result && val.result.issues) || [];
  const batches = exec.ledger.batches || [];
  const areaErr = val?.result?.area_balance_error ?? "0";

  // Find first batch with no_plan_found or invalid_input
  const failedBatch = batches.find((b) => b.plan.status === "no_plan_found" || b.plan.status === "invalid_input");
  const areaIssue = issues.find((iss) => iss.code === "BatchAreaConservationFailed") || (areaErr !== "0" ? { code: "BatchAreaConservationFailed" } : null);
  const invIssue = issues.find((iss) =>
    ["StockStateMismatch", "ClosingInventoryMismatch", "DuplicateStockId", "FabricatedInventory", "ParentStillAvailable", "ParentChildrenAreaExceeded"].includes(iss.code)
  );
  const noPlanIssue = issues.find((iss) => iss.code === "InvalidBatchPlanStatus" && String(iss.actual || "").includes("NoPlanFound"));

  // Dynamically inspect prior batches' scrap leaves against recovery thresholds (never hardcoded)
  const scrapReasons = [];
  const failedIdx = failedBatch ? batches.indexOf(failedBatch) : batches.length;
  for (let i = 0; i < failedIdx; i += 1) {
    const b = batches[i];
    const rec = b.order.recovery;
    const mrep = exec.batch_replays?.[i];
    const boardReplays = (mrep && mrep.board_replays) || [];
    for (const br of boardReplays) {
      for (const leaf of (br.final_leaves || [])) {
        if (leaf.role === "scrap") {
          const w = leaf.rect.width;
          const h = leaf.rect.height;
          const a = BigInt(leaf.area);
          const minA = BigInt(rec.min_area || "0");
          const fails = [];
          if (rec.min_width > 0 && w < rec.min_width) fails.push(`宽 ${w} mm < 最小回收宽 ${rec.min_width} mm`);
          if (rec.min_height > 0 && h < rec.min_height) fails.push(`高 ${h} mm < 最小回收高 ${rec.min_height} mm`);
          if (minA > 0n && a < minA) fails.push(`面积 ${a.toString()} mm² < 最小回收面积 ${minA.toString()} mm²`);
          if (fails.length > 0) {
            scrapReasons.push(`批次 ${b.order.batch_id} 产生的剩余板 ${w}×${h} mm (${a.toString()} mm²) 因 ${fails.join("、")} 未满足回收条件，已分类为不可回收废料。`);
          }
        }
      }
    }
  }

  if (areaIssue) {
    return {
      category: "面积不守恒",
      badgeKind: "err",
      badgeText: `面积不守恒 (误差 ${areaErr} mm²)`,
      summary: `独立总账校验检测到面积守恒误差 ${areaErr} mm²（错误码 ${areaIssue.code}）。`,
      details: scrapReasons,
      issues,
    };
  }
  if (exec.abort_reason?.startsWith("HistoryCapacityUnresolved:")) {
    return {
      category: "历史容量未决",
      badgeKind: "warn",
      badgeText: "历史容量未决 · 已阻止交付",
      summary: "HistoryCapacityUnresolved：搜索预算内未能核实余槽分配。请补充父板及领用记录；尚未证明无解。",
      details: scrapReasons,
      issues,
    };
  }
  if (invIssue) {
    return {
      category: "库存状态或来源不一致",
      badgeKind: "err",
      badgeText: `库存校验失败 · ${invIssue.code}`,
      summary: `独立校验检测到库存不一致 [${invIssue.code}]：${invIssue.message || ""}`,
      details: scrapReasons,
      issues,
    };
  }
  if (failedBatch && failedBatch.plan.status === "no_plan_found" || noPlanIssue) {
    const bid = failedBatch ? failedBatch.order.batch_id : (noPlanIssue?.batch_id || "未知批次");
    const detailText = scrapReasons.length > 0
      ? scrapReasons.join(" ")
      : "当前可用库存中无兼容且尺寸足够的新原板或可回收余料。";
    return {
      category: "无可行库存（当前策略未找到可执行方案）",
      badgeKind: "warn",
      badgeText: `无可行库存 · ${bid} (NoPlanFound)`,
      summary: `批次 ${bid} 状态为 no_plan_found，交付未确认。${detailText} 当前可用库存与启发式策略下未找到方案，订单可行性仍未确定。`,
      details: scrapReasons,
      issues,
    };
  }
  const first = issues[0];
  return {
    category: "方案或输入非法",
    badgeKind: "err",
    badgeText: first ? `校验失败 · ${first.code}` : "跨批次校验 FAIL",
    summary: first ? `校验未通过 [${first.code}]${first.batch_id ? ` (批次 ${first.batch_id})` : ""}：${first.message}` : "跨批次校验未通过。",
    details: scrapReasons,
    issues,
  };
}

function renderRemnantRight() {
  const exec = state.remnantResult.execution;
  const val = exec.validation;
  const stats = val.result.recomputed_stats;
  const batches = exec.ledger.batches || [];
  const lastInv = batches.length > 0 ? batches[batches.length - 1].closing_inventory : [];
  const chosen = lastInv.find((it) => it.id === state.selectedStockId);

  let diagHtml = "";
  if (val.is_valid && !exec.aborted) {
    showDelivery(stats.delivered_part_count, stats.unplaced_part_count, "整单",
      batches[state.remnantBatchIdx]?.plan.unplaced_part_ids);
  } else {
    const diag = buildRemnantDiagnostic(exec);
    setValidBadge(diag.badgeKind, diag.badgeText);
    showCanvasAlert(diag.badgeKind === "warn" ? "warn" : "err", `[${diag.category}] ${diag.summary}`);
    const issueLines = diag.issues.map((iss) =>
      `<div class="mono" style="font-size:11px;margin-top:3px;">• code=${escHtml(iss.code)} batch=${escHtml(iss.batch_id || "—")} actual=${escHtml(iss.actual || "—")}</div>`
    ).join("");
    diagHtml = `<div class="ledger-box" style="border-color:${diag.badgeKind === "warn" ? "#d97706" : "#dc2626"};background:${diag.badgeKind === "warn" ? "#fef3c7" : "#fee2e2"};color:${diag.badgeKind === "warn" ? "#92400e" : "#991b1b"};">
      <div style="font-weight:700;margin-bottom:4px;">诊断分类：${escHtml(diag.category)}</div>
      <div style="line-height:1.45;">${escHtml(diag.summary)}</div>
      ${exec.aborted ? `<div class="mono" style="font-size:11px;margin-top:4px;">计划批次数=${exec.planned_batch_count} | 已尝试=${exec.executed_batch_count} | 失败批次=${escHtml(exec.failed_batch_id || "—")} | 未执行=${escHtml((exec.skipped_batch_ids || []).join(", ") || "无")}</div>` : ""}
      ${issueLines}
    </div>`;
  }

  let consumerBatch = "未被后续批次领用";
  if (chosen) {
    for (const b of batches) {
      if ((b.plan.assignments || []).some((a) => a.stock_id === chosen.id)) {
        consumerBatch = `被批次 ${b.order.batch_id} 领用切割`;
      }
    }
  }

  const batchBtns = batches.map((b, i) =>
    `<button class="btn btn-sm ${i === state.remnantBatchIdx ? "btn-primary" : ""}" aria-pressed="${i === state.remnantBatchIdx}" data-switch-rb="${i}">查看 ${escHtml(b.order.batch_id)} (${escHtml(b.plan.status)})</button>`
  ).join("");

  // Per-batch summary when full ledger validation failed (never pretend full ledger passed)
  const batchSummaryHtml = batches.map((b, i) =>
    `<div class="ledger-row"><span>${escHtml(b.order.batch_id)} (${escHtml(b.plan.status)})</span><span class="mono">${batchDelivery(exec.batch_replays[i])}</span></div>`
  ).join("");

  dom.rightBody.innerHTML = `
    <div class="form-section">
      <h3>跨订单流转视图切换</h3>
      <div class="btn-row">${batchBtns}</div>
    </div>
    ${diagHtml}
    ${stats && val.is_valid ? `
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">跨订单累计面积总账 (mm²)</div>
      <div class="ledger-row"><span>期初可用库存</span><span class="mono">${stats.opening_available_area}</span></div>
      <div class="ledger-row"><span>本批新增原板</span><span class="mono">${stats.added_new_board_area}</span></div>
      <div class="ledger-row"><span>累计交付成品</span><span class="mono">${stats.delivered_parts_area}</span></div>
      <div class="ledger-row"><span>累计锯缝损耗</span><span class="mono">${stats.kerf_loss}</span></div>
      <div class="ledger-row"><span>累计修边损耗</span><span class="mono">${stats.trim_loss}</span></div>
      <div class="ledger-row"><span>不可回收废料</span><span class="mono">${stats.scrap_area}</span></div>
      <div class="ledger-row"><span>期末可用库存</span><span class="mono">${stats.closing_available_area}</span></div>
      <div class="ledger-row total"><span>跨订单总账误差</span><span class="mono">${val.result.area_balance_error} mm²</span></div>
    </div>` : `
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">各批次实际执行结果（独立总账未通过，仅展示分批实况）</div>
      ${batchSummaryHtml}
    </div>`}
    ${chosen ? `
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">选中库存/余料追踪详情</div>
      <div class="ledger-row"><span>ID</span><span class="mono">${escHtml(chosen.id)}</span></div>
      <div class="ledger-row"><span>类别</span><span>${chosen.kind === "new_board" ? "原始板材" : "可回收余料"}</span></div>
      <div class="ledger-row"><span>来源原板</span><span class="mono">${escHtml(chosen.origin_board_id)}</span></div>
      <div class="ledger-row"><span>来源批次</span><span class="mono">${escHtml(chosen.source_batch_id || "—")}</span></div>
      <div class="ledger-row"><span>来源节点</span><span class="mono">${chosen.source_node_id ?? "—"}</span></div>
      <div class="ledger-row"><span>父库存</span><span class="mono">${escHtml(chosen.parent_stock_id || "—")}</span></div>
      <div class="ledger-row"><span>尺寸 / 面积</span><span class="mono">${chosen.width}×${chosen.height} (${BigInt(chosen.width) * BigInt(chosen.height)})</span></div>
      <div class="ledger-row"><span>当前状态</span><span class="mono">${escHtml(chosen.status)}</span></div>
      <div class="ledger-row"><span>后续领用</span><span>${escHtml(consumerBatch)}</span></div>
    </div>` : ""}
  `;
  dom.rightBody.querySelectorAll("button[data-switch-rb]").forEach((btn) => {
    bindPanelAction(btn, () => {
      state.remnantBatchIdx = Number(btn.dataset.switchRb);
      syncRemnantCanvas();
    }, "data-switch-rb");
  });
}

function syncRemnantCanvas() {
  renderRemnantRight();
  const exec = state.remnantResult.execution;
  const idx = state.remnantBatchIdx;
  const mrep = exec.batch_replays[idx];
  const svg = exec.batch_svgs[idx] || "";
  const batch = exec.ledger.batches[idx];
  dom.canvasTitle.textContent = `跨订单余料复用 — ${batch.order.batch_id} (第 ${idx + 1}/${exec.ledger.batches.length} 批)`;
  const stats = mrep?.is_valid && mrep.validation.recomputed_stats;
  dom.canvasSubtitle.textContent = batchDelivery(mrep) + (stats
    ? ` | 新板消耗 ${stats.consumed_new_board_area} mm² | 余料领用 ${stats.consumed_remnant_area} mm² | 回收余料 ${stats.recovered_remnant_area} mm² | 废料 ${stats.scrap_area} mm²`
    : "");
  const boards = (mrep && mrep.board_replays) || [];
  setActiveReplay(boards[0] || null, boards, 0, svg, state.remnantResult, true);
}

// =========================================================================
// MODE 3: Three-Strategy Quantitative Comparison (Case C & Case E + Early Abort)
// =========================================================================
function currentCompareOrder() {
  if (state.compareDataset === "imported") return state.compareImportedOrder;
  return state.compareDataset === "case_e" ? state.compareOrderE : state.compareOrderC;
}

function openComparison() {
  // Case C or an imported order may have changed direction while Case E
  // was being edited. Recreate the result the user saw before leaving.
  const draft = draftsByOrder.get(currentCompareOrder());
  if (draft) state.compareCutStrategy = draft.direction;
  renderCompareModeLeft();
  runCompareMode();
}

function renderCompareModeLeft() {
  dom.leftTitle.textContent = "三策略量化对比 (Case C / E)";
  const isE = state.compareDataset === "case_e";
  const imported = state.compareDataset === "imported";
  const firstBatchPart = state.compareOrderE?.batches?.[0]?.order?.parts?.[0];
  const p1w = firstBatchPart ? firstBatchPart.width : 600;

  dom.leftBody.innerHTML = `
    <div class="form-section">
      <h3>选择对比案例</h3>
      <div class="btn-row">
        <button class="btn btn-sm ${isE ? "btn-primary" : ""}" id="btn-ds-e">内置 Case E (跨批次 2 批)</button>
        <button class="btn btn-sm ${state.compareDataset === "case_c" ? "btn-primary" : ""}" id="btn-ds-c">内置 Case C (单批多板)</button>
        ${state.compareImportedOrder ? `<button class="btn btn-sm ${imported ? "btn-primary" : ""}" id="btn-ds-imported">已导入订单</button>` : ""}
      </div>
      ${imported ? `<p class="muted">当前为导入订单（${state.compareImportedOrder.kind === "cross_batch_order" ? `跨批次 ${state.compareImportedOrder.batches.length} 批` : "单批多板"}）。</p>` : ""}
    </div>
    <div class="form-section">
      <h3><label for="cmp-cut-strat">切割方向</label></h3>
      <select id="cmp-cut-strat" class="select-sm" style="width:100%;">
        <option value="vertical-first" ${state.compareCutStrategy === "vertical-first" ? "selected" : ""}>VerticalFirst (优先纵切)</option>
        <option value="horizontal-first" ${state.compareCutStrategy === "horizontal-first" ? "selected" : ""}>HorizontalFirst (优先横切)</option>
      </select>
    </div>
    ${isE && firstBatchPart ? `
    <div class="form-section">
      <h3>Case E 首批板件 P1 宽度测试</h3>
      <div class="field"><label for="cmp-e-p1w">XB-1 P1 宽度 (mm)</label><input id="cmp-e-p1w" type="text" inputmode="numeric" value="${escHtml(p1w)}" /></div>
      <div class="btn-row">
        <button class="btn btn-sm btn-primary" id="btn-cmp-run-e">重新比较</button>
        <button class="btn btn-sm btn-danger" id="btn-cmp-abort-3000">测试提前中止 (P1=3000)</button>
        <button class="btn btn-sm" id="btn-cmp-reset-600">恢复 P1=600</button>
      </div>
    </div>` : ""}
    <div class="form-section">
      <h3>指标计算口径</h3>
      <p class="muted" style="margin:0;line-height:1.5;">
        • <strong>跨批次利用率</strong> = 累计成品面积 ÷ 外部投入材料面积（内部回收再领用的余料不重复计入分母；分母为 0 显示 N/A）。<br/>
        • <strong>单批利用率</strong> = 当批成品面积 ÷ 当批加工材料总面积。<br/>
        • <strong>余料复用率</strong> = 本批领用的期初余料面积 ÷ 期初可用余料总面积。<br/>
        • 排名严格遵循 Phase 2 <span class="mono">BusinessScore</span>，不预设任何策略永远获胜。
      </p>
    </div>
  `;

  dom.leftBody.querySelector("#btn-ds-e").disabled = !state.compareOrderE;
  dom.leftBody.querySelector("#btn-ds-c").disabled = !state.compareOrderC;
  const direction = dom.leftBody.querySelector("#cmp-cut-strat");
  for (const [id, dataset] of [["e", "case_e"], ["c", "case_c"], ["imported", "imported"]]) {
    const button = dom.leftBody.querySelector("#btn-ds-" + id);
    if (!button) continue;
    button.setAttribute("aria-pressed", String(state.compareDataset === dataset));
    bindPanelAction(button, () => {
      if (state.compareDataset === dataset) return;
      supersedeFileRead();
      saveDraft();
      state.compareCutStrategy = direction.value;
      state.compareDataset = dataset;
      openComparison();
      restoreDraft();
    });
  }
  function submitComparison() {
    if (isE && firstBatchPart) {
      const pw = parseStrictInt32(dom.leftBody.querySelector("#cmp-e-p1w").value, "XB-1 P1 宽度", 1, MAX_DIMENSION);
      if (!pw.ok) { markDraft(pw.error); return; }
      state.compareOrderE.batches[0].order.parts[0].width = pw.value;
    }
    state.compareCutStrategy = direction.value;
    runCompareMode();
  }
  direction.addEventListener("change", submitComparison);
  if (isE && firstBatchPart) {
    dom.leftBody.querySelector("#btn-cmp-run-e").addEventListener("click", submitComparison);
    for (const [id, width] of [["abort-3000", "3000"], ["reset-600", "600"]]) {
      dom.leftBody.querySelector("#btn-cmp-" + id).addEventListener("click", () => {
        dom.leftBody.querySelector("#cmp-e-p1w").value = width;
        submitComparison();
      });
    }
  }
}

function runCompareMode() {
  if (!state.engine) return;
  state.draft = null;
  showGlobalError("");
  const hasPending = state.pendingCompareResult
    && state.pendingCompareOrder
      === currentCompareOrder()
    && state.pendingCompareDataset === state.compareDataset
    && state.pendingCompareStrategy === state.compareCutStrategy;
  const pendingResult = hasPending ? state.pendingCompareResult : null;
  clearPendingImportResults();
  const res = hasPending
    ? pendingResult
    : (currentCompareOrder().kind === "cross_batch_order"
      ? state.engine.compareCrossBatch(currentCompareOrder(), state.compareCutStrategy)
      : state.engine.compareMulti(currentCompareOrder(), state.compareCutStrategy));
  state.compareResult = res;
  if (!res.ok) {
    showBatchError("比较输入错误", res);
    return;
  }
  state.dockTab = "extra";
  syncDockTabButtons();
  syncCompareCanvas();
}

function syncCompareCanvas() {
  const res = state.compareResult;
  const cmp = res.comparison;
  const isCross = cmp.kind === "cross_batch_strategy_comparison";
  const pickedRow = cmp.strategies.find((s) => s.stock_strategy === state.selectedCompareStrategy) || cmp.strategies[0];
  state.selectedCompareStrategy = pickedRow.stock_strategy;
  const det = res.details[pickedRow.stock_strategy];
  if (isCross && state.selectedCompareBatchIdx >= det.batch_replays.length) {
    state.selectedCompareBatchIdx = 0;
  }
  const batchIndex = state.selectedCompareBatchIdx;
  const replay = isCross ? det.batch_replays[batchIndex] : det.replay;
  const plan = isCross ? det.ledger.batches[batchIndex]?.plan : det.plan.plan;
  const verified = pickedRow.is_valid && !pickedRow.aborted;

  const reason = pickedRow.abort_reason || "";
  const unresolved = reason.startsWith("HistoryCapacityUnresolved:");
  const contradiction = reason.startsWith("ParentChildrenAreaExceeded:") ||
    reason.startsWith("RemnantExceedsParent:");
  const abortText = unresolved
    ? "HistoryCapacityUnresolved：预算内未能确认历史余量分配，已阻止交付。请补齐缺失父板与领用记录后复核；尚未证明无解。"
    : contradiction ? "库存容量或尺寸已证矛盾，已阻止交付。请核对父子尺寸与库存来源。" + reason
    : reason || "无可行方案";
  // Early-abort check (Section 10.1)
  if (isCross && pickedRow.aborted) {
    setValidBadge(unresolved ? "warn" : "err",
      unresolved ? "跨批次提前中止 · 历史容量未决" :
      contradiction ? "跨批次提前中止 · 库存矛盾" : "跨批次提前中止");
    showCanvasAlert(
      "err",
      `跨批次提前中止：计划 ${pickedRow.planned_batch_count} 批，已尝试 ${pickedRow.executed_batch_count} 批；失败批次 [${pickedRow.failed_batch_id}]；尚未执行批次 [${(pickedRow.skipped_batch_ids || []).join(", ") || "无"}]；原因：${abortText}`,
    );
  } else if (!verified) {
    setValidBadge("warn", "当前策略校验未通过");
    showCanvasAlert("warn", "当前方案的交付量未确认，请核对订单与校验报告。");
  } else {
    showDelivery(pickedRow.delivered_part_count, pickedRow.unplaced_part_count,
      isCross ? "整单" : "本批", plan?.unplaced_part_ids);
  }

  const best = cmp.strategies.find(s => s.strategy_id === cmp.best_strategy_id);
  const bestLabel = best
    ? `${best.strategy_id} · ${deliveryText(best.delivered_part_count, best.unplaced_part_count)}`
    : "暂无推荐方案";
  const stratButtons = cmp.strategies.map((s) =>
    `<button class="btn btn-sm ${s.stock_strategy === pickedRow.stock_strategy ? "btn-primary" : ""}" data-right-strat="${escHtml(s.stock_strategy)}">${escHtml(s.stock_strategy)}</button>`
  ).join("");

  let abortCard = "";
  if (isCross && pickedRow.aborted) {
    abortCard = `<div class="ledger-box" style="border-color:#dc2626;background:#fee2e2;color:#991b1b;">
      <div style="font-weight:700;margin-bottom:4px;">跨批次提前中止详情</div>
      <div class="ledger-row"><span>计划批次数</span><span class="mono">${pickedRow.planned_batch_count}</span></div>
      <div class="ledger-row"><span>已尝试批次数</span><span class="mono">${pickedRow.executed_batch_count}</span></div>
      <div class="ledger-row"><span>失败批次</span><span class="mono">${escHtml(pickedRow.failed_batch_id || "—")}</span></div>
      <div class="ledger-row"><span>尚未执行批次</span><span class="mono">${escHtml((pickedRow.skipped_batch_ids || []).join(", ") || "无")}</span></div>
      <div style="margin-top:4px;font-size:11px;">${escHtml(abortText)}</div>
    </div>`;
  }

  let batchSwitchHtml = "";
  const boards = replay?.board_replays || [];
  const svgText = isCross ? det.batch_svgs[batchIndex] : det.svg;
  if (isCross) {
    batchSwitchHtml = det.ledger.batches.map((b, i) =>
      `<button class="btn btn-sm ${i === state.selectedCompareBatchIdx ? "btn-primary" : ""}" data-cmp-bidx="${i}">${escHtml(b.order.batch_id)} (${escHtml(b.plan.status)})</button>`
    ).join("");
  }

  dom.rightBody.innerHTML = `
    <div class="form-section">
      <h3>切换查看策略排样</h3>
      <div class="btn-row">${stratButtons}</div>
      ${batchSwitchHtml ? `<div class="btn-row" style="margin-top:6px;">${batchSwitchHtml}</div>` : ""}
    </div>
    ${abortCard}
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">推荐策略（BusinessScore）</div>
      <div class="mono" style="font-weight:700;color:${best && !best.unplaced_part_count ? "#15803d" : "#92400e"};">${escHtml(bestLabel)}</div>
      <div class="muted" style="margin-top:4px;">排序依据：交付数降序 → 新板消耗面积升序 → 废料升序 → 锯缝升序 → 刀次升序 → 策略ID</div>
    </div>
    <div class="ledger-box">
      <div style="font-weight:700;margin-bottom:4px;">当前选中策略：${escHtml(pickedRow.strategy_id)}</div>
      ${verified ? `
      <div class="ledger-row"><span>${isCross ? "整单" : "本批"}交付 / 未完成</span><span class="mono">${pickedRow.delivered_part_count} / ${pickedRow.unplaced_part_count}</span></div>
      <div class="ledger-row"><span>新原板消耗</span><span class="mono">${pickedRow.consumed_new_board_count} 张 / ${pickedRow.consumed_new_board_area} mm²</span></div>
      <div class="ledger-row"><span>余料复用</span><span class="mono">${pickedRow.consumed_remnant_count} 块 / ${pickedRow.consumed_remnant_area} mm²</span></div>
      <div class="ledger-row"><span>成品总面积</span><span class="mono">${pickedRow.delivered_parts_area} mm²</span></div>
      <div class="ledger-row"><span>外部投入材料面积</span><span class="mono">${pickedRow.external_input_material_area} mm²</span></div>
      <div class="ledger-row"><span>${isCross ? "跨批次利用率" : "单批利用率"}</span><span class="mono">${isCross ? fmtPct(pickedRow.cross_batch_utilization) : fmtPct(pickedRow.single_batch_utilization)}</span></div>
      <div class="ledger-row"><span>锯缝 / 废料 / 刀次</span><span class="mono">${pickedRow.kerf_loss} / ${pickedRow.scrap_area} / ${pickedRow.total_cuts}</span></div>
      <div class="ledger-row total"><span>面积守恒误差</span><span class="mono">${pickedRow.area_balance_error} mm²</span></div>`
      : "当前策略未通过校验，交付总量未确认。"}
    </div>
  `;

  dom.rightBody.querySelectorAll("button[data-right-strat]").forEach((btn) => {
    btn.setAttribute("aria-pressed", String(btn.dataset.rightStrat === state.selectedCompareStrategy));
    bindPanelAction(btn, () => {
      state.selectedCompareStrategy = btn.dataset.rightStrat;
      state.selectedCompareBatchIdx = 0;
      syncCompareCanvas();
    }, "data-right-strat");
  });
  dom.rightBody.querySelectorAll("button[data-cmp-bidx]").forEach((btn) => {
    btn.setAttribute("aria-pressed", String(Number(btn.dataset.cmpBidx) === state.selectedCompareBatchIdx));
    bindPanelAction(btn, () => {
      state.selectedCompareBatchIdx = Number(btn.dataset.cmpBidx);
      syncCompareCanvas();
    }, "data-cmp-bidx");
  });

  dom.canvasTitle.textContent = `${isCross ? "跨批次" : "单批"}三策略对比 — ${pickedRow.strategy_id}`;
  dom.canvasSubtitle.textContent = batchDelivery(replay) + (verified
    ? ` | 新板 ${pickedRow.consumed_new_board_area} mm² | 外部投入 ${pickedRow.external_input_material_area} mm² | ${isCross ? "整单" : "本批"}利用率 ${isCross ? fmtPct(pickedRow.cross_batch_utilization) : fmtPct(pickedRow.single_batch_utilization)}`
    : "");
  setActiveReplay(boards[0] || null, boards, 0, svgText, res, true);
}

// =========================================================================
// MODE 4: Unexecutable Cut Conflict Diagnostics (Case D)
// =========================================================================
function renderConflictModeLeft() {
  dom.leftTitle.textContent = "不可切割冲突定位 (Case D)";
  const k = state.conflictKind;
  dom.leftBody.innerHTML = `
    <div class="form-section">
      <h3>切换外部方案（由独立校验器逐刀重放）</h3>
      <div style="display:flex;flex-direction:column;gap:6px;">
        <button class="btn ${k === "cut" ? "btn-primary" : ""}" id="btn-cf-cut">反例 1：InvalidCutPosition（贯穿越界冲突）</button>
        <button class="btn ${k === "stage" ? "btn-primary" : ""}" id="btn-cf-stage">反例 2：StageDirectionMismatch（阶段方向冲突）</button>
        <button class="btn ${k === "valid" ? "btn-primary" : ""}" id="btn-cf-valid">合法对照：同订单由真实引擎重新规划</button>
      </div>
    </div>
    <div class="form-section">
      <h3>重要结论边界</h3>
      <p class="muted" style="margin:0;line-height:1.5;">
        独立校验器直接接收外部切割方案并逐刀重放，<strong>绝不调用规划器覆盖判断</strong>。<br/>
        当指定方案不可执行时，输出 <span class="mono">plan_unexecutable_order_feasibility_unproven</span>，严格区分<strong>「当前切割方案非法」</strong>与<strong>「整个订单数学无解」</strong>。
      </p>
    </div>
  `;
  for (const kind of ["cut", "stage", "valid"]) {
    bindPanelAction(dom.leftBody.querySelector("#btn-cf-" + kind), () => {
      state.conflictKind = kind;
      renderConflictModeLeft();
      runConflictMode();
    });
  }
}

function runConflictMode() {
  if (!state.engine) return;
  showGlobalError("");
  const order = state.examples.caseDOrder;
  let res;
  if (state.conflictKind === "cut") {
    res = state.engine.validateSingleExternal(order, state.examples.caseDCutPlan);
  } else if (state.conflictKind === "stage") {
    res = state.engine.validateSingleExternal(order, state.examples.caseDStagePlan);
  } else {
    res = state.engine.planSingle(order, "vertical-first");
  }
  state.conflictResult = res;
  const val = res.validation;
  const issues = (val && val.result && val.result.issues) || [];
  const first = issues[0];

  if (val.is_valid) {
    setValidBadge("ok", "独立校验 PASS · 合法方案");
    showCanvasAlert("", "");
    dom.canvasTitle.textContent = "Case D 合法对照方案（证明原订单本身有解）";
    dom.canvasSubtitle.textContent = "同订单输入通过独立逐刀重放校验，面积守恒误差 0 mm²";
    dom.rightBody.innerHTML = `
      <div class="kv-grid">
        <div class="kv-card ok"><div class="k">独立校验</div><div class="v">PASS</div></div>
        <div class="kv-card ok"><div class="k">面积误差</div><div class="v">${val.result.area_balance_error} mm²</div></div>
      </div>
      <div class="ledger-box">该对照证明：Case D 订单本身存在合法贯穿直切方案；此前被拒绝的是<strong>非法外部切割序列</strong>，而非订单无解。</div>
    `;
  } else {
    const zhReason = first ? describeDiagnostic(first) : "外部切割方案违反工艺约束。";
    const issueLocation = first ? describeIssueLocation(first) : "";
    setValidBadge("err", `INVALID · ${first ? first.code : "REJECTED"}`);
    showCanvasAlert("err", `独立校验拒绝：${zhReason}`);
    dom.canvasTitle.textContent = `不可切割冲突定位 — ${first ? first.code : "INVALID"}`;
    dom.canvasSubtitle.textContent = `结论范围: ${val.conclusion_scope}（仅判定当前方案不可执行，不宣称订单无解）`;
    dom.rightBody.innerHTML = `
      <div class="kv-grid">
        <div class="kv-card err" style="grid-column: 1 / -1;"><div class="k">错误码</div><div class="v" style="font-size:12px;">${escHtml(first ? first.code : "ERROR")}</div></div>
        <div class="kv-card err" style="grid-column: 1 / -1;"><div class="k">出错刀次 / 父板</div><div class="v">${escHtml(issueLocation || "—")}</div></div>
      </div>
      <div class="ledger-box" style="border-color:#dc2626;background:#fee2e2;color:#991b1b;">
        <div style="font-weight:700;margin-bottom:4px;">中文诊断说明</div>
        <div style="margin-bottom:6px;">${escHtml(zhReason)}</div>
        <div class="ledger-row"><span>预期值</span><span class="mono">${escHtml(first ? first.expected : "—")}</span></div>
        <div class="ledger-row"><span>实际值</span><span class="mono">${escHtml(first ? first.actual : "—")}</span></div>
        <div class="ledger-row"><span>引擎原始信息</span><span class="mono">${escHtml(first ? first.message : "—")}</span></div>
      </div>
      <div class="ledger-box">
        <div class="ledger-row"><span>结论范围</span><span class="mono">${escHtml(val.conclusion_scope)}</span></div>
      </div>
    `;
  }
  setActiveReplay(res.replay.replay, [res.replay.replay], 0, res.svg, res, true);
}

// === Mode switching & toolbar wiring ===
function switchMode(mode) {
  stopPlayback();
  saveDraft();
  state.mode = mode;
  state.zoom = 1;
  state.panX = 0;
  state.panY = 0;
  document.querySelectorAll(".mode-tab").forEach((b) => {
    const active = b.dataset.mode === mode;
    b.classList.toggle("active", active);
    b.setAttribute("aria-selected", String(active));
    b.tabIndex = active ? 0 : -1;
    if (active) document.getElementById("left-panel").setAttribute("aria-labelledby", b.id);
  });
  if (mode === "replay") {
    state.dockTab = "cuts";
    syncDockTabButtons();
    renderSingleModeLeft();
    runSinglePlan();
  } else if (mode === "remnant") {
    state.dockTab = "extra";
    syncDockTabButtons();
    runRemnantMode();
  } else if (mode === "compare") {
    state.dockTab = "extra";
    syncDockTabButtons();
    openComparison();
  } else if (mode === "conflict") {
    state.dockTab = "cuts";
    syncDockTabButtons();
    renderConflictModeLeft();
    runConflictMode();
  }
  restoreDraft();
}

function syncDockTabButtons() {
  document.querySelectorAll(".dock-tab").forEach((b) => {
    const active = b.dataset.dock === state.dockTab;
    b.classList.toggle("active", active);
    b.setAttribute("aria-pressed", String(active));
  });
}

function wireStaticEvents() {
  syncDownloads();
  // A text field can emit change on blur during a subsequent render. Don't
  // mark the newly submitted result dirty for the same input a second time.
  const lastInput = new WeakMap();
  const onEdit = ({ type, target }) => {
    if (target.type === "text") {
      if (type === "change" && lastInput.get(target) === target.value) return;
      lastInput.set(target, target.value);
    }
    supersedeFileRead();
    markDraft();
  };
  dom.leftBody.addEventListener("input", onEdit, true);
  dom.leftBody.addEventListener("change", onEdit, true);
  dom.leftBody.addEventListener("click", (e) => {
    // Stock cards only inspect the current result. Dataset buttons cancel
    // a pending read in their own handler, only when the dataset changes.
    const button = e.target.closest("button");
    if (button && !button.matches('[data-stock-id], [id^="btn-ds-"]')) supersedeFileRead();
  }, true);
  const modes = Array.from(document.querySelectorAll(".mode-tab"));
  const setTabStop = target => {
    for (const mode of modes) mode.tabIndex = mode === target ? 0 : -1;
  };
  document.querySelector(".mode-tabs").addEventListener("focusout", event => {
    if (!event.currentTarget.contains(event.relatedTarget)) setTabStop(modes.find(b => b.dataset.mode === state.mode));
  });
  modes.forEach((b, index) => {
    // Manual activation keeps the current draft intact while exploring the tabs.
    b.addEventListener("keydown", (event) => {
      if (event.altKey || event.ctrlKey || event.metaKey) return;
      let next;
      switch (event.key) {
        case "ArrowLeft": next = (index + modes.length - 1) % modes.length; break;
        case "ArrowRight": next = (index + 1) % modes.length; break;
        case "Home": next = 0; break;
        case "End": next = modes.length - 1; break;
        default: return;
      }
      event.preventDefault();
      setTabStop(modes[next]);
      modes[next].focus();
    });
    b.addEventListener("click", () => {
      if (b.dataset.mode === state.mode && (state.draft || readingFile)) return;
      supersedeFileRead();
      switchMode(b.dataset.mode);
    });
  });
  document.querySelectorAll(".dock-tab").forEach((b) => {
    b.addEventListener("click", () => {
      state.dockTab = b.dataset.dock;
      syncDockTabButtons();
      renderDockTable();
    });
  });

  // Playback controls
  document.getElementById("btn-step-start").addEventListener("click", () => {
    stopPlayback(); state.currentStep = 0; renderCanvas(); updateDebugHandle();
  });
  document.getElementById("btn-step-prev").addEventListener("click", () => {
    stopPlayback(); state.currentStep = Math.max(0, state.currentStep - 1); renderCanvas(); updateDebugHandle();
  });
  document.getElementById("btn-step-next").addEventListener("click", () => {
    stopPlayback();
    const max = state.activeReplayBody && state.activeReplayBody.steps ? state.activeReplayBody.steps.length : 0;
    state.currentStep = Math.min(max, state.currentStep + 1);
    renderCanvas(); updateDebugHandle();
  });
  document.getElementById("btn-step-end").addEventListener("click", () => {
    stopPlayback();
    state.currentStep = state.activeReplayBody && state.activeReplayBody.steps ? state.activeReplayBody.steps.length : 0;
    renderCanvas(); updateDebugHandle();
  });
  dom.btnPlay.addEventListener("click", () => {
    if (state.playTimer !== null) {
      stopPlayback();
      return;
    }
    const max = state.activeReplayBody && state.activeReplayBody.steps ? state.activeReplayBody.steps.length : 0;
    if (max === 0) return;
    if (state.currentStep >= max) state.currentStep = 0;
    renderCanvas();
    dom.btnPlay.textContent = "暂停";
    const ms = Number(dom.playSpeed.value) || 800;
    state.playTimer = setInterval(() => {
      if (state.currentStep >= max) {
        stopPlayback();
        return;
      }
      state.currentStep += 1;
      renderCanvas();
      updateDebugHandle();
    }, ms);
  });
  dom.stepSlider.addEventListener("input", (e) => {
    stopPlayback();
    state.currentStep = Number(e.target.value);
    renderCanvas();
    updateDebugHandle();
  });

  // Board selector for multi-board views
  dom.boardSelector.addEventListener("change", (e) => {
    const idx = Number(e.target.value);
    const b = state.activeBoardList[idx];
    if (b) {
      stopPlayback();
      state.activeBoardIdx = idx;
      state.activeReplayBody = b;
      state.currentStep = (b.steps || []).length;
      renderCanvas();
      updateDebugHandle();
    }
  });

  // Zoom & Pan
  document.getElementById("btn-zoom-in").addEventListener("click", () => { state.zoom = Math.min(4, state.zoom * 1.25); renderCanvas(); });
  document.getElementById("btn-zoom-out").addEventListener("click", () => { state.zoom = Math.max(0.4, state.zoom / 1.25); renderCanvas(); });
  document.getElementById("btn-zoom-reset").addEventListener("click", () => { state.zoom = 1; state.panX = 0; state.panY = 0; renderCanvas(); });
  let dragging = false; let lastX = 0; let lastY = 0;
  dom.canvasViewport.addEventListener("pointerdown", (e) => { dragging = true; lastX = e.clientX; lastY = e.clientY; });
  window.addEventListener("pointerup", () => { dragging = false; });
  window.addEventListener("pointermove", (e) => {
    if (!dragging) return;
    state.panX += e.clientX - lastX;
    state.panY += e.clientY - lastY;
    lastX = e.clientX; lastY = e.clientY;
    renderCanvas();
  });

  // Reset demo
  document.getElementById("btn-reset-demo").addEventListener("click", () => {
    supersedeFileRead();
    state.draft = null;
    state.singleOrder = structuredClone(state.examples.caseA3);
    state.singleCutStrategy = "vertical-first";
    state.remnantOrder = structuredClone(state.examples.caseB);
    state.remnantBatchIdx = 0;
    state.selectedStockId = null;
    state.compareOrderE = structuredClone(state.examples.caseE);
    state.compareOrderC = structuredClone(state.examples.caseC);
    if (state.compareDataset === "imported") {
      state.compareDataset = state.compareImportedOrder.kind === "cross_batch_order" ? "case_e" : "case_c";
    }
    state.compareCutStrategy = "vertical-first";
    state.conflictKind = "cut";
    switchMode(state.mode);
  });

  // Download SVG & JSON
  document.getElementById("btn-download-svg").addEventListener("click", () => {
    if (readingFile || state.draft || !state.activeSvgText) return;
    downloadBlob(`panelsaw_${state.mode}.svg`, state.activeSvgText, "image/svg+xml;charset=utf-8");
  });
  document.getElementById("btn-download-json").addEventListener("click", () => {
    if (readingFile || state.draft || !state.activeJsonResult) return;
    const document = state.mode === "replay" ? state.activeJsonResult.plan : state.activeJsonResult;
    if (!document) return;
    downloadBlob(`panelsaw_${state.mode}_result.json`, JSON.stringify(document, null, 2), "application/json;charset=utf-8");
  });

function showImportFailure(reason) {
  const retained = state.draft
    ? "已保留当前草稿。重新运行前无法下载。"
    : !state.activeJsonResult ? "请检查文件后重新导入。"
    : resultBadge.kind === "ok" ? "已保留上一份有效方案，下载仍对应原订单。"
    : "已保留原来的结果，请核对校验状态。";
  showGlobalError(`本次 JSON 导入失败：${reason}。${retained}`);
}

// Atomic, validate-before-commit JSON import (never mutates existing valid state on failure)
function importOrderJsonText(rawText) {
  if (!state.engine) {
    showGlobalError("导入失败：MoonBit Wasm 引擎尚未就绪。");
    return { ok: false, error: "引擎未就绪" };
  }
  clearPendingImportResults();
  const failImport = (reason) => {
    showImportFailure(reason);
    return { ok: false, error: reason };
  };

  let obj;
  try {
    obj = JSON.parse(rawText);
  } catch (_) {
    return failImport("JSON 语法无效，请检查括号、引号或逗号格式");
  }
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
    return failImport("顶层必须为 JSON 对象");
  }
  if (obj.schema_version !== 1) {
    return failImport(`不支持的 schema_version (${String(obj.schema_version ?? "缺失")})，仅支持 schema_version = 1`);
  }

  if (obj.kind === "single_board_order") {
    if (!obj.board || typeof obj.board !== "object") {
      return failImport("单板订单缺少有效的 board 字段");
    }
    if (!obj.rules || typeof obj.rules !== "object") {
      return failImport("单板订单缺少有效的 rules 字段");
    }
    if (!Array.isArray(obj.parts) || obj.parts.length === 0) {
      return failImport("单板订单的 parts 必须为非空数组");
    }
    // Pass rawText verbatim so MoonBit protocol parser checks exact Int64 & unknown fields
    const direction = dom.leftBody.querySelector("#in-cut-strat")?.value ?? state.singleCutStrategy;
    const probe = state.engine.callJson(direction === "horizontal-first" ? 2 : 1, rawText);
    if (!probe.ok) {
      return failImport(`协议校验拒绝 (${probe.error_code || "ProtocolError"})：${probe.error_message || "字段不合法"}`);
    }
    showGlobalError("");
    state.singleCutStrategy = direction;
    state.pendingSingleResult = probe;
    state.pendingSingleStrategy = state.singleCutStrategy;
    state.pendingSingleOrder = obj;
    state.singleOrder = obj;
    switchMode("replay");
    return { ok: true, kind: "single_board_order" };
  }

  if (obj.kind === "multi_board_order") {
    if (!obj.order || typeof obj.order !== "object") {
      return failImport("多板订单缺少有效的 order 字段");
    }
    if (!Array.isArray(obj.order.parts) || obj.order.parts.length === 0) {
      return failImport("多板订单的 order.parts 必须为非空数组");
    }
    const direction = dom.leftBody.querySelector("#cmp-cut-strat")?.value ?? state.compareCutStrategy;
    const probe = state.engine.callJson(direction === "horizontal-first" ? 14 : 6, rawText);
    if (!probe.ok) {
      return failImport(`协议校验拒绝 (${probe.error_code || "ProtocolError"})：${probe.error_message || "字段不合法"}`);
    }
    showGlobalError("");
    state.compareCutStrategy = direction;
    state.pendingCompareResult = probe;
    state.pendingCompareStrategy = state.compareCutStrategy;
    state.pendingCompareDataset = "imported";
    state.pendingCompareOrder = obj;
    state.compareImportedOrder = obj;
    state.compareDataset = "imported";
    switchMode("compare");
    return { ok: true, kind: "multi_board_order" };
  }

  if (obj.kind === "cross_batch_order") {
    if (!Array.isArray(obj.batches) || obj.batches.length === 0) {
      return failImport("跨批次订单的 batches 必须为非空数组");
    }
    for (let i = 0; i < obj.batches.length; i += 1) {
      const b = obj.batches[i];
      if (!b || typeof b !== "object" || !b.order || typeof b.order !== "object") {
        return failImport(`跨批次订单 batches[${i}] 缺少有效的 order 字段`);
      }
      if (!Array.isArray(b.order.parts) || b.order.parts.length === 0) {
        return failImport(`跨批次订单 batches[${i}].order.parts 必须为非空数组`);
      }
    }
    const direction = dom.leftBody.querySelector("#cmp-cut-strat")?.value ?? state.compareCutStrategy;
    const probe = state.engine.callJson(direction === "horizontal-first" ? 13 : 8, rawText);
    if (!probe.ok) {
      return failImport(`协议校验拒绝 (${probe.error_code || "ProtocolError"})：${probe.error_message || "字段不合法"}`);
    }
    showGlobalError("");
    state.compareCutStrategy = direction;
    state.pendingCompareResult = probe;
    state.pendingCompareStrategy = state.compareCutStrategy;
    state.pendingCompareDataset = "imported";
    state.pendingCompareOrder = obj;
    state.compareImportedOrder = obj;
    state.compareDataset = "imported";
    switchMode("compare");
    return { ok: true, kind: "cross_batch_order" };
  }

  return failImport(`不支持导入的文档类型 "${String(obj.kind ?? "缺失")}"（仅支持 single_board_order / multi_board_order / cross_batch_order）`);
}

const MAX_IMPORT_BYTES = 4_194_304;

function oversizedFile(size) {
  return {
    ok: false,
    code: "FILE_TOO_LARGE",
    message: `文件体积 (${size} 字节) 超过协议上限 ${MAX_IMPORT_BYTES} 字节 (4 MiB)`,
  };
}

function decodeStrictUtf8Bytes(arrayBuffer) {
  const bytes = new Uint8Array(arrayBuffer);
  if (bytes.byteLength > MAX_IMPORT_BYTES) return oversizedFile(bytes.byteLength);
  if (
    bytes.byteLength >= 3 &&
    bytes[0] === 0xef &&
    bytes[1] === 0xbb &&
    bytes[2] === 0xbf
  ) {
    return {
      ok: false,
      code: "UTF8_BOM_NOT_ALLOWED",
      message: "不允许包含前导 UTF-8 BOM (EF BB BF)，与 CLI 协议保持一致",
    };
  }
  try {
    const dec = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
    return { ok: true, text: dec.decode(bytes) };
  } catch (_) {
    return {
      ok: false,
      code: "INVALID_UTF8",
      message: "文件包含非法 UTF-8 字节序列（禁止静默替换为 U+FFFD）",
    };
  }
}

  // Local JSON import (100% browser-local raw bytes, strict UTF-8 & BOM check, never uploaded)
  dom.fileImport.addEventListener("change", async (e) => {
    const file = e.target.files && e.target.files[0];
    e.target.value = "";
    if (!file) return;
    const requestSeq = ++importRequestSeq;
    clearPendingImportResults();
    setReadingFile(true);
    try {
      const buf = file.size > MAX_IMPORT_BYTES ? null : await file.arrayBuffer();
      if (requestSeq !== importRequestSeq) return;
      const decoded = buf === null ? oversizedFile(file.size) : decodeStrictUtf8Bytes(buf);
      if (!decoded.ok) {
        showImportFailure(`(${decoded.code}) ${decoded.message}`);
        return;
      }
      importOrderJsonText(decoded.text);
    } catch (_) {
      if (requestSeq !== importRequestSeq) return;
      showImportFailure("本地文件读取失败，请确认文件可读后重试");
    } finally {
      if (requestSeq === importRequestSeq) setReadingFile(false);
    }
  });
}

async function bootstrap() {
  const sampleControls = document.querySelectorAll(".mode-tab, #btn-reset-demo");
  for (const control of sampleControls) control.disabled = true;
  dom.fileImport.disabled = true;
  wireStaticEvents();
  const params = new URLSearchParams(window.location.search);
  const wasmUrl = params.get("wasm") || "./assets/web_bridge.wasm";
  try {
    state.engine = await PanelSawWasmEngine.load(wasmUrl);
    dom.engineBadge.className = "badge badge-ok";
    dom.engineBadge.textContent = `Wasm 就绪 (${(state.engine.byteLength / 1024).toFixed(0)} KB)`;
  } catch (err) {
    dom.engineBadge.className = "badge badge-err";
    dom.engineBadge.textContent = "Wasm 加载失败";
    setValidBadge("err", "引擎不可用");
    showGlobalError(`MoonBit Wasm 引擎初始化失败：${err.message}。请确认已运行网页构建脚本并通过 HTTP 服务访问。`);
    updateDebugHandle();
    return;
  }

  try {
    const [caseA3, caseA2, caseB, caseC, caseE, caseDOrder, caseDStagePlan, caseDCutPlan] = await Promise.all([
      fetchExampleJson("case_a_3stage_order.json"),
      fetchExampleJson("case_a_2stage_order.json"),
      fetchExampleJson("case_b_cross_order.json"),
      fetchExampleJson("case_c_compare_order.json"),
      fetchExampleJson("case_e_cross_batch_compare.json"),
      fetchExampleJson("case_d_unexecutable_order.json"),
      fetchExampleJson("case_d_unexecutable_plan.json"),
      fetchExampleJson("case_d_through_cut_conflict_plan.json"),
    ]);
    state.examples = { caseA3, caseA2, caseB, caseC, caseE, caseDOrder, caseDStagePlan, caseDCutPlan };
    state.singleOrder = structuredClone(caseA3);
    state.remnantOrder = structuredClone(caseB);
    state.compareOrderC = structuredClone(caseC);
    state.compareOrderE = structuredClone(caseE);
    switchMode("replay");
    for (const control of sampleControls) control.disabled = false;
  } catch (err) {
    showGlobalError(`示例数据加载失败：${err.message}。可导入本地 JSON 订单，或刷新页面重试。`);
  } finally {
    // Local files can still be used if only the sample downloads failed.
    dom.fileImport.disabled = false;
  }
}

bootstrap();
