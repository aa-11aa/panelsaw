///|
/// Grain direction constraint for stock items and requested parts.
#derive(Eq, Debug)
pub(all) enum GrainDirection {
  NoGrain
  HorizontalGrain
  VerticalGrain
}

///|
pub extend GrainDirection with Eq::{equal, not_equal}

///|
pub extend GrainDirection with @debug.Debug::{to_repr}

///|
/// Category of a stock item in inventory.
#derive(Eq, Debug)
pub(all) enum StockKind {
  NewBoard
  ReusableRemnant
}

///|
pub extend StockKind with Eq::{equal, not_equal}

///|
pub extend StockKind with @debug.Debug::{to_repr}

///|
/// Lifecycle status of a stock item in inventory.
#derive(Eq, Debug)
pub(all) enum StockStatus {
  Available
  Consumed
  Scrapped
}

///|
pub extend StockStatus with Eq::{equal, not_equal}

///|
pub extend StockStatus with @debug.Debug::{to_repr}

///|
/// A trackable stock board or reusable remnant in inventory.
#derive(Eq, Debug)
pub(all) struct StockItem {
  id : String
  kind : StockKind
  origin_board_id : String
  source_batch_id : String
  source_node_id : Int32?
  parent_stock_id : String?
  width : Int32
  height : Int32
  material : String
  thickness : Int32
  grain : GrainDirection
  status : StockStatus
  is_trimmed : Bool
}

///|
pub extend StockItem with Eq::{equal, not_equal}

///|
pub extend StockItem with @debug.Debug::{to_repr}

///|
/// Configurable thresholds for classifying cut remnants into reusable inventory vs scrap.
/// All enabled thresholds (> 0) must be simultaneously satisfied using `>=`.
/// When `allow_swap_dimensions` is false (default), width and height are checked strictly
/// against `min_width` and `min_height` without swapping.
/// When enabled, only remnants with `NoGrain` can also qualify with exchanged axes.
#derive(Eq, Debug)
pub(all) struct RecoveryRules {
  min_width : Int32
  min_height : Int32
  min_area : Int64
  allow_swap_dimensions : Bool
}

///|
pub extend RecoveryRules with Eq::{equal, not_equal}

///|
pub extend RecoveryRules with @debug.Debug::{to_repr}

///|
/// Construct RecoveryRules with strict (non-swapping) width, height, and area thresholds.
pub fn RecoveryRules::strict(
  min_width : Int32,
  min_height : Int32,
  min_area : Int64,
) -> RecoveryRules {
  { min_width, min_height, min_area, allow_swap_dimensions: false, }
}

///|
/// Trim policy applied when cutting an already-trimmed reusable remnant in a new batch.
/// Default is `NoRetrim` (do not re-deduct original four-side trim loss).
#derive(Eq, Debug)
pub(all) enum RemnantTrimPolicy {
  NoRetrim
  ExplicitRetrim(Int32, Int32, Int32, Int32)
}

///|
pub extend RemnantTrimPolicy with Eq::{equal, not_equal}

///|
pub extend RemnantTrimPolicy with @debug.Debug::{to_repr}

///|
/// Requested part with material, thickness, and grain constraints for multi-board batches.
#derive(Eq, Debug)
pub(all) struct OrderPart {
  part : Part
  material : String
  thickness : Int32
  grain : GrainDirection
}

///|
pub extend OrderPart with Eq::{equal, not_equal}

///|
pub extend OrderPart with @debug.Debug::{to_repr}

///|
/// A single production order / cutting batch specification.
#derive(Eq, Debug)
pub(all) struct BatchOrder {
  batch_id : String
  parts : Array[OrderPart]
  rules : CutRules
  remnant_trim : RemnantTrimPolicy
  recovery : RecoveryRules
}

///|
pub extend BatchOrder with Eq::{equal, not_equal}

///|
pub extend BatchOrder with @debug.Debug::{to_repr}

///|
/// Stock selection strategy for multi-board and multi-remnant planning.
#derive(Eq, Debug)
pub(all) enum StockSelectionStrategy {
  NewStockFirst
  RemnantFirst
  BestFit
}

///|
pub extend StockSelectionStrategy with Eq::{equal, not_equal}

///|
pub extend StockSelectionStrategy with @debug.Debug::{to_repr}

///|
/// Unrecoverable scrap rectangle produced from a cut tree leaf.
#derive(Eq, Debug)
pub(all) struct ScrapRecord {
  stock_id : String
  node_id : Int32
  rect : Rect
  area : Int64
}

///|
pub extend ScrapRecord with Eq::{equal, not_equal}

