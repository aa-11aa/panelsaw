// Test-only Case D counterexamples for Phase 6B.1.
// These cases are constructed in memory from the public examples (not written to
// examples/) or from small fully consistent boards. The browser regression passes
// them to the real Wasm validateSingleExternal bridge.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "..");
const baseOrder = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_unexecutable_order.json"), "utf8"));
const baseConflict = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_through_cut_conflict_plan.json"), "utf8"));
const baseStage = JSON.parse(fs.readFileSync(path.join(repoRoot, "examples/case_d_unexecutable_plan.json"), "utf8"));
const clone = (x) => JSON.parse(JSON.stringify(x));

function invalidPositionCase(width, height, parentWidth, position) {
  const order = clone(baseOrder);
  order.board = { width, height };
  const plan = clone(baseConflict);
  plan.plan.board = { width, height };
  plan.plan.cuts[0].position = parentWidth;
  plan.plan.cuts[1].position = position;
  const nodes = plan.plan.tree.nodes;
  nodes.find((n) => n.id === 0).rect = { x: 0, y: 0, width, height };
  const n1 = nodes.find((n) => n.id === 1);
  n1.rect = { x: 0, y: 0, width: parentWidth, height };
  const n2 = nodes.find((n) => n.id === 2);
  n2.rect = { x: parentWidth, y: 0, width: width - parentWidth, height };
  plan.plan.stats.board_area = String(width * height);
  plan.plan.stats.usable_area = String(width * height);
  plan.plan.stats.remnant_area = String((width - parentWidth) * height);
  return { order, plan };
}

function makeT1() {
  const { order, plan } = invalidPositionCase(1200, 500, 500, 550);
  return {
    name: "T1 (different parent size 500, illegal position 550)",
    order,
    plan,
    expect: {
      code: "InvalidCutPosition",
      step: 2,
      parentId: 1,
      expected: "0 < position < 500",
      actual: "position = 550",
      include: ["第 2 刀", "父板 N1", "550", "500"],
      exclude: ["450", "400"],
    },
  };
}

function makeT2() {
  const { order, plan } = invalidPositionCase(1400, 600, 700, 750);
  return {
    name: "T2 (different parent size 700, illegal position 750)",
    order,
    plan,
    expect: {
      code: "InvalidCutPosition",
      step: 2,
      parentId: 1,
      expected: "0 < position < 700",
      actual: "position = 750",
      include: ["第 2 刀", "父板 N1", "750", "700"],
      exclude: ["450", "400"],
    },
  };
}

function makeT3() {
  const order = clone(baseOrder);
  const plan = clone(baseStage);
  const cut3 = plan.plan.cuts.find((c) => c.step === 3);
  cut3.direction = "horizontal";
  cut3.position = 700;
  return {
    name: "T3 (different step 3 / parent 2, illegal horizontal position 700)",
    order,
    plan,
    expect: {
      code: "InvalidCutPosition",
      step: 3,
      parentId: 2,
      expected: "0 < position < 500",
      actual: "position = 700",
      include: ["第 3 刀", "父板 N2", "700", "500"],
      exclude: ["第 2 刀", "父板 N1", "450", "400"],
    },
  };
}

