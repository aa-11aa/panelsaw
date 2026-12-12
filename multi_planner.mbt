///|
/// Validate a BatchOrder's basic inputs (batch_id, parts, material/thickness, rules, recovery).
pub fn validate_batch_order(order : BatchOrder) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  let bid = Some(order.batch_id)
  if order.batch_id.length() == 0 {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "non-empty batch_id",
        "\"\"",
        "Batch order batch_id must not be empty.",
        batch_id=bid,
      ),
    )
  }
  if order.parts.length() == 0 {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "parts.length() > 0",
        "0",
        "Batch order must contain at least one requested part.",
        batch_id=bid,
      ),
    )
  } else if order.parts.length() > MAX_PARTS {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "parts.length() <= \{MAX_PARTS}",
        "\{order.parts.length()}",
        "Batch order part count exceeds safe Phase 2 limit.",
        batch_id=bid,
      ),
    )
  }
  if order.rules.kerf < 0 || order.rules.kerf > MAX_KERF {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "0 <= kerf <= \{MAX_KERF}",
        "kerf = \{order.rules.kerf}",
        "Order kerf width is invalid or exceeds safe bounds.",
        batch_id=bid,
      ),
    )
  }
  if order.rules.trim_left < 0 ||
    order.rules.trim_right < 0 ||
    order.rules.trim_top < 0 ||
    order.rules.trim_bottom < 0 ||
    order.rules.trim_left > MAX_TRIM ||
    order.rules.trim_right > MAX_TRIM ||
    order.rules.trim_top > MAX_TRIM ||
    order.rules.trim_bottom > MAX_TRIM {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "0 <= trim <= \{MAX_TRIM}",
        "L:\{order.rules.trim_left}, R:\{order.rules.trim_right}, T:\{order.rules.trim_top}, B:\{order.rules.trim_bottom}",
        "Order four-side trim values are negative or exceed safe bounds.",
        batch_id=bid,
      ),
    )
  }
  if order.rules.max_stages != 2 && order.rules.max_stages != 3 {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "max_stages in {2, 3}",
        "max_stages = \{order.rules.max_stages}",
        "Order max_stages must be 2 or 3.",
        batch_id=bid,
      ),
    )
  }
  match order.remnant_trim {
    NoRetrim => ()
    ExplicitRetrim(l, r, t, b) =>
      if l < 0 ||
        r < 0 ||
        t < 0 ||
        b < 0 ||
        l > MAX_TRIM ||
        r > MAX_TRIM ||
        t > MAX_TRIM ||
        b > MAX_TRIM {
        issues.push(
          make_batch_issue(
            InvalidBatchInput,
            "0 <= remnant retrim <= \{MAX_TRIM}",
            "L:\{l}, R:\{r}, T:\{t}, B:\{b}",
            "Explicit remnant retrim values are negative or exceed safe bounds.",
            batch_id=bid,
          ),
        )
      }
  }
  for iss in validate_recovery_rules(order.recovery, batch_id=bid) {
    issues.push(iss)
  }
  let seen : Map[String, Bool] = Map([])
  for op in order.parts {
    if op.part.id.length() == 0 {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "non-empty part id",
          "\"\"",
          "Order part ID must not be empty.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    } else if seen.contains(op.part.id) {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "unique part id",
          op.part.id,
          "Duplicate part ID in batch order.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    } else {
      seen[op.part.id] = true
    }
    if op.part.width <= 0 || op.part.width > MAX_DIMENSION {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "0 < width <= \{MAX_DIMENSION}",
          "width = \{op.part.width}",
          "Order part width is out of bounds.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    }
    if op.part.height <= 0 || op.part.height > MAX_DIMENSION {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "0 < height <= \{MAX_DIMENSION}",
          "height = \{op.part.height}",
          "Order part height is out of bounds.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    }
    if op.material.length() == 0 {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "non-empty material",
          "\"\"",
          "Order part material must not be empty.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    }
    if op.thickness <= 0 || op.thickness > MAX_DIMENSION {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "0 < thickness <= \{MAX_DIMENSION}",
          "thickness = \{op.thickness}",
          "Order part thickness is out of bounds.",
          batch_id=bid,
          part_id=Some(op.part.id),
        ),
      )
    }
  }
  issues
}