///|
pub extend ScrapRecord with @debug.Debug::{to_repr}

///|
/// Cutting outcome assigned to a single stock item (new board or reusable remnant).
#derive(Eq, Debug)
pub(all) struct BoardAssignment {
  stock_id : String
  stock_kind : StockKind
  effective_rules : CutRules
  assigned_part_ids : Array[String]
  cut_plan : CutPlan
  recovered_remnants : Array[StockItem]
  scrap_records : Array[ScrapRecord]
}

///|
pub extend BoardAssignment with Eq::{equal, not_equal}

///|
pub extend BoardAssignment with @debug.Debug::{to_repr}

///|
/// Atomic inventory state transition record within a batch.
#derive(Eq, Debug)
pub(all) enum InventoryEvent {
  AddedNewBoard(String, Int64)
  ConsumedStock(String, String, Int64)
  RecoveredRemnant(String, String, String, Int32, Int64)
  ScrappedRemnant(String, String, Int32, Int64)
}

///|
pub extend InventoryEvent with Eq::{equal, not_equal}

///|
pub extend InventoryEvent with @debug.Debug::{to_repr}

///|
/// Exact integer area (mm^2) and operational statistics for a batch plan.
#derive(Eq, Debug)
pub(all) struct BatchStats {
  opening_available_area : Int64
  added_new_board_area : Int64
  consumed_new_board_area : Int64
  consumed_remnant_area : Int64
  consumed_new_board_count : Int32
  consumed_remnant_count : Int32
  delivered_parts_area : Int64
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  recovered_remnant_area : Int64
  closing_available_area : Int64
  total_cuts : Int32
  delivered_part_count : Int32
  unplaced_part_count : Int32
}

///|
pub extend BatchStats with Eq::{equal, not_equal}

///|
pub extend BatchStats with @debug.Debug::{to_repr}

///|
/// Construct an all-zero BatchStats record.
pub fn empty_batch_stats() -> BatchStats {
  {
    opening_available_area: 0L,
    added_new_board_area: 0L,
    consumed_new_board_area: 0L,
    consumed_remnant_area: 0L,
    consumed_new_board_count: 0,
    consumed_remnant_count: 0,
    delivered_parts_area: 0L,
    kerf_loss: 0L,
    trim_loss: 0L,
    scrap_area: 0L,
    recovered_remnant_area: 0L,
    closing_available_area: 0L,
    total_cuts: 0,
    delivered_part_count: 0,
    unplaced_part_count: 0,
  }
}

///|
/// Structured error codes for cross-batch inventory and multi-board validation.
#derive(Eq, Debug)
pub(all) enum BatchValidationCode {
  InvalidBatchInput
  InvalidStockItem
  DuplicateStockId
  StockNotFound
  StockAlreadyConsumed
  StockScrapped
  StockStateMismatch
  MaterialMismatch
  ThicknessMismatch
  IllegalGrainRotation
  InvalidRecoveryRules
  EffectiveRulesMismatch
  RemnantClassificationError
  LineageCycleDetected
  LineageParentMismatch
  LineageOriginMismatch
  ParentStillAvailable
  ParentScrapped
  RemnantExceedsParent
  ParentChildrenAreaExceeded
  HistoryCapacityUnresolved
  ParentBatchConflict
  DuplicateRemnantSource
  InvalidSourceBatch
  MissingSourceNode
  InvalidSourceNode
  FabricatedInventory
  SubPlanValidationFailed
  DuplicateBatchPartDelivery
  UnknownBatchPartId
  MissingBatchPart
  UnplacedBatchListMismatch
  EventLogMismatch
  ClosingInventoryMismatch
  BatchAreaConservationFailed
  BatchStatsMismatch
  ArithmeticOverflow
  InvalidBatchPlanStatus
}

///|
pub extend BatchValidationCode with Eq::{equal, not_equal}

///|
pub extend BatchValidationCode with @debug.Debug::{to_repr}

///|
/// Structured diagnostic issue for cross-batch validation.
#derive(Eq, Debug)
pub(all) struct BatchValidationIssue {
  code : BatchValidationCode
  batch_id : String?
  stock_id : String?
  board_id : String?
  part_id : String?
  step : Int32?
  node_id : Int32?
  expected : String
  actual : String
  message : String
}

///|
pub extend BatchValidationIssue with Eq::{equal, not_equal}

///|
pub extend BatchValidationIssue with @debug.Debug::{to_repr}