function makeT4a() {
  const order = {
    schema_version: 1,
    kind: "single_board_order",
    board: { width: 1200, height: 600 },
    rules: { kerf: 0, trim_left: 0, trim_right: 0, trim_top: 0, trim_bottom: 0, max_stages: 2 },
    parts: [
      { id: "A1", width: 500, height: 300, allow_rotate: false },
      { id: "A2", width: 700, height: 300, allow_rotate: false },
      { id: "A3", width: 1200, height: 200, allow_rotate: false },
      { id: "A4", width: 1200, height: 100, allow_rotate: false },
    ],
  };
  const nodes = [
    { id: 0, parent_id: null, rect: { x: 0, y: 0, width: 1200, height: 600 }, kind: "internal", cut_step: 1, part_id: null, rotated: null, left_child_id: 1, right_child_id: 2 },
    { id: 1, parent_id: 0, rect: { x: 0, y: 0, width: 1200, height: 300 }, kind: "internal", cut_step: 2, part_id: null, rotated: null, left_child_id: 3, right_child_id: 4 },
    { id: 2, parent_id: 0, rect: { x: 0, y: 300, width: 1200, height: 300 }, kind: "internal", cut_step: 3, part_id: null, rotated: null, left_child_id: 5, right_child_id: 6 },
    { id: 3, parent_id: 1, rect: { x: 0, y: 0, width: 500, height: 300 }, kind: "finished_part", cut_step: null, part_id: "A1", rotated: false, left_child_id: null, right_child_id: null },
    { id: 4, parent_id: 1, rect: { x: 500, y: 0, width: 700, height: 300 }, kind: "finished_part", cut_step: null, part_id: "A2", rotated: false, left_child_id: null, right_child_id: null },
    { id: 5, parent_id: 2, rect: { x: 0, y: 300, width: 1200, height: 200 }, kind: "finished_part", cut_step: null, part_id: "A3", rotated: false, left_child_id: null, right_child_id: null },
    { id: 6, parent_id: 2, rect: { x: 0, y: 500, width: 1200, height: 100 }, kind: "finished_part", cut_step: null, part_id: "A4", rotated: false, left_child_id: null, right_child_id: null },
  ];
  const plan = {
    schema_version: 1,
    kind: "single_board_plan",
    plan: {
      board: { width: 1200, height: 600 },
      rules: { kerf: 0, trim_left: 0, trim_right: 0, trim_top: 0, trim_bottom: 0, max_stages: 2 },
      strategy: "horizontal-first",
      status: "complete",
      cuts: [
        { step: 1, parent_id: 0, direction: "horizontal", position: 300, kerf: 0, first_child_id: 1, second_child_id: 2, stage: 1 },
        { step: 2, parent_id: 1, direction: "vertical", position: 500, kerf: 0, first_child_id: 3, second_child_id: 4, stage: 2 },
        { step: 3, parent_id: 2, direction: "horizontal", position: 200, kerf: 0, first_child_id: 5, second_child_id: 6, stage: 2 },
      ],
      tree: { root_id: 0, nodes },
      unplaced_part_ids: [],
      stats: { board_area: "720000", usable_area: "720000", trim_loss: "0", parts_area: "720000", kerf_loss: "0", remnant_area: "0", cut_count: 3, stages_used: 2, placed_part_count: 4, remnant_count: 0 },
    },
    validation: null,
  };
  return {
    name: "T4a (stage 2 expected Vertical, actual Horizontal)",
    order,
    plan,
    expect: {
      code: "StageDirectionMismatch",
      step: 3,
      parentId: 2,
      expected: "Vertical for stage 2",
      actual: "Horizontal",
      include: ["第 3 刀", "父板 N2", "阶段 2", "纵切", "横切"],
      exclude: ["第 2 刀", "父板 N1", "450", "400"],
    },
  };
}