///|
/// Internal evaluation result for cutting one candidate stock item against remaining order parts.
priv struct CandidateEvaluation {
  stock : StockItem
  assignment : BoardAssignment
  placed_count : Int32
  scrap_area : Int64
  loss_area : Int64
  cut_count : Int32
  util_bps : Int64
}

///|
/// Evaluate cutting a single stock item against the currently remaining order parts.
/// Returns None if no compatible part can be cut from this stock item.
fn evaluate_stock_candidate(
  stock : StockItem,
  remaining : Array[OrderPart],
  order : BatchOrder,
  cut_strategy : PlanStrategy,
) -> CandidateEvaluation? {
  let eff_rules = effective_rules_for_stock(stock, order)
  let board : Board = { width: stock.width, height: stock.height, }
  match compute_usable_rect(board, eff_rules) {
    None => return None
    Some(_) => ()
  }

  // Filter parts compatible in material, thickness, and grain, and construct grain-safe proxy Parts.
  let proxy_parts : Array[Part] = []
  let forced_rotated : Map[String, Bool] = Map([])
  for op in remaining {
    if op.material != stock.material || op.thickness != stock.thickness {
      continue
    }
    let unrot_ok = grain_rotation_valid(stock.grain, op.grain, false)
    let rot_ok = op.part.allow_rotate &&
      grain_rotation_valid(stock.grain, op.grain, true)
    if !unrot_ok && !rot_ok {
      continue
    }
    if unrot_ok && rot_ok {
      proxy_parts.push(op.part)
    } else if unrot_ok {
      proxy_parts.push({ ..op.part, allow_rotate: false, })
    } else {
      // Only 90-degree rotated orientation preserves grain alignment.
      forced_rotated[op.part.id] = true
      proxy_parts.push({
        id: op.part.id,
        width: op.part.height,
        height: op.part.width,
        allow_rotate: false,
      })
    }
  }

  if proxy_parts.length() == 0 {
    return None
  }

  let raw_plan = plan_cuts(board, eff_rules, proxy_parts, cut_strategy)
  match raw_plan.status {
    Complete | Partial => ()
    InvalidInput | NoPlanFound => return None
  }
  if raw_plan.stats.placed_part_count <= 0 {
    return None
  }

  // Rewrite forced-rotated finished leaf flags back to original part orientation (rotated = true)
  // so Phase 1 `validate_plan_against` verifies against the unmodified original Part dimensions.
  let rewritten_nodes : Array[CutNode] = []
  let assigned_part_ids : Array[String] = []
  let recovered : Array[StockItem] = []
  let scraps : Array[ScrapRecord] = []
  let mut scrap_area_sum = 0L

  for node in raw_plan.tree.nodes {
    match node.kind {
      FinishedPart(pid, rot) => {
        let final_rot = if forced_rotated.contains(pid) { true } else { rot }
        rewritten_nodes.push({ ..node, kind: FinishedPart(pid, final_rot), })
        assigned_part_ids.push(pid)
      }
      Remnant => {
        rewritten_nodes.push(node)
        if classify_remnant(node.rect, stock.grain, order.recovery) {
          let rem_id = "\{order.batch_id}-R-\{stock.id}-N\{node.id}"
          recovered.push(
            StockItem::new_remnant(
              rem_id,
              stock,
              order.batch_id,
              node.id,
              node.rect.width,
              node.rect.height,
            ),
          )
        } else {
          let area = rect_area(node.rect)
          scraps.push({
            stock_id: stock.id,
            node_id: node.id,
            rect: node.rect,
            area,
          })
          match checked_add_i64(scrap_area_sum, area) {
            Some(next) => scrap_area_sum = next
            None => return None
          }
        }
      }
      Internal(_) => rewritten_nodes.push(node)
    }
  }

  // Normalize sub-plan status to Complete with respect to `assigned_part_ids`.
  let sub_plan : CutPlan = {
    ..raw_plan,
    status: Complete,
    tree: { root_id: raw_plan.tree.root_id, nodes: rewritten_nodes, },
    unplaced_part_ids: [],
  }

  let s_area = stock_area(stock)
  let delivered = sub_plan.stats.parts_area
  let util_bps = match checked_util_bps(delivered, s_area) {
    Some(v) => v
    None => return None
  }
  let loss = match
    checked_add_i64(sub_plan.stats.kerf_loss, sub_plan.stats.trim_loss) {
    Some(v) => v
    None => return None
  }

  let assignment : BoardAssignment = {
    stock_id: stock.id,
    stock_kind: stock.kind,
    effective_rules: eff_rules,
    assigned_part_ids,
    cut_plan: sub_plan,
    recovered_remnants: recovered,
    scrap_records: scraps,
  }

  Some({
    stock,
    assignment,
    placed_count: sub_plan.stats.placed_part_count,
    scrap_area: scrap_area_sum,
    loss_area: loss,
    cut_count: sub_plan.stats.cut_count,
    util_bps,
  })
}