///|
/// Construct a structured BatchValidationIssue.
pub fn make_batch_issue(
  code : BatchValidationCode,
  expected : String,
  actual : String,
  message : String,
  batch_id~ : String? = None,
  stock_id~ : String? = None,
  board_id~ : String? = None,
  part_id~ : String? = None,
  step~ : Int32? = None,
  node_id~ : Int32? = None,
) -> BatchValidationIssue {
  {
    code,
    batch_id,
    stock_id,
    board_id,
    part_id,
    step,
    node_id,
    expected,
    actual,
    message,
  }
}

///|
/// Complete multi-board / multi-remnant cutting plan for a single batch.
#derive(Eq, Debug)
pub(all) struct MultiBoardPlan {
  batch_id : String
  stock_strategy : StockSelectionStrategy
  cut_strategy : PlanStrategy
  status : PlanStatus
  assignments : Array[BoardAssignment]
  unplaced_part_ids : Array[String]
  events : Array[InventoryEvent]
  stats : BatchStats
  input_issues : Array[BatchValidationIssue]
}

///|
pub extend MultiBoardPlan with Eq::{equal, not_equal}

///|
pub extend MultiBoardPlan with @debug.Debug::{to_repr}

///|
/// Output of the independent cross-batch validator.
#derive(Eq, Debug)
pub(all) struct BatchValidationResult {
  is_valid : Bool
  issues : Array[BatchValidationIssue]
  recomputed_stats : BatchStats?
  area_balance_error : Int64
}

///|
pub extend BatchValidationResult with Eq::{equal, not_equal}

///|
pub extend BatchValidationResult with @debug.Debug::{to_repr}

///|
/// In-memory inventory snapshot storing all known stock items by insertion order.
#derive(Eq, Debug)
pub(all) struct Inventory {
  items : Array[StockItem]
}

///|
pub extend Inventory with Eq::{equal, not_equal}

///|
pub extend Inventory with @debug.Debug::{to_repr}

///|
/// Unified business performance metrics for single-batch and cross-batch strategy comparison.
/// Cross-batch aggregation sums each component across all executed batches in a scenario.
#derive(Eq, Debug)
pub(all) struct BusinessScore {
  delivered_part_count : Int32
  consumed_new_board_area : Int64
  scrap_area : Int64
  kerf_loss : Int64
  total_cuts : Int32
}

///|
pub extend BusinessScore with Eq::{equal, not_equal}

///|
pub extend BusinessScore with @debug.Debug::{to_repr}

///|
/// Record of one strategy evaluation during deterministic multi-strategy comparison.
#derive(Eq, Debug)
pub(all) struct StrategyComparisonEntry {
  strategy_id : String
  stock_strategy : StockSelectionStrategy
  cut_strategy : PlanStrategy
  plan : MultiBoardPlan
  projected_inventory : Inventory
  validation : BatchValidationResult
}

///|
pub extend StrategyComparisonEntry with Eq::{equal, not_equal}

///|
pub extend StrategyComparisonEntry with @debug.Debug::{to_repr}

///|
/// Deterministic comparison result across multiple planning strategies on the same snapshot.
#derive(Eq, Debug)
pub(all) struct StrategyComparisonResult {
  batch_id : String
  entries : Array[StrategyComparisonEntry]
  ranked_indices : Array[Int32]
  best_index : Int32?
}

///|
pub extend StrategyComparisonResult with Eq::{equal, not_equal}

///|
pub extend StrategyComparisonResult with @debug.Debug::{to_repr}

///|
/// Record of one executed batch in a multi-batch ledger for end-to-end validation.
#derive(Eq, Debug)
pub(all) struct BatchRecord {
  added_new_boards : Array[StockItem]
  order : BatchOrder
  plan : MultiBoardPlan
  closing_inventory : Inventory
}

///|
pub extend BatchRecord with Eq::{equal, not_equal}

///|
pub extend BatchRecord with @debug.Debug::{to_repr}

///|
/// Formatting helper for StockSelectionStrategy.
pub fn format_stock_strategy(s : StockSelectionStrategy) -> String {
  match s {
    NewStockFirst => "NewStockFirst"
    RemnantFirst => "RemnantFirst"
    BestFit => "BestFit"
  }
}

///|
/// Formatting helper for GrainDirection.
pub fn format_grain(g : GrainDirection) -> String {
  match g {
    NoGrain => "NoGrain"
    HorizontalGrain => "Horizontal"
    VerticalGrain => "Vertical"
  }
}

///|
/// Stable strategy identifier string for deterministic tie-breaking.
pub fn strategy_pair_id(
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
) -> String {
  "\{format_stock_strategy(stock_strategy)}+\{format_strategy(cut_strategy)}"
}
