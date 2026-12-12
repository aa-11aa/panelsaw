///|
/// Safe upper bound for any linear dimension (mm).
/// 1_000_000 mm = 1,000 m; square is 10^12 mm^2, far below Int64::max_value.
pub const MAX_DIMENSION : Int32 = 1_000_000

///|
/// Safe upper bound for saw blade kerf width (mm).
pub const MAX_KERF : Int32 = 100_000

///|
/// Safe upper bound for any single-edge trim allowance (mm).
pub const MAX_TRIM : Int32 = 1_000_000

///|
/// Safe upper bound for number of parts in a single Phase 1 board problem.
pub const MAX_PARTS : Int32 = 10_000

///|
/// Raw rectangular stock board in integer millimeters.
#derive(Eq, Debug)
pub(all) struct Board {
  width : Int32
  height : Int32
}

///|
pub extend Board with Eq::{equal, not_equal}

///|
pub extend Board with @debug.Debug::{to_repr}

///|
/// Integer half-open rectangle [x, x + width) x [y, y + height) with top-left origin (0, 0).
#derive(Eq, Debug)
pub(all) struct Rect {
  x : Int32
  y : Int32
  width : Int32
  height : Int32
}

///|
pub extend Rect with Eq::{equal, not_equal}

///|
pub extend Rect with @debug.Debug::{to_repr}

///|
/// Requested finished part with unique identifier and rotation permission.
#derive(Eq, Debug)
pub(all) struct Part {
  id : String
  width : Int32
  height : Int32
  allow_rotate : Bool
}

///|
pub extend Part with Eq::{equal, not_equal}

///|
pub extend Part with @debug.Debug::{to_repr}

///|
/// Guillotine cut direction.
#derive(Eq, Debug)
pub(all) enum CutDirection {
  Vertical
  Horizontal
}

///|
pub extend CutDirection with Eq::{equal, not_equal}

///|
pub extend CutDirection with @debug.Debug::{to_repr}

///|
/// Opposite guillotine cut direction.
pub fn CutDirection::opposite(self : CutDirection) -> CutDirection {
  match self {
    Vertical => Horizontal
    Horizontal => Vertical
  }
}

///|
/// Single through-cut record in execution order.
#derive(Eq, Debug)
pub(all) struct Cut {
  step : Int32
  parent_id : Int32
  direction : CutDirection
  position : Int32
  kerf : Int32
  first_child_id : Int32
  second_child_id : Int32
  stage : Int32
}

///|
pub extend Cut with Eq::{equal, not_equal}

///|
pub extend Cut with @debug.Debug::{to_repr}

///|
/// Classification of a node in the guillotine cut tree.
#derive(Eq, Debug)
pub(all) enum CutNodeKind {
  Internal(Int32)
  FinishedPart(String, Bool)
  Remnant
}

///|
pub extend CutNodeKind with Eq::{equal, not_equal}

///|
pub extend CutNodeKind with @debug.Debug::{to_repr}

///|
/// Node in the guillotine cut tree.
#derive(Eq, Debug)
pub(all) struct CutNode {
  id : Int32
  parent_id : Int32?
  rect : Rect
  kind : CutNodeKind
  left_child_id : Int32?
  right_child_id : Int32?
}

///|
pub extend CutNode with Eq::{equal, not_equal}

///|
pub extend CutNode with @debug.Debug::{to_repr}

///|
/// Complete guillotine cut tree rooted at the usable (post-trim) board region.
#derive(Eq, Debug)
pub(all) struct CutTree {
  root_id : Int32
  nodes : Array[CutNode]
}

///|
pub extend CutTree with Eq::{equal, not_equal}

///|
pub extend CutTree with @debug.Debug::{to_repr}

///|
/// Process constraints for staged guillotine cutting.
#derive(Eq, Debug)
pub(all) struct CutRules {
  kerf : Int32
  trim_left : Int32
  trim_right : Int32
  trim_top : Int32
  trim_bottom : Int32
  max_stages : Int32
}