///|
/// Deterministic comparator for BestFit candidate selection.
/// Returns true if candidate `a` is strictly preferred over candidate `b`.
fn best_fit_better(a : CandidateEvaluation, b : CandidateEvaluation) -> Bool {
  if a.placed_count != b.placed_count {
    return a.placed_count > b.placed_count
  }
  if a.scrap_area != b.scrap_area {
    return a.scrap_area < b.scrap_area
  }
  if a.util_bps != b.util_bps {
    return a.util_bps > b.util_bps
  }
  if a.loss_area != b.loss_area {
    return a.loss_area < b.loss_area
  }
  if a.cut_count != b.cut_count {
    return a.cut_count < b.cut_count
  }
  if a.stock.kind != b.stock.kind {
    return a.stock.kind == ReusableRemnant
  }
  a.stock.id < b.stock.id
}

///|
/// Sort available stock items deterministically for NewStockFirst or RemnantFirst.
fn sort_stock_candidates(
  items : Array[StockItem],
  prefer_remnants : Bool,
) -> Array[StockItem] {
  let out = items.copy()
  out.sort_by(fn(a, b) {
    if a.kind != b.kind {
      if prefer_remnants {
        if a.kind == ReusableRemnant {
          -1
        } else {
          1
        }
      } else if a.kind == NewBoard {
        -1
      } else {
        1
      }
    } else {
      let area_a = stock_area(a)
      let area_b = stock_area(b)
      if area_a != area_b {
        area_a.compare(area_b)
      } else {
        a.id.compare(b.id)
      }
    }
  })
  out
}

///|
fn make_invalid_batch_plan(
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
  issues : Array[BatchValidationIssue],
) -> MultiBoardPlan {
  {
    batch_id: order.batch_id,
    stock_strategy,
    cut_strategy,
    status: InvalidInput,
    assignments: [],
    unplaced_part_ids: order.parts.map(fn(op) { op.part.id }),
    events: [],
    stats: empty_batch_stats(),
    input_issues: issues,
  }
}

///|
fn overflow_batch_plan(
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
  field : String,
) -> MultiBoardPlan {
  make_invalid_batch_plan(order, stock_strategy, cut_strategy, [
    make_batch_issue(
      ArithmeticOverflow,
      "\{field} <= \{MAX_SAFE_AREA}",
      "overflow",
      "Checked Int64 accumulation overflowed on \{field}.",
      batch_id=Some(order.batch_id),
    ),
  ])
}

