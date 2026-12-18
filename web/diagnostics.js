// Pure display-only helpers for independent validator issues.
// This module performs no planning, cut validation, or geometry calculations.
// Every concrete number, step, parent and direction shown to the user must come
// from the issue object returned by the MoonBit Wasm engine.
const CODE_LABELS = Object.freeze({
  InvalidCutPosition: "切割位置越界",
  StageDirectionMismatch: "阶段方向冲突",
  RulesKerfMismatch: "订单与方案的锯缝规则不一致",
  KerfMismatch: "锯缝宽度不一致",
  KerfExceedsSpan: "锯缝超过切割边长",
  RulesTrimMismatch: "订单与方案的修边规则不一致",
  RulesMaxStagesMismatch: "订单与方案的阶段上限不一致",
  BoardMismatch: "原板尺寸不一致",
  InvalidStageNumber: "阶段号非法",
  StageLimitExceeded: "超过阶段上限",
  StageRegression: "阶段回退",
  ParentNotFound: "父板不存在",
  ParentAlreadyConsumed: "父板已被消耗",
  InvalidCutStepSequence: "刀次序列非法",
  MissingPart: "需求板件未交付",
  UnplacedListMismatch: "欠件清单不一致",
  DuplicatePartDelivery: "板件重复交付",
  PartDimensionMismatch: "成品尺寸不符",
  IllegalRotation: "非法旋转",
  UnknownPartId: "未知板件",
  OverlapDetected: "布局重叠",
  OutOfBoundsRect: "布局越界",
  AreaConservationFailed: "面积不守恒",
  StatsMismatch: "统计不一致",
  TreeRootMismatch: "切割树根不一致",
  TreeCutMismatch: "切割树与刀序不一致",
});

function present(value) {
  return value !== null && value !== undefined && String(value).trim() !== "";
}

function clean(value) {
  return present(value) ? String(value).trim() : "";
}

function parsePosition(value) {
  const m = /^position\s*=\s*(-?\d+)$/i.exec(clean(value));
  return m ? m[1] : null;
}

function parsePositionRange(value) {
  const m = /^(\d+)\s*<\s*position\s*<\s*(\d+)$/i.exec(clean(value));
  return m ? { low: m[1], high: m[2] } : null;
}

function parseDirectionStage(value) {
  const m = /^(Horizontal|Vertical)\s+for\s+stage\s+(\d+)$/i.exec(clean(value));
  return m ? { direction: m[1], stage: m[2] } : null;
}

function directionZh(value) {
  const v = clean(value);
  if (/^horizontal$/i.test(v)) return "横切";
  if (/^vertical$/i.test(v)) return "纵切";
  return v;
}

export function describeIssueLocation(issue) {
  if (!issue || typeof issue !== "object") return "";
  const parts = [];
  if (present(issue.step)) parts.push(`第 ${clean(issue.step)} 刀`);
  if (present(issue.parent_id)) parts.push(`父板 N${clean(issue.parent_id)}`);
  return parts.join(" / ");
}

export function describeDiagnostic(issue) {
  if (!issue || typeof issue !== "object") return "外部切割方案违反工艺约束。";
  const code = clean(issue.code);
  const label = CODE_LABELS[code] || "校验失败";
  const parts = [];
  parts.push(code ? `${label}（${code}）` : label);
  const location = describeIssueLocation(issue);
  if (location) parts.push(location);
  let hasDetail = false;

  if (code === "InvalidCutPosition") {
    if (present(issue.actual) || present(issue.expected)) hasDetail = true;
    const position = parsePosition(issue.actual);
    if (position !== null) {
      parts.push(`实际位置 ${position} mm（${clean(issue.actual)}）`);
    } else if (present(issue.actual)) {
      parts.push(`实际位置：${clean(issue.actual)}`);
    }
    const range = parsePositionRange(issue.expected);
    if (range) {
      parts.push(`合法范围 ${range.low} 至 ${range.high} mm 之间（${clean(issue.expected)}）`);
    } else if (present(issue.expected)) {
      parts.push(`合法范围：${clean(issue.expected)}`);
    }
  } else if (code === "StageDirectionMismatch") {
    if (present(issue.actual) || present(issue.expected)) hasDetail = true;
    const expected = parseDirectionStage(issue.expected);
    if (expected) {
      parts.push(`阶段 ${expected.stage} 应为${directionZh(expected.direction)}（${expected.direction}）`);
    } else if (present(issue.expected)) {
      parts.push(`预期：${clean(issue.expected)}`);
    }
    if (present(issue.actual)) {
      if (/^(horizontal|vertical)$/i.test(clean(issue.actual))) {
        parts.push(`实际为${directionZh(issue.actual)}（${clean(issue.actual)}）`);
      } else {
        parts.push(`实际：${clean(issue.actual)}`);
      }
    }
  } else {
    if (present(issue.expected)) { parts.push(`预期：${clean(issue.expected)}`); hasDetail = true; }
    if (present(issue.actual)) { parts.push(`实际：${clean(issue.actual)}`); hasDetail = true; }
    if (present(issue.message)) { parts.push(clean(issue.message)); hasDetail = true; }
  }

  // If only the code/location is available, retain the engine's original message
  // instead of guessing extra fields.
  if (!hasDetail && present(issue.message)) parts.push(clean(issue.message));
  return `${parts.join("；")}。`;
}