///|
pub extend CutRules with Eq::{equal, not_equal}

///|
pub extend CutRules with @debug.Debug::{to_repr}

///|
/// Deterministic staged guillotine planning strategy.
#derive(Eq, Debug)
pub(all) enum PlanStrategy {
  VerticalFirst
  HorizontalFirst
}

///|
pub extend PlanStrategy with Eq::{equal, not_equal}

///|
pub extend PlanStrategy with @debug.Debug::{to_repr}

///|
/// Explicit outcome status of a planning run.
/// Distinguishes heuristic non-solution (NoPlanFound) from mathematical infeasibility.
#derive(Eq, Debug)
pub(all) enum PlanStatus {
  Complete
  Partial
  InvalidInput
  NoPlanFound
}

///|
pub extend PlanStatus with Eq::{equal, not_equal}

///|
pub extend PlanStatus with @debug.Debug::{to_repr}

///|
/// Exact integer area (mm^2) and cut statistics for a plan.
#derive(Eq, Debug)
pub(all) struct PlanStats {
  board_area : Int64
  usable_area : Int64
  trim_loss : Int64
  parts_area : Int64
  kerf_loss : Int64
  remnant_area : Int64
  cut_count : Int32
  stages_used : Int32
  placed_part_count : Int32
  remnant_count : Int32
}

///|
pub extend PlanStats with Eq::{equal, not_equal}

///|
pub extend PlanStats with @debug.Debug::{to_repr}

///|
/// Derived floating-point utilization ratio (parts_area / board_area), for display only.
pub fn PlanStats::utilization(self : PlanStats) -> Double {
  if self.board_area <= 0L {
    0.0
  } else {
    self.parts_area.to_double() / self.board_area.to_double()
  }
}

///|
/// Complete cutting plan produced by a planner or constructed manually for validation.
#derive(Eq, Debug)
pub(all) struct CutPlan {
  board : Board
  rules : CutRules
  strategy : PlanStrategy
  status : PlanStatus
  cuts : Array[Cut]
  tree : CutTree
  unplaced_part_ids : Array[String]
  stats : PlanStats
  input_issues : Array[ValidationIssue]
}

///|
pub extend CutPlan with Eq::{equal, not_equal}

///|
pub extend CutPlan with @debug.Debug::{to_repr}

///|
/// Structured error codes returned by input checks and the independent replay validator.
#derive(Eq, Debug)
pub(all) enum ValidationCode {
  InvalidBoardDimension
  DimensionOverflow
  InvalidPartDimension
  EmptyPartId
  DuplicatePartId
  EmptyPartsList
  TooManyParts
  InvalidKerf
  InvalidTrim
  EmptyUsableArea
  InvalidMaxStages
  BoardMismatch
  RulesKerfMismatch
  RulesTrimMismatch
  RulesMaxStagesMismatch
  InvalidPlanStatus
  InvalidCutStepSequence
  ParentNotFound
  ParentAlreadyConsumed
  DuplicateNodeId
  InvalidCutPosition
  KerfMismatch
  KerfExceedsSpan
  StageLimitExceeded
  StageRegression
  StageDirectionMismatch
  InvalidStageNumber
  TreeRootMismatch
  TreeNodeMismatch
  TreeOrphanNode
  TreeMissingNode
  TreeCutMismatch
  UnknownPartId
  DuplicatePartDelivery
  IllegalRotation
  PartDimensionMismatch
  MissingPart
  UnplacedListMismatch
  OverlapDetected
  OutOfBoundsRect
  AreaConservationFailed
  StatsMismatch
}

///|
pub extend ValidationCode with Eq::{equal, not_equal}

///|
pub extend ValidationCode with @debug.Debug::{to_repr}

///|
/// Structured diagnostic issue with location, expected/actual values, and explanation.
#derive(Eq, Debug)
pub(all) struct ValidationIssue {
  code : ValidationCode
  step : Int32?
  node_id : Int32?
  parent_id : Int32?
  part_id : String?
  expected : String
  actual : String
  message : String
}

