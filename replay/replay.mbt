///|
/// State of a single panel rectangle during step-by-step cut replay.
#derive(Eq, Debug)
pub(all) enum ReplayPanelRole {
  Active
  FinishedPart(String, Bool)
  ReusableRemnant(String)
  Scrap
  UnclassifiedRemnant
}

///|
pub extend ReplayPanelRole with Eq::{equal, not_equal}

///|
pub extend ReplayPanelRole with @debug.Debug::{to_repr}

///|
/// A panel present in a reconstructed replay frame.
#derive(Eq, Debug)
pub(all) struct ReplayPanel {
  node_id : Int32
  rect : @panelsaw.Rect
  area : Int64
  role : ReplayPanelRole
}

///|
pub extend ReplayPanel with Eq::{equal, not_equal}

///|
pub extend ReplayPanel with @debug.Debug::{to_repr}

///|
/// Incremental per-cut delta record in execution order (1-based step).
#derive(Eq, Debug)
pub(all) struct ReplayStep {
  step : Int32
  stage : Int32
  direction : @panelsaw.CutDirection
  position : Int32
  kerf : Int32
  parent_id : Int32
  parent_rect : @panelsaw.Rect
  first_child_id : Int32
  first_child_rect : @panelsaw.Rect
  second_child_id : Int32
  second_child_rect : @panelsaw.Rect
  kerf_rect : @panelsaw.Rect
  step_kerf_loss : Int64
  cumulative_kerf_loss : Int64
  active_panel_count : Int32
  active_area : Int64
  step_area_balance_error : Int64
}

///|
pub extend ReplayStep with Eq::{equal, not_equal}

///|
pub extend ReplayStep with @debug.Debug::{to_repr}

///|
/// Reconstructed snapshot at any step `0..total_steps` (Step 0 = post-trim usable root).
/// Intermediate steps keep uncut panels as `Active` (never prematurely marked finished/scrap).
#derive(Eq, Debug)
pub(all) struct ReplayFrame {
  step : Int32
  total_steps : Int32
  current_cut : ReplayStep?
  panels : Array[ReplayPanel]
  active_area : Int64
  finished_parts_area : Int64
  reusable_remnant_area : Int64
  scrap_area : Int64
  unclassified_remnant_area : Int64
  trim_loss : Int64
  cumulative_kerf_loss : Int64
  board_area : Int64
  area_balance_error : Int64
}

///|
pub extend ReplayFrame with Eq::{equal, not_equal}

///|
pub extend ReplayFrame with @debug.Debug::{to_repr}

///|
/// Complete step-by-step replay payload for a single board cutting plan.
#derive(Eq, Debug)
pub(all) struct CutReplay {
  stock_id : String?
  board : @panelsaw.Board
  rules : @panelsaw.CutRules
  usable_rect : @panelsaw.Rect?
  board_area : Int64
  trim_loss : Int64
  is_valid : Bool
  validation : @panelsaw.ValidationResult
  steps : Array[ReplayStep]
  final_leaves : Array[ReplayPanel]
  final_stats : @panelsaw.PlanStats?
}

///|
pub extend CutReplay with Eq::{equal, not_equal}

///|
pub extend CutReplay with @debug.Debug::{to_repr}

///|
/// Complete replay payload for a multi-board batch plan.
#derive(Eq, Debug)
pub(all) struct MultiBoardReplay {
  batch_id : String
  is_valid : Bool
  validation : @panelsaw.BatchValidationResult
  board_replays : Array[CutReplay]
}

///|
pub extend MultiBoardReplay with Eq::{equal, not_equal}

///|
pub extend MultiBoardReplay with @debug.Debug::{to_repr}