function makeT4b() {
  const order = {
    schema_version: 1,
    kind: "single_board_order",
    board: { width: 1200, height: 600 },
    rules: { kerf: 0, trim_left: 0, trim_right: 0, trim_top: 0, trim_bottom: 0, max_stages: 3 },
    parts: [
      { id: "B1", width: 700, height: 300, allow_rotate: false },
      { id: "B2", width: 600, height: 300, allow_rotate: false },
      { id: "B3", width: 600, height: 300, allow_rotate: false },
      { id: "B4", width: 200, height: 300, allow_rotate: false },
      { id: "B5", width: 300, height: 300, allow_rotate: false },
    ],
  };
  const nodes = [
    { id: 0, parent_id: null, rect: { x: 0, y: 0, width: 1200, height: 600 }, kind: "internal", cut_step: 1, part_id: null, rotated: null, left_child_id: 1, right_child_id: 2 },
    { id: 1, parent_id: 0, rect: { x: 0, y: 0, width: 1200, height: 300 }, kind: "internal", cut_step: 2, part_id: null, rotated: null, left_child_id: 3, right_child_id: 4 },
    { id: 2, parent_id: 0, rect: { x: 0, y: 300, width: 1200, height: 300 }, kind: "internal", cut_step: 3, part_id: null, rotated: null, left_child_id: 5, right_child_id: 6 },
    { id: 3, parent_id: 1, rect: { x: 0, y: 0, width: 500, height: 300 }, kind: "internal", cut_step: 4, part_id: null, rotated: null, left_child_id: 7, right_child_id: 8 },
    { id: 4, parent_id: 1, rect: { x: 500, y: 0, width: 700, height: 300 }, kind: "finished_part", cut_step: null, part_id: "B1", rotated: false, left_child_id: null, right_child_id: null },
    { id: 5, parent_id: 2, rect: { x: 0, y: 300, width: 600, height: 300 }, kind: "finished_part", cut_step: null, part_id: "B2", rotated: false, left_child_id: null, right_child_id: null },
    { id: 6, parent_id: 2, rect: { x: 600, y: 300, width: 600, height: 300 }, kind: "finished_part", cut_step: null, part_id: "B3", rotated: false, left_child_id: null, right_child_id: null },
    { id: 7, parent_id: 3, rect: { x: 0, y: 0, width: 200, height: 300 }, kind: "finished_part", cut_step: null, part_id: "B4", rotated: false, left_child_id: null, right_child_id: null },
    { id: 8, parent_id: 3, rect: { x: 200, y: 0, width: 300, height: 300 }, kind: "finished_part", cut_step: null, part_id: "B5", rotated: false, left_child_id: null, right_child_id: null },
  ];
  const plan = {
    schema_version: 1,
    kind: "single_board_plan",
    plan: {
      board: { width: 1200, height: 600 },
      rules: { kerf: 0, trim_left: 0, trim_right: 0, trim_top: 0, trim_bottom: 0, max_stages: 3 },
      strategy: "horizontal-first",
      status: "complete",
      cuts: [
        { step: 1, parent_id: 0, direction: "horizontal", position: 300, kerf: 0, first_child_id: 1, second_child_id: 2, stage: 1 },
        { step: 2, parent_id: 1, direction: "vertical", position: 500, kerf: 0, first_child_id: 3, second_child_id: 4, stage: 2 },
        { step: 3, parent_id: 2, direction: "vertical", position: 600, kerf: 0, first_child_id: 5, second_child_id: 6, stage: 2 },
        { step: 4, parent_id: 3, direction: "vertical", position: 200, kerf: 0, first_child_id: 7, second_child_id: 8, stage: 3 },
      ],
      tree: { root_id: 0, nodes },
      unplaced_part_ids: [],
      stats: { board_area: "720000", usable_area: "720000", trim_loss: "0", parts_area: "720000", kerf_loss: "0", remnant_area: "0", cut_count: 4, stages_used: 3, placed_part_count: 5, remnant_count: 0 },
    },
    validation: null,
  };
  return {
    name: "T4b (stage 3 expected Horizontal, actual Vertical, step 4 / parent 3)",
    order,
    plan,
    expect: {
      code: "StageDirectionMismatch",
      step: 4,
      parentId: 3,
      expected: "Horizontal for stage 3",
      actual: "Vertical",
      include: ["第 4 刀", "父板 N3", "阶段 3", "横切", "纵切"],
      exclude: ["第 3 刀", "父板 N2", "阶段 2"],
    },
  };
}

export const DIAGNOSTIC_CASES = [makeT1(), makeT2(), makeT3(), makeT4a(), makeT4b()];