///|
/// Plan a multi-board / multi-remnant batch without mutating the caller's inventory snapshot.
/// Returns `(MultiBoardPlan, projected_closing_inventory)`.
///
/// Note: This is a deterministic heuristic planner and does not claim global optimality.
pub fn plan_batch(
  inventory : Inventory,
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
) -> (MultiBoardPlan, Inventory) {
  let working = inventory.clone()
  let input_issues = validate_batch_order(order)
  if input_issues.length() > 0 {
    let plan : MultiBoardPlan = {
      batch_id: order.batch_id,
      stock_strategy,
      cut_strategy,
      status: InvalidInput,
      assignments: [],
      unplaced_part_ids: order.parts.map(fn(op) { op.part.id }),
      events: [],
      stats: empty_batch_stats(),
      input_issues,
    }
    return (plan, working)
  }

  let opening_area = match working.available_area() {
    Some(a) => a
    None => {
      let plan : MultiBoardPlan = {
        batch_id: order.batch_id,
        stock_strategy,
        cut_strategy,
        status: InvalidInput,
        assignments: [],
        unplaced_part_ids: order.parts.map(fn(op) { op.part.id }),
        events: [],
        stats: empty_batch_stats(),
        input_issues: [
          make_batch_issue(
            ArithmeticOverflow,
            "opening area <= \{MAX_SAFE_AREA}",
            "overflow",
            "Opening available inventory area overflowed safe Int64 bounds.",
            batch_id=Some(order.batch_id),
          ),
        ],
      }
      return (plan, working)
    }
  }

  let mut remaining = order.parts.copy()
  let assignments : Array[BoardAssignment] = []
  let events : Array[InventoryEvent] = []

  let mut consumed_new_area = 0L
  let mut consumed_rem_area = 0L
  let mut consumed_new_cnt = 0
  let mut consumed_rem_cnt = 0
  let mut delivered_area = 0L
  let mut kerf_sum = 0L
  let mut trim_sum = 0L
  let mut scrap_sum = 0L
  let mut recovered_sum = 0L
  let mut total_cuts = 0
  let mut delivered_cnt = 0

  while remaining.length() > 0 {
    let avail = working.available_items()
    if avail.length() == 0 {
      break
    }

    let chosen : CandidateEvaluation? = match stock_strategy {
      NewStockFirst => {
        let ordered = sort_stock_candidates(avail, false)
        let mut found : CandidateEvaluation? = None
        for item in ordered {
          match evaluate_stock_candidate(item, remaining, order, cut_strategy) {
            Some(ev) => {
              found = Some(ev)
              break
            }
            None => ()
          }
        }
        found
      }
      RemnantFirst => {
        let ordered = sort_stock_candidates(avail, true)
        let mut found : CandidateEvaluation? = None
        for item in ordered {
          match evaluate_stock_candidate(item, remaining, order, cut_strategy) {
            Some(ev) => {
              found = Some(ev)
              break
            }
            None => ()
          }
        }
        found
      }
      BestFit => {
        let mut best : CandidateEvaluation? = None
        for item in avail {
          match evaluate_stock_candidate(item, remaining, order, cut_strategy) {
            Some(ev) =>
              match best {
                None => best = Some(ev)
                Some(cur) => if best_fit_better(ev, cur) { best = Some(ev) }
              }
            None => ()
          }
        }
        best
      }
    }

    match chosen {
      None => break
      Some(ev) => {
        // Update working snapshot: mark chosen stock as Consumed, add recovered remnants as Available.
        let s_area = stock_area(ev.stock)
        for i = 0; i < working.items.length(); i = i + 1 {
          if working.items[i].id == ev.stock.id {
            working.items[i] = { ..working.items[i], status: Consumed, }
            break
          }
        }
        events.push(ConsumedStock(ev.stock.id, order.batch_id, s_area))

        match ev.stock.kind {
          NewBoard => {
            match checked_add_i64(consumed_new_area, s_area) {
              Some(next) => consumed_new_area = next
              None =>
                return (
                  overflow_batch_plan(
                    order, stock_strategy, cut_strategy, "consumed_new_board_area",
                  ),
                  inventory.clone(),
                )
            }
            consumed_new_cnt = consumed_new_cnt + 1
          }
          ReusableRemnant => {
            match checked_add_i64(consumed_rem_area, s_area) {
              Some(next) => consumed_rem_area = next
              None =>
                return (
                  overflow_batch_plan(
                    order, stock_strategy, cut_strategy, "consumed_remnant_area",
                  ),
                  inventory.clone(),
                )
            }
            consumed_rem_cnt = consumed_rem_cnt + 1
          }
        }

        for rem in ev.assignment.recovered_remnants {
          let r_area = stock_area(rem)
          working.items.push(rem)
          let node_id = match rem.source_node_id {
            Some(nid) => nid
            None => -1
          }
          events.push(
            RecoveredRemnant(
              rem.id,
              ev.stock.id,
              order.batch_id,
              node_id,
              r_area,
            ),
          )
          match checked_add_i64(recovered_sum, r_area) {
            Some(next) => recovered_sum = next
            None =>
              return (
                overflow_batch_plan(
                  order, stock_strategy, cut_strategy, "recovered_remnant_area",
                ),
                inventory.clone(),
              )
          }
        }

        for sc in ev.assignment.scrap_records {
          events.push(
            ScrappedRemnant(ev.stock.id, order.batch_id, sc.node_id, sc.area),
          )
          match checked_add_i64(scrap_sum, sc.area) {
            Some(next) => scrap_sum = next
            None =>
              return (
                overflow_batch_plan(
                  order, stock_strategy, cut_strategy, "scrap_area",
                ),
                inventory.clone(),
              )
          }
        }

        match
          checked_add_i64(
            delivered_area,
            ev.assignment.cut_plan.stats.parts_area,
          ) {
          Some(next) => delivered_area = next
          None =>
            return (
              overflow_batch_plan(
                order, stock_strategy, cut_strategy, "delivered_parts_area",
              ),
              inventory.clone(),
            )
        }
        match
          checked_add_i64(kerf_sum, ev.assignment.cut_plan.stats.kerf_loss) {
          Some(next) => kerf_sum = next
          None =>
            return (
              overflow_batch_plan(
                order, stock_strategy, cut_strategy, "kerf_loss",
              ),
              inventory.clone(),
            )
        }
        match
          checked_add_i64(trim_sum, ev.assignment.cut_plan.stats.trim_loss) {
          Some(next) => trim_sum = next
          None =>
            return (
              overflow_batch_plan(
                order, stock_strategy, cut_strategy, "trim_loss",
              ),
              inventory.clone(),
            )
        }
        total_cuts = total_cuts + ev.assignment.cut_plan.stats.cut_count
        delivered_cnt = delivered_cnt + ev.assignment.assigned_part_ids.length()
        assignments.push(ev.assignment)

        // Remove placed parts from remaining list.
        let placed_set : Map[String, Bool] = Map([])
        for pid in ev.assignment.assigned_part_ids {
          placed_set[pid] = true
        }
        let next_remaining : Array[OrderPart] = []
        for op in remaining {
          if !placed_set.contains(op.part.id) {
            next_remaining.push(op)
          }
        }
        remaining = next_remaining
      }
    }
  }

  let unplaced_ids = remaining.map(fn(op) { op.part.id })
  let closing_area = match working.available_area() {
    Some(a) => a
    None =>
      return (
        overflow_batch_plan(
          order, stock_strategy, cut_strategy, "closing_available_area",
        ),
        inventory.clone(),
      )
  }
  let status = if delivered_cnt == 0 {
    NoPlanFound
  } else if unplaced_ids.length() == 0 {
    Complete
  } else {
    Partial
  }

  let stats : BatchStats = {
    opening_available_area: opening_area,
    added_new_board_area: 0L,
    consumed_new_board_area: consumed_new_area,
    consumed_remnant_area: consumed_rem_area,
    consumed_new_board_count: consumed_new_cnt,
    consumed_remnant_count: consumed_rem_cnt,
    delivered_parts_area: delivered_area,
    kerf_loss: kerf_sum,
    trim_loss: trim_sum,
    scrap_area: scrap_sum,
    recovered_remnant_area: recovered_sum,
    closing_available_area: closing_area,
    total_cuts,
    delivered_part_count: delivered_cnt,
    unplaced_part_count: unplaced_ids.length(),
  }

  let plan : MultiBoardPlan = {
    batch_id: order.batch_id,
    stock_strategy,
    cut_strategy,
    status,
    assignments,
    unplaced_part_ids: unplaced_ids,
    events,
    stats,
    input_issues: [],
  }
  (plan, working)
}