///|
/// Build a verified step-by-step CutReplay for a single board plan using the independent
/// Phase 1 external-order validator (`validate_plan_against`).
///
/// If validation fails, returns `is_valid = false` with the exact validation diagnostics
/// and only the valid prefix steps replayed prior to the conflict.
pub fn build_single_board_replay(
  board : @panelsaw.Board,
  rules : @panelsaw.CutRules,
  parts : Array[@panelsaw.Part],
  plan : @panelsaw.CutPlan,
  stock_id~ : String? = None,
  recovery~ : @panelsaw.RecoveryRules? = None,
  grain~ : @panelsaw.GrainDirection = NoGrain,
  remnant_ids~ : Map[Int32, String] = Map([]),
) -> CutReplay {
  let validation = @panelsaw.validate_plan_against(board, rules, parts, plan)
  let usable_opt = @panelsaw.compute_usable_rect(board, rules)
  let b_area = if board.width > 0 && board.height > 0 {
    @panelsaw.board_area(board)
  } else {
    0L
  }
  let t_loss = match usable_opt {
    Some(u) => @panelsaw.compute_trim_loss(board, u)
    None => 0L
  }

  let usable = match usable_opt {
    Some(u) => u
    None =>
      return {
        stock_id,
        board,
        rules,
        usable_rect: None,
        board_area: b_area,
        trim_loss: 0L,
        is_valid: false,
        validation,
        steps: [],
        final_leaves: [],
        final_stats: validation.recomputed_stats,
      }
  }

  // Independent replay state for generating incremental frames
  let active : Map[Int32, @panelsaw.Rect] = Map([])
  active[0] = usable
  let mut active_area = @panelsaw.rect_area(usable)
  let mut cum_kerf = 0L
  let steps : Array[ReplayStep] = []

  // Replay up to the failing step (or all cuts when valid)
  for cut in plan.cuts {
    let parent_rect = match active.get(cut.parent_id) {
      Some(r) => r
      None => break
    }
    let span = match cut.direction {
      Vertical => parent_rect.width
      Horizontal => parent_rect.height
    }
    if cut.position <= 0 ||
      cut.kerf < 0 ||
      cut.position.to_int64() + cut.kerf.to_int64() >= span.to_int64() {
      break
    }
    let (r1, r2, k_rect, k_area) = match cut.direction {
      Vertical => {
        let left : @panelsaw.Rect = {
          x: parent_rect.x,
          y: parent_rect.y,
          width: cut.position,
          height: parent_rect.height,
        }
        let right : @panelsaw.Rect = {
          x: parent_rect.x + cut.position + cut.kerf,
          y: parent_rect.y,
          width: parent_rect.width - cut.position - cut.kerf,
          height: parent_rect.height,
        }
        let kr : @panelsaw.Rect = {
          x: parent_rect.x + cut.position,
          y: parent_rect.y,
          width: cut.kerf,
          height: parent_rect.height,
        }
        (left, right, kr, cut.kerf.to_int64() * parent_rect.height.to_int64())
      }
      Horizontal => {
        let top : @panelsaw.Rect = {
          x: parent_rect.x,
          y: parent_rect.y,
          width: parent_rect.width,
          height: cut.position,
        }
        let bottom : @panelsaw.Rect = {
          x: parent_rect.x,
          y: parent_rect.y + cut.position + cut.kerf,
          width: parent_rect.width,
          height: parent_rect.height - cut.position - cut.kerf,
        }
        let kr : @panelsaw.Rect = {
          x: parent_rect.x,
          y: parent_rect.y + cut.position,
          width: parent_rect.width,
          height: cut.kerf,
        }
        (top, bottom, kr, cut.kerf.to_int64() * parent_rect.width.to_int64())
      }
    }

    active.remove(cut.parent_id)
    active[cut.first_child_id] = r1
    active[cut.second_child_id] = r2
    active_area = active_area -
      @panelsaw.rect_area(parent_rect) +
      @panelsaw.rect_area(r1) +
      @panelsaw.rect_area(r2)
    cum_kerf = cum_kerf + k_area
    let step_err = b_area - (t_loss + active_area + cum_kerf)

    steps.push({
      step: cut.step,
      stage: cut.stage,
      direction: cut.direction,
      position: cut.position,
      kerf: cut.kerf,
      parent_id: cut.parent_id,
      parent_rect,
      first_child_id: cut.first_child_id,
      first_child_rect: r1,
      second_child_id: cut.second_child_id,
      second_child_rect: r2,
      kerf_rect: k_rect,
      step_kerf_loss: k_area,
      cumulative_kerf_loss: cum_kerf,
      active_panel_count: active.length(),
      active_area,
      step_area_balance_error: step_err,
    })
  }

  // Classify final leaves strictly from the CutTree when valid
  let final_leaves : Array[ReplayPanel] = []
  if validation.is_valid {
    let ids : Array[Int32] = []
    for id, _ in active {
      ids.push(id)
    }
    ids.sort_by(fn(a, b) { a.compare(b) })
    for id in ids {
      let rect = active.get(id).unwrap()
      let area = @panelsaw.rect_area(rect)
      let role : ReplayPanelRole = match plan.tree.find_node(id) {
        Some(node) =>
          match node.kind {
            FinishedPart(pid, rot) => FinishedPart(pid, rot)
            Remnant =>
              match remnant_ids.get(id) {
                Some(rid) => ReusableRemnant(rid)
                None =>
                  match recovery {
                    Some(rec_rules) =>
                      if @panelsaw.classify_remnant(rect, grain, rec_rules) {
                        ReusableRemnant("R-N\{id}")
                      } else {
                        Scrap
                      }
                    None => UnclassifiedRemnant
                  }
              }
            Internal(_) => Active
          }
        None => Active
      }
      final_leaves.push({ node_id: id, rect, area, role, })
    }
  }

  {
    stock_id,
    board,
    rules,
    usable_rect: Some(usable),
    board_area: b_area,
    trim_loss: t_loss,
    is_valid: validation.is_valid,
    validation,
    steps,
    final_leaves,
    final_stats: validation.recomputed_stats,
  }
}