///|
pub extend ValidationIssue with Eq::{equal, not_equal}

///|
pub extend ValidationIssue with @debug.Debug::{to_repr}

///|
/// Output of the independent cut-by-cut replay validator.
#derive(Eq, Debug)
pub(all) struct ValidationResult {
  is_valid : Bool
  issues : Array[ValidationIssue]
  recomputed_stats : PlanStats?
  area_balance_error : Int64
}

///|
pub extend ValidationResult with Eq::{equal, not_equal}

///|
pub extend ValidationResult with @debug.Debug::{to_repr}

///|
/// Construct a structured ValidationIssue.
pub fn make_issue(
  code : ValidationCode,
  expected : String,
  actual : String,
  message : String,
  step~ : Int32? = None,
  node_id~ : Int32? = None,
  parent_id~ : Int32? = None,
  part_id~ : String? = None,
) -> ValidationIssue {
  { code, step, node_id, parent_id, part_id, expected, actual, message, }
}

///|
/// Construct an all-zero PlanStats record.
pub fn empty_stats() -> PlanStats {
  {
    board_area: 0L,
    usable_area: 0L,
    trim_loss: 0L,
    parts_area: 0L,
    kerf_loss: 0L,
    remnant_area: 0L,
    cut_count: 0,
    stages_used: 0,
    placed_part_count: 0,
    remnant_count: 0,
  }
}

///|
/// Construct default rules with zero trim and given kerf and max stages.
pub fn CutRules::simple(kerf : Int32, max_stages : Int32) -> CutRules {
  {
    kerf,
    trim_left: 0,
    trim_right: 0,
    trim_top: 0,
    trim_bottom: 0,
    max_stages,
  }
}

///|
/// Construct rules with uniform four-side trim.
pub fn CutRules::uniform_trim(
  kerf : Int32,
  trim : Int32,
  max_stages : Int32,
) -> CutRules {
  {
    kerf,
    trim_left: trim,
    trim_right: trim,
    trim_top: trim,
    trim_bottom: trim,
    max_stages,
  }
}

///|
pub fn format_rect(r : Rect) -> String {
  "(\{r.x}, \{r.y}, \{r.width}x\{r.height})"
}

///|
pub fn format_dir(d : CutDirection) -> String {
  match d {
    Vertical => "Vertical"
    Horizontal => "Horizontal"
  }
}

///|
pub fn format_strategy(s : PlanStrategy) -> String {
  match s {
    VerticalFirst => "VerticalFirst"
    HorizontalFirst => "HorizontalFirst"
  }
}

///|
pub fn format_status(s : PlanStatus) -> String {
  match s {
    Complete => "Complete"
    Partial => "Partial"
    InvalidInput => "InvalidInput"
    NoPlanFound => "NoPlanFound"
  }
}

///|
pub fn format_node_kind(k : CutNodeKind) -> String {
  match k {
    Internal(step) => "Internal(\{step})"
    FinishedPart(pid, rot) => "FinishedPart(\{pid}, rotated=\{rot})"
    Remnant => "Remnant"
  }
}

///|
pub fn format_opt_int(v : Int32?) -> String {
  match v {
    Some(x) => "Some(\{x})"
    None => "None"
  }
}

///|
pub fn format_strings(xs : Array[String]) -> String {
  let buf = StringBuilder()
  buf.write_string("[")
  for i = 0; i < xs.length(); i = i + 1 {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string(xs[i])
  }
  buf.write_string("]")
  buf.to_string()
}

///|
pub fn format_stats(s : PlanStats) -> String {
  "board=\{s.board_area}, usable=\{s.usable_area}, trim=\{s.trim_loss}, parts=\{s.parts_area}, kerf=\{s.kerf_loss}, remnant=\{s.remnant_area}, cuts=\{s.cut_count}, stages=\{s.stages_used}, placed=\{s.placed_part_count}, remnants=\{s.remnant_count}"
}