///|
/// Deterministic comparison comparator across two StrategyComparisonEntry outcomes.
/// Priority order:
/// 1. More delivered parts (incomplete solutions cannot win via utilization).
/// 2. Less new stock board area consumed.
/// 3. Less unrecoverable scrap area.
/// 4. Less kerf loss.
/// 5. Fewer total cuts.
/// 6. Stable strategy_id lexicographical tie-breaker.
pub fn compare_strategy_entries(
  a : StrategyComparisonEntry,
  b : StrategyComparisonEntry,
) -> Int32 {
  // Prefer valid executable plans over invalid / NoPlanFound plans.
  let a_ok = a.validation.is_valid &&
    (a.plan.status == Complete || a.plan.status == Partial)
  let b_ok = b.validation.is_valid &&
    (b.plan.status == Complete || b.plan.status == Partial)
  if a_ok != b_ok {
    return if a_ok { -1 } else { 1 }
  }
  if a.plan.stats.delivered_part_count != b.plan.stats.delivered_part_count {
    return b.plan.stats.delivered_part_count.compare(
      a.plan.stats.delivered_part_count,
    )
  }
  if a.plan.stats.consumed_new_board_area !=
    b.plan.stats.consumed_new_board_area {
    return a.plan.stats.consumed_new_board_area.compare(
      b.plan.stats.consumed_new_board_area,
    )
  }
  if a.plan.stats.scrap_area != b.plan.stats.scrap_area {
    return a.plan.stats.scrap_area.compare(b.plan.stats.scrap_area)
  }
  if a.plan.stats.kerf_loss != b.plan.stats.kerf_loss {
    return a.plan.stats.kerf_loss.compare(b.plan.stats.kerf_loss)
  }
  if a.plan.stats.total_cuts != b.plan.stats.total_cuts {
    return a.plan.stats.total_cuts.compare(b.plan.stats.total_cuts)
  }
  a.strategy_id.compare(b.strategy_id)
}