///|
/// Reconstruct the exact board state at any step `0 <= target_step <= replay.steps.length()`.
/// - Step 0: initial post-trim usable root panel (for 0-cut valid plans, classified directly).
/// - Intermediate steps `0 < k < total_steps`: all unconsumed panels have role `Active`
///   (never prematurely classified as finished parts or scrap).
/// - Final step `k == total_steps` (when valid): leaf panels carry their final CutTree roles.
/// Supports forward stepping, jumping to any valid step, and stepping backward by calling
/// `reconstruct_frame(replay, step - 1)`.
pub fn reconstruct_frame(
  replay : CutReplay,
  target_step : Int32,
) -> ReplayFrame? {
  let total = replay.steps.length()
  if target_step < 0 || target_step > total {
    return None
  }
  let usable = match replay.usable_rect {
    Some(u) => u
    None => return None
  }

  let active : Map[Int32, @panelsaw.Rect] = Map([])
  active[0] = usable
  let mut cum_kerf = 0L
  let mut cur_cut : ReplayStep? = None

  for i = 0; i < target_step; i = i + 1 {
    let st = replay.steps[i]
    active.remove(st.parent_id)
    active[st.first_child_id] = st.first_child_rect
    active[st.second_child_id] = st.second_child_rect
    cum_kerf = st.cumulative_kerf_loss
    cur_cut = Some(st)
  }

  let is_final_valid = target_step == total && replay.is_valid
  let panels : Array[ReplayPanel] = []
  let mut active_area = 0L
  let mut finished_area = 0L
  let mut reusable_area = 0L
  let mut scrap_area = 0L
  let mut unclass_area = 0L

  if is_final_valid {
    for leaf in replay.final_leaves {
      panels.push(leaf)
      match leaf.role {
        Active => active_area = active_area + leaf.area
        FinishedPart(_, _) => finished_area = finished_area + leaf.area
        ReusableRemnant(_) => reusable_area = reusable_area + leaf.area
        Scrap => scrap_area = scrap_area + leaf.area
        UnclassifiedRemnant => unclass_area = unclass_area + leaf.area
      }
    }
  } else {
    let ids : Array[Int32] = []
    for id, _ in active {
      ids.push(id)
    }
    ids.sort_by(fn(a, b) { a.compare(b) })
    for id in ids {
      let rect = active.get(id).unwrap()
      let area = @panelsaw.rect_area(rect)
      active_area = active_area + area
      panels.push({ node_id: id, rect, area, role: Active, })
    }
  }

  let accounted = replay.trim_loss +
    cum_kerf +
    active_area +
    finished_area +
    reusable_area +
    scrap_area +
    unclass_area
  let err = replay.board_area - accounted

  Some({
    step: target_step,
    total_steps: total,
    current_cut: cur_cut,
    panels,
    active_area,
    finished_parts_area: finished_area,
    reusable_remnant_area: reusable_area,
    scrap_area,
    unclassified_remnant_area: unclass_area,
    trim_loss: replay.trim_loss,
    cumulative_kerf_loss: cum_kerf,
    board_area: replay.board_area,
    area_balance_error: err,
  })
}

///|
/// Build a verified MultiBoardReplay for a multi-board batch plan using the independent
/// cross-batch validator (`validate_batch_transition`).
pub fn build_multi_board_replay(
  opening_inventory : @panelsaw.Inventory,
  added_new_boards : Array[@panelsaw.StockItem],
  order : @panelsaw.BatchOrder,
  plan : @panelsaw.MultiBoardPlan,
  closing_inventory : @panelsaw.Inventory,
) -> MultiBoardReplay {
  let validation = @panelsaw.validate_batch_transition(
    opening_inventory, added_new_boards, order, plan, closing_inventory,
  )
  let stock_map : Map[String, @panelsaw.StockItem] = Map([])
  for it in opening_inventory.items {
    stock_map[it.id] = it
  }
  for nb in added_new_boards {
    stock_map[nb.id] = nb
  }
  for it in closing_inventory.items {
    if !stock_map.contains(it.id) {
      stock_map[it.id] = it
    }
  }
  let part_map : Map[String, @panelsaw.OrderPart] = Map([])
  for op in order.parts {
    part_map[op.part.id] = op
  }

  let board_replays : Array[CutReplay] = []
  for asgn in plan.assignments {
    let stock_opt = stock_map.get(asgn.stock_id)
    let (board, grain) = match stock_opt {
      Some(s) => {
        let b : @panelsaw.Board = { width: s.width, height: s.height, }
        (b, s.grain)
      }
      None => (asgn.cut_plan.board, @panelsaw.GrainDirection::NoGrain)
    }
    let sub_parts : Array[@panelsaw.Part] = []
    for pid in asgn.assigned_part_ids {
      match part_map.get(pid) {
        Some(op) => sub_parts.push(op.part)
        None => ()
      }
    }
    let rem_ids : Map[Int32, String] = Map([])
    for rem in asgn.recovered_remnants {
      match rem.source_node_id {
        Some(nid) => rem_ids[nid] = rem.id
        None => ()
      }
    }
    board_replays.push(
      build_single_board_replay(
        board,
        asgn.effective_rules,
        sub_parts,
        asgn.cut_plan,
        stock_id=Some(asgn.stock_id),
        recovery=Some(order.recovery),
        grain~,
        remnant_ids=rem_ids,
      ),
    )
  }

  {
    batch_id: order.batch_id,
    is_valid: validation.is_valid,
    validation,
    board_replays,
  }
}
