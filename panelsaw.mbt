///|
/// PanelSaw Phase 1: Staged Guillotine Panel Cutting Planner & Independent Replay Validator.
///
/// Public entry points:
/// - Domain models: Board, Rect, Part, CutDirection, Cut, CutNodeKind, CutNode,
///   CutTree, CutRules, PlanStrategy, PlanStatus, PlanStats, CutPlan,
///   ValidationCode, ValidationIssue, ValidationResult.
/// - Geometry & input checks: rect_area, board_area, part_area, rects_overlap,
///   rect_contains, compute_usable_rect, compute_trim_loss, validate_board,
///   validate_rules, validate_parts, validate_problem.
/// - Planning strategies: plan_cuts, plan_vertical_first, plan_horizontal_first.
/// - Independent cut-by-cut replay validator: validate_plan_against (external order),
///   validate_plan (internal self-consistency + demand).
/// - Inspection & formatting: CutTree::find_node, CutTree::finished_part_nodes,
///   CutTree::remnant_nodes, CutTree::internal_nodes, format_plan_summary.

///|
/// Convenience helper to run both planning and independent external-order validation in one call.
pub fn plan_and_validate(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
  strategy : PlanStrategy,
) -> (CutPlan, ValidationResult) {
  let plan = plan_cuts(board, rules, parts, strategy)
  let validation = validate_plan_against(board, rules, parts, plan)
  (plan, validation)
}