///|
/// Compare multiple (StockSelectionStrategy, PlanStrategy) combinations on identical
/// immutable snapshots of `inventory`. Returns all evaluated entries and their deterministic ranking.
pub fn compare_strategies(
  inventory : Inventory,
  order : BatchOrder,
  strategy_pairs~ : Array[(StockSelectionStrategy, PlanStrategy)] = [
    (NewStockFirst, VerticalFirst),
    (NewStockFirst, HorizontalFirst),
    (RemnantFirst, VerticalFirst),
    (RemnantFirst, HorizontalFirst),
    (BestFit, VerticalFirst),
    (BestFit, HorizontalFirst),
  ],
) -> StrategyComparisonResult {
  let entries : Array[StrategyComparisonEntry] = []
  for pair in strategy_pairs {
    let (s_strat, c_strat) = pair
    let snap = inventory.clone()
    let (plan, closing) = plan_batch(snap, order, s_strat, c_strat)
    let validation = validate_batch_transition(snap, [], order, plan, closing)
    entries.push({
      strategy_id: strategy_pair_id(s_strat, c_strat),
      stock_strategy: s_strat,
      cut_strategy: c_strat,
      plan,
      projected_inventory: closing,
      validation,
    })
  }

  let indices : Array[Int32] = []
  for i = 0; i < entries.length(); i = i + 1 {
    indices.push(i)
  }
  indices.sort_by(fn(ia, ib) {
    compare_strategy_entries(entries[ia], entries[ib])
  })

  let best_index : Int32? = if indices.length() > 0 {
    let top = entries[indices[0]]
    if top.validation.is_valid &&
      (top.plan.status == Complete || top.plan.status == Partial) {
      Some(indices[0])
    } else {
      None
    }
  } else {
    None
  }

  { batch_id: order.batch_id, entries, ranked_indices: indices, best_index, }
}
