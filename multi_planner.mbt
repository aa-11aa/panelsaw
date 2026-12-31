///|
/// Validate a BatchOrder's basic inputs (batch_id, parts, material/thickness, rules, recovery).
pub fn validate_batch_order(order : BatchOrder) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  let bid = Some(order.batch_id)
  if is_blank(order.batch_id) {
    issues.push(
      make_batch_issue(
        InvalidBatchInput,
        "non-blank batch_id",
        "\"\{order.batch_id}\"",
        "Batch order batch_id must not be empty or Unicode whitespace-only.",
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
    if is_blank(op.part.id) {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "non-blank part id",
          "\"\{op.part.id}\"",
          "Order part ID must not be empty or Unicode whitespace-only.",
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
    if is_blank(op.material) {
      issues.push(
        make_batch_issue(
          InvalidBatchInput,
          "non-blank material",
          "\"\{op.material}\"",
          "Order part material must not be empty or Unicode whitespace-only.",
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
/// Preserve the historical generated remnant ID when it is free; otherwise
/// deterministically allocate a unique suffixed ID from the shared stock-ID
/// namespace. The used map contains historical/opening, added, previously
/// recovered and already-allocated IDs for this batch.
fn allocate_unique_stock_id(base : String, used : Map[String, Bool]) -> String {
  if !used.contains(base) {
    used[base] = true
    return base
  }
  let mut serial = 1
  while true {
    let candidate = "\{base}-\{serial}"
    if !used.contains(candidate) {
      used[candidate] = true
      return candidate
    }
    serial = serial + 1
  }
  base
}

///|
/// Evaluate cutting a single stock item against the currently remaining order parts.
/// Returns None if no compatible part can be cut from this stock item.
fn evaluate_stock_candidate(
  stock : StockItem,
  remaining : Array[OrderPart],
  order : BatchOrder,
  cut_strategy : PlanStrategy,
  pairs : PairSearch,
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

  let raw_plan = plan_cuts_with_pairs(
    board, eff_rules, proxy_parts, cut_strategy, pairs,
  )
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
/// Plan a multi-board / multi-remnant batch with explicit newly added stock boards,
/// without mutating the caller's opening inventory snapshot.
///
/// Clearly separates opening inventory from `added_new_boards`, emits real `AddedNewBoard`
/// events, tracks `added_new_board_area` with checked Int64 arithmetic, validates both
/// opening inventory and additions, and returns `(MultiBoardPlan, projected_closing_inventory)`
/// ready to pass directly into `validate_batch_transition` or `Inventory::commit_batch`.
///
/// Note: This is a deterministic heuristic planner and does not claim global optimality.
pub fn plan_batch_with_additions(
  opening_inventory : Inventory,
  added_new_boards : Array[StockItem],
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
  reserved_future_ids~ : Array[String] = [],
) -> (MultiBoardPlan, Inventory) {
  // Compare complete batches, too. A newly filled sheet can out-rank
  // a sufficient remnant in BestFit's per-board candidate ordering.
  let pairs : PairSearch = { enabled: true, used: false, }
  let paired = plan_batch_with_pairs(
    opening_inventory, added_new_boards, order, stock_strategy, cut_strategy, reserved_future_ids,
    pairs,
  )
  if !pairs.used || paired.0.status == InvalidInput {
    return paired
  }
  let greedy = plan_batch_with_pairs(
    opening_inventory,
    added_new_boards,
    order,
    stock_strategy,
    cut_strategy,
    reserved_future_ids,
    { enabled: false, used: false, },
  )
  let current = BusinessScore::from_stats(paired.0.stats)
  let other = BusinessScore::from_stats(greedy.0.stats)
  if compare_business_scores(other, current) >= 0 {
    return paired
  }
  let check = validate_batch_transition(
    opening_inventory,
    added_new_boards,
    order,
    greedy.0,
    greedy.1,
  )
  if check.is_valid {
    greedy
  } else {
    paired
  }
}

///|
fn plan_batch_with_pairs(
  opening_inventory : Inventory,
  added_new_boards : Array[StockItem],
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
  reserved_future_ids : Array[String],
  pairs : PairSearch,
) -> (MultiBoardPlan, Inventory) {
  let bid = Some(order.batch_id)
  let input_issues = validate_batch_order(order)
  if input_issues.length() > 0 {
    return (
      make_invalid_batch_plan(order, stock_strategy, cut_strategy, input_issues),
      opening_inventory.clone(),
    )
  }

  let opening_integrity = validate_inventory_integrity(
    opening_inventory,
    batch_id=bid,
  )
  if opening_integrity.length() > 0 {
    return (
      make_invalid_batch_plan(
        order, stock_strategy, cut_strategy, opening_integrity,
      ),
      opening_inventory.clone(),
    )
  }

  let opening_area = match opening_inventory.available_area() {
    Some(a) => a
    None =>
      return (
        overflow_batch_plan(
          order, stock_strategy, cut_strategy, "opening_available_area",
        ),
        opening_inventory.clone(),
      )
  }

  let working = opening_inventory.clone()
  let events : Array[InventoryEvent] = []
  let mut added_area = 0L

  // Validate and admit added_new_boards into cloned working snapshot.
  for nb in added_new_boards {
    let nb_errs = validate_stock_item(nb, batch_id=bid)
    if nb_errs.length() > 0 {
      return (
        make_invalid_batch_plan(order, stock_strategy, cut_strategy, nb_errs),
        opening_inventory.clone(),
      )
    }
    if nb.kind != NewBoard || nb.status != Available {
      return (
        make_invalid_batch_plan(order, stock_strategy, cut_strategy, [
          make_batch_issue(
            StockStateMismatch,
            "NewBoard with Available status",
            "invalid added_new_board state",
            "Added new board must have kind=NewBoard and status=Available.",
            batch_id=bid,
            stock_id=Some(nb.id),
          ),
        ]),
        opening_inventory.clone(),
      )
    }
    if working.get(nb.id) != None {
      return (
        make_invalid_batch_plan(order, stock_strategy, cut_strategy, [
          make_batch_issue(
            DuplicateStockId,
            "unique added new board id",
            nb.id,
            "Added new board ID duplicates an existing or previously added stock ID.",
            batch_id=bid,
            stock_id=Some(nb.id),
          ),
        ]),
        opening_inventory.clone(),
      )
    }
    let a = stock_area(nb)
    match checked_add_i64(added_area, a) {
      Some(next) => added_area = next
      None =>
        return (
          overflow_batch_plan(
            order, stock_strategy, cut_strategy, "added_new_board_area",
          ),
          opening_inventory.clone(),
        )
    }
    working.items.push(nb)
    events.push(AddedNewBoard(nb.id, a))
  }

  // Re-verify global integrity after admitting added_new_boards (e.g., parent-remnant conflicts).
  if added_new_boards.length() > 0 {
    let post_errs = validate_inventory_integrity(working, batch_id=bid)
    if post_errs.length() > 0 {
      return (
        make_invalid_batch_plan(order, stock_strategy, cut_strategy, post_errs),
        opening_inventory.clone(),
      )
    }
  }

  let mut remaining = order.parts.copy()
  let assignments : Array[BoardAssignment] = []
  let used_stock_ids : Map[String, Bool] = Map([])
  for id in reserved_future_ids {
    used_stock_ids[id] = true
  }
  for item in working.items {
    used_stock_ids[item.id] = true
    // Historical lineage references are part of the stock-ID namespace even
    // when their target entity is outside the snapshot. Generating a new
    // remnant with one of these IDs would silently turn a missing parent or
    // origin into a known stock item, changing the meaning of existing
    // lineage. Preserve those referenced names when allocating new IDs.
    if !is_blank(item.origin_board_id) {
      used_stock_ids[item.origin_board_id] = true
    }
    match item.parent_stock_id {
      Some(pid) => if !is_blank(pid) { used_stock_ids[pid] = true }
      None => ()
    }
  }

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
          match
            evaluate_stock_candidate(
              item, remaining, order, cut_strategy, pairs,
            ) {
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
          match
            evaluate_stock_candidate(
              item, remaining, order, cut_strategy, pairs,
            ) {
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
          match
            evaluate_stock_candidate(
              item, remaining, order, cut_strategy, pairs,
            ) {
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
        // Recovered IDs are generated from batch/stock/node. Preserve that exact
        // historical naming when free; if any historical, added, earlier-recovered
        // or already-allocated stock ID occupies it, allocate a deterministic
        // suffix instead. This runs only for the chosen candidate, so discarded
        // candidate evaluations do not reserve names.
        let normalized_recovered : Array[StockItem] = []
        for rem in ev.assignment.recovered_remnants {
          let unique_id = allocate_unique_stock_id(rem.id, used_stock_ids)
          normalized_recovered.push({ ..rem, id: unique_id, })
        }
        let normalized_assignment : BoardAssignment = {
          ..ev.assignment,
          recovered_remnants: normalized_recovered,
        }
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
                  opening_inventory.clone(),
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
                  opening_inventory.clone(),
                )
            }
            consumed_rem_cnt = consumed_rem_cnt + 1
          }
        }

        for rem in normalized_assignment.recovered_remnants {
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
                opening_inventory.clone(),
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
                opening_inventory.clone(),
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
              opening_inventory.clone(),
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
              opening_inventory.clone(),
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
              opening_inventory.clone(),
            )
        }
        total_cuts = total_cuts + ev.assignment.cut_plan.stats.cut_count
        delivered_cnt = delivered_cnt + ev.assignment.assigned_part_ids.length()
        assignments.push(normalized_assignment)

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
        opening_inventory.clone(),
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
    added_new_board_area: added_area,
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
/// Plan a multi-board / multi-remnant batch using only existing opening inventory (no newly added boards).
/// Preserved for full backward compatibility with Phase 2 API.
pub fn plan_batch(
  inventory : Inventory,
  order : BatchOrder,
  stock_strategy : StockSelectionStrategy,
  cut_strategy : PlanStrategy,
) -> (MultiBoardPlan, Inventory) {
  plan_batch_with_additions(inventory, [], order, stock_strategy, cut_strategy)
}

///|
/// Extract a BusinessScore from a BatchStats record.
pub fn BusinessScore::from_stats(stats : BatchStats) -> BusinessScore {
  {
    delivered_part_count: stats.delivered_part_count,
    consumed_new_board_area: stats.consumed_new_board_area,
    scrap_area: stats.scrap_area,
    kerf_loss: stats.kerf_loss,
    total_cuts: stats.total_cuts,
  }
}

///|
/// Construct a zero BusinessScore accumulator for cross-batch summation.
pub fn BusinessScore::zero() -> BusinessScore {
  {
    delivered_part_count: 0,
    consumed_new_board_area: 0L,
    scrap_area: 0L,
    kerf_loss: 0L,
    total_cuts: 0,
  }
}

///|
/// Overflow-safe component-wise addition of two BusinessScore records across batches.
pub fn BusinessScore::add(
  self : BusinessScore,
  other : BusinessScore,
) -> BusinessScore? {
  let new_a = match
    checked_add_i64(self.consumed_new_board_area, other.consumed_new_board_area) {
    Some(v) => v
    None => return None
  }
  let scr_a = match checked_add_i64(self.scrap_area, other.scrap_area) {
    Some(v) => v
    None => return None
  }
  let krf_a = match checked_add_i64(self.kerf_loss, other.kerf_loss) {
    Some(v) => v
    None => return None
  }
  Some({
    delivered_part_count: self.delivered_part_count + other.delivered_part_count,
    consumed_new_board_area: new_a,
    scrap_area: scr_a,
    kerf_loss: krf_a,
    total_cuts: self.total_cuts + other.total_cuts,
  })
}

///|
/// Unified business-metric comparator (<0 means `a` is better, >0 means `b` is better, 0 means business tie).
/// Priority order:
/// 1. More delivered parts (incomplete solutions cannot beat complete solutions via utilization).
/// 2. Less new stock board area consumed.
/// 3. Less unrecoverable scrap area.
/// 4. Less kerf loss.
/// 5. Fewer total cuts.
///
/// Returns 0 when all five business metrics are identical; never uses strategy ID to declare a win.
pub fn compare_business_scores(a : BusinessScore, b : BusinessScore) -> Int32 {
  if a.delivered_part_count != b.delivered_part_count {
    return b.delivered_part_count.compare(a.delivered_part_count)
  }
  if a.consumed_new_board_area != b.consumed_new_board_area {
    return a.consumed_new_board_area.compare(b.consumed_new_board_area)
  }
  if a.scrap_area != b.scrap_area {
    return a.scrap_area.compare(b.scrap_area)
  }
  if a.kerf_loss != b.kerf_loss {
    return a.kerf_loss.compare(b.kerf_loss)
  }
  if a.total_cuts != b.total_cuts {
    return a.total_cuts.compare(b.total_cuts)
  }
  0
}

///|
/// Compute a canonical, ID-free business signature for a multi-board, multi-batch scenario.
/// Uses unambiguous length-prefixed tuple encoding (`encode_tuple_key`) for every field and
/// collection so free-text fields (such as material names containing `:`, `|`, `,`, `;`,
/// spaces, or Unicode/CJK) and differing list structures can never collide.
pub fn scenario_business_signature(
  inventory : Inventory,
  orders : Array[BatchOrder],
) -> String {
  let stock_strs : Array[String] = []
  for item in inventory.items {
    stock_strs.push(
      encode_tuple_key([
        @debug.to_string(item.kind),
        "\{item.width}",
        "\{item.height}",
        item.material,
        "\{item.thickness}",
        format_grain(item.grain),
        @debug.to_string(item.status),
        "\{item.is_trimmed}",
      ]),
    )
  }
  stock_strs.sort_by(fn(a, b) { a.compare(b) })

  let order_strs : Array[String] = []
  for ord in orders {
    let part_strs : Array[String] = []
    for op in ord.parts {
      part_strs.push(
        encode_tuple_key([
          "\{op.part.width}",
          "\{op.part.height}",
          "\{op.part.allow_rotate}",
          op.material,
          "\{op.thickness}",
          format_grain(op.grain),
        ]),
      )
    }
    part_strs.sort_by(fn(a, b) { a.compare(b) })
    let rules_enc = encode_tuple_key([
      "\{ord.rules.kerf}",
      "\{ord.rules.trim_left}",
      "\{ord.rules.trim_right}",
      "\{ord.rules.trim_top}",
      "\{ord.rules.trim_bottom}",
      "\{ord.rules.max_stages}",
    ])
    let retrim_enc = match ord.remnant_trim {
      NoRetrim => encode_tuple_key(["NoRetrim"])
      ExplicitRetrim(l, r, t, b) =>
        encode_tuple_key(["ExplicitRetrim", "\{l}", "\{r}", "\{t}", "\{b}"])
    }
    let rec_enc = encode_tuple_key([
      "\{ord.recovery.min_width}",
      "\{ord.recovery.min_height}",
      "\{ord.recovery.min_area}",
      "\{ord.recovery.allow_swap_dimensions}",
    ])
    order_strs.push(
      encode_tuple_key([
        rules_enc,
        retrim_enc,
        rec_enc,
        encode_tuple_key(part_strs),
      ]),
    )
  }

  encode_tuple_key([encode_tuple_key(stock_strs), encode_tuple_key(order_strs)])
}

///|
/// Deterministic comparison comparator across two StrategyComparisonEntry outcomes.
/// Valid complete or partial plans rank first. Within each group, compare business
/// scores and then use MoonBit string order on `strategy_id` to break exact ties.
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
  let biz = compare_business_scores(
    BusinessScore::from_stats(a.plan.stats),
    BusinessScore::from_stats(b.plan.stats),
  )
  if biz != 0 {
    return biz
  }
  a.strategy_id.compare(b.strategy_id)
}

///|
/// Compare multiple (StockSelectionStrategy, PlanStrategy) combinations on identical
/// immutable snapshots of `opening_inventory` together with the same `added_new_boards`.
pub fn compare_strategies_with_additions(
  opening_inventory : Inventory,
  added_new_boards : Array[StockItem],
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
    let snap = opening_inventory.clone()
    let (plan, closing) = plan_batch_with_additions(
      snap, added_new_boards, order, s_strat, c_strat,
    )
    let validation = validate_batch_transition(
      snap, added_new_boards, order, plan, closing,
    )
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

///|
/// Compare multiple (StockSelectionStrategy, PlanStrategy) combinations on identical
/// immutable snapshots of `inventory` with no newly added boards.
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
  compare_strategies_with_additions(inventory, [], order, strategy_pairs~)
}
