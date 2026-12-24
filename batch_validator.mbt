///|
fn fail_batch_validation(
  issues : Array[BatchValidationIssue],
  recomputed~ : BatchStats? = None,
  area_err~ : Int64 = 0L,
) -> BatchValidationResult {
  {
    is_valid: false,
    issues,
    recomputed_stats: recomputed,
    area_balance_error: area_err,
  }
}

///|
/// Check all items in a map for lineage cycles via parent_stock_id traversal.
fn check_map_lineage_cycles(
  items_map : Map[String, StockItem],
  batch_id : String?,
) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  for id, _ in items_map {
    let visited : Map[String, Bool] = Map([])
    let mut cur : String? = Some(id)
    while true {
      match cur {
        None => break
        Some(cid) => {
          if visited.contains(cid) {
            issues.push(
              make_batch_issue(
                LineageCycleDetected,
                "acyclic lineage chain",
                "cycle at \{cid}",
                "Cycle detected in stock item parent_stock_id lineage chain.",
                batch_id~,
                stock_id=Some(cid),
              ),
            )
            break
          }
          visited[cid] = true
          match items_map.get(cid) {
            Some(item) => cur = item.parent_stock_id
            None => break
          }
        }
      }
    }
  }
  issues
}

///|
/// Independently validate a single batch transition from external opening inventory,
/// newly added stock boards, external order constraints, multi-board plan, event log,
/// and declared closing inventory.
///
/// Never calls the multi-board planner or Phase 1 planner; replays every board assignment
/// through Phase 1 `validate_plan_against` and enforces exact 0 mm^2 area conservation.
pub fn validate_batch_transition(
  opening_inventory : Inventory,
  added_new_boards : Array[StockItem],
  order : BatchOrder,
  plan : MultiBoardPlan,
  closing_inventory : Inventory,
) -> BatchValidationResult {
  let bid = Some(order.batch_id)

  // 1. Validate external order specification independently.
  let order_issues = validate_batch_order(order)
  if order_issues.length() > 0 {
    return fail_batch_validation(order_issues)
  }

  if plan.batch_id != order.batch_id {
    return fail_batch_validation([
      make_batch_issue(
        InvalidBatchInput,
        "batch_id = \{order.batch_id}",
        "batch_id = \{plan.batch_id}",
        "Plan batch_id does not match external order batch_id.",
        batch_id=bid,
      ),
    ])
  }

  // 2. Independently validate opening inventory integrity (duplicates, parent-child double counting,
  //    source uniqueness, dimensions/material/thickness/grain consistency, and lineage cycles).
  let opening_integrity = validate_inventory_integrity(
    opening_inventory,
    batch_id=bid,
  )
  if opening_integrity.length() > 0 {
    return fail_batch_validation(opening_integrity)
  }

  let working_map : Map[String, StockItem] = Map([])
  let mut opening_avail_area = 0L

  for item in opening_inventory.items {
    working_map[item.id] = item
    if item.status == Available {
      match checked_add_i64(opening_avail_area, stock_area(item)) {
        Some(next) => opening_avail_area = next
        None =>
          return fail_batch_validation([
            make_batch_issue(
              ArithmeticOverflow,
              "opening available area <= \{MAX_SAFE_AREA}",
              "overflow",
              "Opening available area overflowed safe Int64 bounds.",
              batch_id=bid,
              stock_id=Some(item.id),
            ),
          ])
      }
    }
  }

  // 3. Validate and admit added_new_boards into independent working inventory.
  let expected_events : Array[InventoryEvent] = []
  let mut added_new_area = 0L
  for nb in added_new_boards {
    let nb_errs = validate_stock_item(nb, batch_id=bid)
    if nb_errs.length() > 0 {
      return fail_batch_validation(nb_errs)
    }
    if nb.kind != NewBoard || nb.status != Available {
      return fail_batch_validation([
        make_batch_issue(
          StockStateMismatch,
          "NewBoard with Available status",
          "invalid added_new_board state",
          "Added new board must have kind=NewBoard and status=Available.",
          batch_id=bid,
          stock_id=Some(nb.id),
        ),
      ])
    }
    if working_map.contains(nb.id) {
      return fail_batch_validation([
        make_batch_issue(
          DuplicateStockId,
          "unique added new board id",
          nb.id,
          "Added new board ID already exists in inventory.",
          batch_id=bid,
          stock_id=Some(nb.id),
        ),
      ])
    }
    let a = stock_area(nb)
    match checked_add_i64(added_new_area, a) {
      Some(next) => added_new_area = next
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "added new board area <= \{MAX_SAFE_AREA}",
            "overflow",
            "Added new board area overflowed safe Int64 bounds.",
            batch_id=bid,
            stock_id=Some(nb.id),
          ),
        ])
    }
    working_map[nb.id] = nb
    expected_events.push(AddedNewBoard(nb.id, a))
  }

  // Re-verify full inventory integrity after admitting added_new_boards
  // (catches adding a parent board that conflicts with an existing historical remnant).
  if added_new_boards.length() > 0 {
    let post_add_items : Array[StockItem] = opening_inventory.items.copy()
    for nb in added_new_boards {
      post_add_items.push(nb)
    }
    let post_add_errs = validate_inventory_integrity(
      { items: post_add_items, },
      batch_id=bid,
    )
    if post_add_errs.length() > 0 {
      return fail_batch_validation(post_add_errs)
    }
  }

  // 4. Build external order parts lookup map.
  // Recompute preflight diagnostics from authoritative inputs before rejecting
  // the plan status. Never read a plan's own input_issues as evidence.
  match plan.status {
    Complete | Partial => ()
    InvalidInput | NoPlanFound =>
      return fail_batch_validation([
        make_batch_issue(
          InvalidBatchPlanStatus,
          "Complete or Partial",
          format_status(plan.status),
          "Multi-board plan status does not represent an executable batch plan.",
          batch_id=bid,
        ),
      ])
  }

  let req_map : Map[String, OrderPart] = Map([])
  for op in order.parts {
    req_map[op.part.id] = op
  }
  let delivered_parts : Map[String, String] = Map([])
  let claimed_parts : Map[String, Bool] = Map([])
  let reserved_ids : Map[String, Bool] = Map([])
  for _, item in working_map {
    reserved_ids[item.id] = true
    reserved_ids[item.origin_board_id] = true
    if item.parent_stock_id is Some(pid) {
      reserved_ids[pid] = true
    }
  }

  let mut consumed_new_area = 0L
  let mut consumed_rem_area = 0L
  let mut consumed_new_cnt = 0
  let mut consumed_rem_cnt = 0
  let mut delivered_parts_area = 0L
  let mut total_kerf_loss = 0L
  let mut total_trim_loss = 0L
  let mut total_scrap_area = 0L
  let mut total_recovered_area = 0L
  let mut total_cuts = 0
  let mut delivered_part_count = 0

  // 5. Independently replay every board assignment in execution order.
  for assignment in plan.assignments {
    let sid = assignment.stock_id
    let stock = match working_map.get(sid) {
      None =>
        return fail_batch_validation([
          make_batch_issue(
            StockNotFound,
            "existing available stock item",
            "stock \{sid} not found",
            "Assignment consumes a non-existent or fabricated stock item.",
            batch_id=bid,
            stock_id=Some(sid),
          ),
        ])
      Some(s) => s
    }

    match stock.status {
      Available => ()
      Consumed =>
        return fail_batch_validation([
          make_batch_issue(
            StockAlreadyConsumed,
            "Available stock item",
            "stock \{sid} already Consumed",
            "Stock item or remnant was consumed more than once.",
            batch_id=bid,
            stock_id=Some(sid),
            board_id=Some(stock.origin_board_id),
          ),
        ])
      Scrapped =>
        return fail_batch_validation([
          make_batch_issue(
            StockScrapped,
            "Available stock item",
            "stock \{sid} is Scrapped",
            "Scrapped material cannot be consumed for cutting.",
            batch_id=bid,
            stock_id=Some(sid),
            board_id=Some(stock.origin_board_id),
          ),
        ])
    }

    if assignment.stock_kind != stock.kind {
      return fail_batch_validation([
        make_batch_issue(
          StockStateMismatch,
          "matching stock_kind",
          "mismatched stock_kind for \{sid}",
          "Assignment stock_kind does not match inventory stock kind.",
          batch_id=bid,
          stock_id=Some(sid),
          board_id=Some(stock.origin_board_id),
        ),
      ])
    }

    let exp_rules = effective_rules_for_stock(stock, order)
    if assignment.effective_rules != exp_rules {
      return fail_batch_validation([
        make_batch_issue(
          EffectiveRulesMismatch,
          "kerf=\{exp_rules.kerf}, trim=(\{exp_rules.trim_left},\{exp_rules.trim_right},\{exp_rules.trim_top},\{exp_rules.trim_bottom}), max_stages=\{exp_rules.max_stages}",
          "kerf=\{assignment.effective_rules.kerf}, trim=(\{assignment.effective_rules.trim_left},\{assignment.effective_rules.trim_right},\{assignment.effective_rules.trim_top},\{assignment.effective_rules.trim_bottom}), max_stages=\{assignment.effective_rules.max_stages}",
          "Assignment effective_rules do not match external order and remnant trim policy.",
          batch_id=bid,
          stock_id=Some(sid),
          board_id=Some(stock.origin_board_id),
        ),
      ])
    }

    if assignment.assigned_part_ids.length() == 0 {
      return fail_batch_validation([
        make_batch_issue(
          InvalidBatchInput,
          "at least one assigned part per consumed board",
          "0 assigned parts",
          "Consumed stock item must deliver at least one requested part.",
          batch_id=bid,
          stock_id=Some(sid),
          board_id=Some(stock.origin_board_id),
        ),
      ])
    }

    // Validate assigned parts exist, are unique across the batch, and match material/thickness.
    let assigned_raw_parts : Array[Part] = []
    for pid in assignment.assigned_part_ids {
      let req_op = match req_map.get(pid) {
        None =>
          return fail_batch_validation([
            make_batch_issue(
              UnknownBatchPartId,
              "requested part id in batch order",
              pid,
              "Board assignment references a part ID not in the batch order.",
              batch_id=bid,
              stock_id=Some(sid),
              board_id=Some(stock.origin_board_id),
              part_id=Some(pid),
            ),
          ])
        Some(op) => op
      }
      if claimed_parts.contains(pid) {
        return fail_batch_validation([
          make_batch_issue(
            DuplicateBatchPartDelivery,
            "single delivery of part \{pid}",
            "duplicate delivery on stock \{sid}",
            "Requested part ID delivered more than once in batch.",
            batch_id=bid,
            stock_id=Some(sid),
            board_id=Some(stock.origin_board_id),
            part_id=Some(pid),
          ),
        ])
      }
      if req_op.material != stock.material {
        return fail_batch_validation([
          make_batch_issue(
            MaterialMismatch,
            "material = \{req_op.material}",
            "stock material = \{stock.material}",
            "Part material does not match stock item material.",
            batch_id=bid,
            stock_id=Some(sid),
            board_id=Some(stock.origin_board_id),
            part_id=Some(pid),
          ),
        ])
      }
      if req_op.thickness != stock.thickness {
        return fail_batch_validation([
          make_batch_issue(
            ThicknessMismatch,
            "thickness = \{req_op.thickness}",
            "stock thickness = \{stock.thickness}",
            "Part thickness does not match stock item thickness.",
            batch_id=bid,
            stock_id=Some(sid),
            board_id=Some(stock.origin_board_id),
            part_id=Some(pid),
          ),
        ])
      }
      claimed_parts[pid] = true
      assigned_raw_parts.push(req_op.part)
    }

    // Invoke Phase 1 independent external-order validator on this board's cut plan.
    if assignment.cut_plan.status != Complete ||
      assignment.cut_plan.unplaced_part_ids.length() != 0 {
      return fail_batch_validation([
        make_batch_issue(
          InvalidBatchPlanStatus,
          "complete sub-plan for exactly assigned parts",
          format_status(assignment.cut_plan.status),
          "Board assignment must deliver every part it claims; missing parts belong to the batch-level list.",
          batch_id=bid,
          stock_id=Some(sid),
        ),
      ])
    }
    let stock_board : Board = { width: stock.width, height: stock.height, }
    let sub_val = validate_plan_against(
      stock_board,
      exp_rules,
      assigned_raw_parts,
      assignment.cut_plan,
    )
    if !sub_val.is_valid {
      let first_sub = if sub_val.issues.length() > 0 {
        sub_val.issues[0]
      } else {
        make_issue(
          InvalidPlanStatus,
          "valid sub-plan",
          "invalid sub-plan",
          "Phase 1 sub-plan validation failed.",
        )
      }
      return fail_batch_validation([
        make_batch_issue(
          SubPlanValidationFailed,
          first_sub.expected,
          first_sub.actual,
          "Phase 1 external validator rejected board \{sid}: \{first_sub.message}",
          batch_id=bid,
          stock_id=Some(sid),
          board_id=Some(stock.origin_board_id),
          part_id=first_sub.part_id,
          step=first_sub.step,
          node_id=first_sub.node_id,
        ),
      ])
    }

    // Independently check grain alignment for every finished part leaf.
    for fnode in assignment.cut_plan.tree.finished_part_nodes() {
      match fnode.kind {
        FinishedPart(pid, rotated) => {
          match req_map.get(pid) {
            Some(req_op) =>
              if !grain_rotation_valid(stock.grain, req_op.grain, rotated) {
                return fail_batch_validation([
                  make_batch_issue(
                    IllegalGrainRotation,
                    "grain-compatible orientation for stock=\{format_grain(stock.grain)} part=\{format_grain(req_op.grain)}",
                    "rotated=\{rotated}",
                    "Part rotation violates grain direction alignment with stock item.",
                    batch_id=bid,
                    stock_id=Some(sid),
                    board_id=Some(stock.origin_board_id),
                    part_id=Some(pid),
                    node_id=Some(fnode.id),
                  ),
                ])
              }
            None => ()
          }
          delivered_parts[pid] = sid
        }
        _ => ()
      }
    }

    // Independently verify every Remnant leaf classification (reusable vs scrap), dimensions, and lineage.
    let rec_by_node : Map[Int32, StockItem] = Map([])
    for rem in assignment.recovered_remnants {
      let rem_errs = validate_stock_item(rem, batch_id=bid)
      if rem_errs.length() > 0 {
        return fail_batch_validation(rem_errs)
      }
      match rem.source_node_id {
        None =>
          return fail_batch_validation([
            make_batch_issue(
              LineageParentMismatch,
              "Some(source_node_id)",
              "None",
              "Recovered remnant must reference its source cut tree leaf node ID.",
              batch_id=bid,
              stock_id=Some(rem.id),
              board_id=Some(stock.origin_board_id),
            ),
          ])
        Some(nid) =>
          if rec_by_node.contains(nid) {
            return fail_batch_validation([
              make_batch_issue(
                DuplicateStockId,
                "unique recovered remnant per leaf node",
                "duplicate node \{nid}",
                "Multiple recovered remnants claim the same cut tree leaf node.",
                batch_id=bid,
                stock_id=Some(rem.id),
                board_id=Some(stock.origin_board_id),
                node_id=Some(nid),
              ),
            ])
          } else {
            rec_by_node[nid] = rem
          }
      }
    }

    let scrap_by_node : Map[Int32, ScrapRecord] = Map([])
    for sc in assignment.scrap_records {
      if sc.stock_id != sid {
        return fail_batch_validation([
          make_batch_issue(
            RemnantClassificationError,
            "scrap stock_id = \{sid}",
            "scrap stock_id = \{sc.stock_id}",
            "Scrap record references a different stock ID.",
            batch_id=bid,
            stock_id=Some(sid),
            node_id=Some(sc.node_id),
          ),
        ])
      }
      if scrap_by_node.contains(sc.node_id) {
        return fail_batch_validation([
          make_batch_issue(
            RemnantClassificationError,
            "unique scrap record per leaf node",
            "duplicate node \{sc.node_id}",
            "Multiple scrap records reference the same leaf node.",
            batch_id=bid,
            stock_id=Some(sid),
            node_id=Some(sc.node_id),
          ),
        ])
      }
      scrap_by_node[sc.node_id] = sc
    }

    let seen_remnant_leaf_nodes : Map[Int32, Bool] = Map([])
    for leaf in assignment.cut_plan.tree.remnant_nodes() {
      seen_remnant_leaf_nodes[leaf.id] = true
      let is_reusable = classify_remnant(leaf.rect, stock.grain, order.recovery)
      let leaf_area = rect_area(leaf.rect)
      if is_reusable {
        if scrap_by_node.contains(leaf.id) {
          return fail_batch_validation([
            make_batch_issue(
              RemnantClassificationError,
              "ReusableRemnant (meets recovery rules)",
              "classified as Scrap at node \{leaf.id}",
              "Leaf remnant satisfies recovery thresholds but was classified as scrap.",
              batch_id=bid,
              stock_id=Some(sid),
              board_id=Some(stock.origin_board_id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        let rem = match rec_by_node.get(leaf.id) {
          None =>
            return fail_batch_validation([
              make_batch_issue(
                RemnantClassificationError,
                "recovered remnant entry for node \{leaf.id}",
                "missing",
                "Reusable leaf remnant is missing from recovered_remnants.",
                batch_id=bid,
                stock_id=Some(sid),
                board_id=Some(stock.origin_board_id),
                node_id=Some(leaf.id),
              ),
            ])
          Some(r) => r
        }
        if rem.kind != ReusableRemnant ||
          rem.status != Available ||
          !rem.is_trimmed {
          return fail_batch_validation([
            make_batch_issue(
              StockStateMismatch,
              "ReusableRemnant, Available, is_trimmed=true",
              "invalid recovered remnant state",
              "Recovered remnant has invalid kind, status, or trim flag.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.width != leaf.rect.width || rem.height != leaf.rect.height {
          return fail_batch_validation([
            make_batch_issue(
              InvalidStockItem,
              "\{leaf.rect.width}x\{leaf.rect.height}",
              "\{rem.width}x\{rem.height}",
              "Recovered remnant dimensions do not match cut tree leaf rectangle.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.material != stock.material {
          return fail_batch_validation([
            make_batch_issue(
              MaterialMismatch,
              stock.material,
              rem.material,
              "Recovered remnant material does not match parent stock.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.thickness != stock.thickness {
          return fail_batch_validation([
            make_batch_issue(
              ThicknessMismatch,
              "\{stock.thickness}",
              "\{rem.thickness}",
              "Recovered remnant thickness does not match parent stock.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.grain != stock.grain {
          return fail_batch_validation([
            make_batch_issue(
              IllegalGrainRotation,
              format_grain(stock.grain),
              format_grain(rem.grain),
              "Recovered remnant grain does not match parent stock.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.parent_stock_id != Some(sid) ||
          rem.source_batch_id != order.batch_id {
          return fail_batch_validation([
            make_batch_issue(
              LineageParentMismatch,
              "parent=\{sid}, batch=\{order.batch_id}",
              "parent=\{@debug.to_string(rem.parent_stock_id)}, batch=\{rem.source_batch_id}",
              "Recovered remnant lineage parent or batch ID is tampered.",
              batch_id=bid,
              stock_id=Some(rem.id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        if rem.origin_board_id != stock.origin_board_id {
          return fail_batch_validation([
            make_batch_issue(
              LineageOriginMismatch,
              stock.origin_board_id,
              rem.origin_board_id,
              "Recovered remnant origin_board_id does not match parent origin_board_id.",
              batch_id=bid,
              stock_id=Some(rem.id),
              board_id=Some(stock.origin_board_id),
              node_id=Some(leaf.id),
            ),
          ])
        }
      } else {
        if rec_by_node.contains(leaf.id) {
          return fail_batch_validation([
            make_batch_issue(
              RemnantClassificationError,
              "Scrap (below recovery thresholds)",
              "classified as ReusableRemnant at node \{leaf.id}",
              "Leaf remnant fails recovery thresholds but was admitted as reusable inventory.",
              batch_id=bid,
              stock_id=Some(sid),
              board_id=Some(stock.origin_board_id),
              node_id=Some(leaf.id),
            ),
          ])
        }
        let sc = match scrap_by_node.get(leaf.id) {
          None =>
            return fail_batch_validation([
              make_batch_issue(
                RemnantClassificationError,
                "scrap record for node \{leaf.id}",
                "missing",
                "Unrecoverable scrap leaf is missing from scrap_records.",
                batch_id=bid,
                stock_id=Some(sid),
                board_id=Some(stock.origin_board_id),
                node_id=Some(leaf.id),
              ),
            ])
          Some(s) => s
        }
        if sc.rect != leaf.rect || sc.area != leaf_area {
          return fail_batch_validation([
            make_batch_issue(
              RemnantClassificationError,
              "rect=\{format_rect(leaf.rect)}, area=\{leaf_area}",
              "rect=\{format_rect(sc.rect)}, area=\{sc.area}",
              "Scrap record geometry or area does not match cut tree leaf.",
              batch_id=bid,
              stock_id=Some(sid),
              node_id=Some(leaf.id),
            ),
          ])
        }
      }
    }

    // Reject fabricated/phantom recovered remnants or scrap records not backed by real leaf nodes.
    for nid, rem in rec_by_node {
      if !seen_remnant_leaf_nodes.contains(nid) {
        return fail_batch_validation([
          make_batch_issue(
            FabricatedInventory,
            "existing remnant leaf node in CutTree",
            "phantom node \{nid} for remnant \{rem.id}",
            "Recovered remnant references a non-existent or non-remnant CutTree node.",
            batch_id=bid,
            stock_id=Some(rem.id),
            node_id=Some(nid),
          ),
        ])
      }
    }
    for nid, _ in scrap_by_node {
      if !seen_remnant_leaf_nodes.contains(nid) {
        return fail_batch_validation([
          make_batch_issue(
            RemnantClassificationError,
            "existing remnant leaf node in CutTree",
            "phantom scrap node \{nid}",
            "Scrap record references a non-existent or non-remnant CutTree node.",
            batch_id=bid,
            stock_id=Some(sid),
            node_id=Some(nid),
          ),
        ])
      }
    }

    // Update independent working inventory state & event log.
    let s_area = stock_area(stock)
    working_map[sid] = { ..stock, status: Consumed, }
    expected_events.push(ConsumedStock(sid, order.batch_id, s_area))

    match stock.kind {
      NewBoard => {
        match checked_add_i64(consumed_new_area, s_area) {
          Some(next) => consumed_new_area = next
          None =>
            return fail_batch_validation([
              make_batch_issue(
                ArithmeticOverflow,
                "consumed_new_board_area <= \{MAX_SAFE_AREA}",
                "overflow",
                "Consumed new board area overflowed safe Int64 bounds.",
                batch_id=bid,
                stock_id=Some(sid),
              ),
            ])
        }
        consumed_new_cnt = consumed_new_cnt + 1
      }
      ReusableRemnant => {
        match checked_add_i64(consumed_rem_area, s_area) {
          Some(next) => consumed_rem_area = next
          None =>
            return fail_batch_validation([
              make_batch_issue(
                ArithmeticOverflow,
                "consumed_remnant_area <= \{MAX_SAFE_AREA}",
                "overflow",
                "Consumed remnant area overflowed safe Int64 bounds.",
                batch_id=bid,
                stock_id=Some(sid),
              ),
            ])
        }
        consumed_rem_cnt = consumed_rem_cnt + 1
      }
    }

    for rem in assignment.recovered_remnants {
      if reserved_ids.contains(rem.id) {
        return fail_batch_validation([
          make_batch_issue(
            DuplicateStockId,
            "unique recovered remnant id",
            rem.id,
            "Recovered remnant ID collides with an existing or historically reserved stock ID.",
            batch_id=bid,
            stock_id=Some(rem.id),
          ),
        ])
      }
      let r_area = stock_area(rem)
      reserved_ids[rem.id] = true
      working_map[rem.id] = rem
      let nid = match rem.source_node_id {
        Some(n) => n
        None => -1
      }
      expected_events.push(
        RecoveredRemnant(rem.id, sid, order.batch_id, nid, r_area),
      )
      match checked_add_i64(total_recovered_area, r_area) {
        Some(next) => total_recovered_area = next
        None =>
          return fail_batch_validation([
            make_batch_issue(
              ArithmeticOverflow,
              "recovered_remnant_area <= \{MAX_SAFE_AREA}",
              "overflow",
              "Recovered remnant area overflowed safe Int64 bounds.",
              batch_id=bid,
              stock_id=Some(rem.id),
            ),
          ])
      }
    }

    for sc in assignment.scrap_records {
      expected_events.push(
        ScrappedRemnant(sid, order.batch_id, sc.node_id, sc.area),
      )
      match checked_add_i64(total_scrap_area, sc.area) {
        Some(next) => total_scrap_area = next
        None =>
          return fail_batch_validation([
            make_batch_issue(
              ArithmeticOverflow,
              "scrap_area <= \{MAX_SAFE_AREA}",
              "overflow",
              "Scrap area overflowed safe Int64 bounds.",
              batch_id=bid,
              stock_id=Some(sid),
            ),
          ])
      }
    }

    let sub_stats = match sub_val.recomputed_stats {
      Some(st) => st
      None => assignment.cut_plan.stats
    }
    match checked_add_i64(delivered_parts_area, sub_stats.parts_area) {
      Some(next) => delivered_parts_area = next
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "delivered_parts_area <= \{MAX_SAFE_AREA}",
            "overflow",
            "Delivered parts area overflowed safe Int64 bounds.",
            batch_id=bid,
          ),
        ])
    }
    match checked_add_i64(total_kerf_loss, sub_stats.kerf_loss) {
      Some(next) => total_kerf_loss = next
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "kerf_loss <= \{MAX_SAFE_AREA}",
            "overflow",
            "Kerf loss overflowed safe Int64 bounds.",
            batch_id=bid,
          ),
        ])
    }
    match checked_add_i64(total_trim_loss, sub_stats.trim_loss) {
      Some(next) => total_trim_loss = next
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "trim_loss <= \{MAX_SAFE_AREA}",
            "overflow",
            "Trim loss overflowed safe Int64 bounds.",
            batch_id=bid,
          ),
        ])
    }
    total_cuts = total_cuts + sub_stats.cut_count
    delivered_part_count = delivered_part_count + sub_stats.placed_part_count
  }

  // 6. Check demand completeness and unplaced_part_ids consistency.
  let issues : Array[BatchValidationIssue] = []
  let actual_missing : Map[String, Bool] = Map([])
  let mut missing_cnt = 0
  for op in order.parts {
    if !delivered_parts.contains(op.part.id) {
      actual_missing[op.part.id] = true
      missing_cnt = missing_cnt + 1
    }
  }

  match plan.status {
    Complete => {
      if missing_cnt > 0 {
        for op in order.parts {
          if !delivered_parts.contains(op.part.id) {
            issues.push(
              make_batch_issue(
                MissingBatchPart,
                "part \{op.part.id} delivered",
                "missing",
                "Plan claims Complete status but requested part was not delivered.",
                batch_id=bid,
                part_id=Some(op.part.id),
              ),
            )
          }
        }
      }
      if plan.unplaced_part_ids.length() > 0 {
        issues.push(
          make_batch_issue(
            UnplacedBatchListMismatch,
            "empty unplaced_part_ids",
            format_strings(plan.unplaced_part_ids),
            "Complete multi-board plan must not list unplaced parts.",
            batch_id=bid,
          ),
        )
      }
    }
    Partial => {
      if delivered_part_count == 0 || missing_cnt == 0 {
        issues.push(
          make_batch_issue(
            InvalidBatchPlanStatus,
            "delivered > 0 and missing > 0",
            "delivered=\{delivered_part_count}, missing=\{missing_cnt}",
            "Partial multi-board plan must have both delivered and missing parts.",
            batch_id=bid,
          ),
        )
      }
      let listed : Map[String, Bool] = Map([])
      for uid in plan.unplaced_part_ids {
        if listed.contains(uid) || !actual_missing.contains(uid) {
          issues.push(
            make_batch_issue(
              UnplacedBatchListMismatch,
              "exact set of missing part IDs",
              uid,
              "Unplaced part list contains duplicate or already-delivered/unknown part ID.",
              batch_id=bid,
              part_id=Some(uid),
            ),
          )
        } else {
          listed[uid] = true
        }
      }
      for mid, _ in actual_missing {
        if !listed.contains(mid) {
          issues.push(
            make_batch_issue(
              UnplacedBatchListMismatch,
              "missing part \{mid} listed",
              "omitted",
              "Unplaced part was omitted from unplaced_part_ids.",
              batch_id=bid,
              part_id=Some(mid),
            ),
          )
        }
      }
    }
    InvalidInput | NoPlanFound => ()
  }

  // 7. Verify event log matches independently replayed events.
  if plan.events != expected_events {
    issues.push(
      make_batch_issue(
        EventLogMismatch,
        "\{expected_events.length()} replayed inventory events",
        "\{plan.events.length()} declared events",
        "Declared inventory event log does not match independently replayed material transitions.",
        batch_id=bid,
      ),
    )
  }

  // 8. Verify closing_inventory matches working_map 1-to-1 and is cycle-free.
  let closing_map : Map[String, StockItem] = Map([])
  for item in closing_inventory.items {
    if closing_map.contains(item.id) {
      issues.push(
        make_batch_issue(
          DuplicateStockId,
          "unique stock id in closing inventory",
          item.id,
          "Closing inventory contains duplicate stock ID.",
          batch_id=bid,
          stock_id=Some(item.id),
        ),
      )
    } else {
      closing_map[item.id] = item
    }
    match working_map.get(item.id) {
      None =>
        issues.push(
          make_batch_issue(
            FabricatedInventory,
            "stock item traceable to opening inventory, added boards, or cut tree",
            "fabricated stock \{item.id}",
            "Closing inventory contains a fabricated stock item not produced by replay.",
            batch_id=bid,
            stock_id=Some(item.id),
          ),
        )
      Some(exp_item) =>
        if item != exp_item {
          issues.push(
            make_batch_issue(
              ClosingInventoryMismatch,
              "replayed item \{exp_item.id} (\{exp_item.width}x\{exp_item.height}, status=\{@debug.to_string(exp_item.status)})",
              "declared item \{item.id} (\{item.width}x\{item.height}, status=\{@debug.to_string(item.status)})",
              "Closing inventory item does not match independently replayed state.",
              batch_id=bid,
              stock_id=Some(item.id),
            ),
          )
        }
    }
  }
  for id, _ in working_map {
    if !closing_map.contains(id) {
      issues.push(
        make_batch_issue(
          ClosingInventoryMismatch,
          "item \{id} present in closing inventory",
          "missing",
          "Replayed inventory item is missing from declared closing inventory.",
          batch_id=bid,
          stock_id=Some(id),
        ),
      )
    }
  }
  for cyc in check_map_lineage_cycles(closing_map, bid) {
    issues.push(cyc)
  }
  for cerr in validate_inventory_integrity(closing_inventory, batch_id=bid) {
    issues.push(cerr)
  }

  // 9. Independently compute closing available area and enforce exact 0 mm^2 area conservation.
  let mut closing_avail_area = 0L
  for _, item in working_map {
    if item.status == Available {
      match checked_add_i64(closing_avail_area, stock_area(item)) {
        Some(next) => closing_avail_area = next
        None =>
          return fail_batch_validation([
            make_batch_issue(
              ArithmeticOverflow,
              "closing_available_area <= \{MAX_SAFE_AREA}",
              "overflow",
              "Closing available area overflowed safe Int64 bounds.",
              batch_id=bid,
            ),
          ])
      }
    }
  }

  let lhs = match checked_add_i64(opening_avail_area, added_new_area) {
    Some(v) => v
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "opening + added <= \{MAX_SAFE_AREA}",
          "overflow",
          "Batch LHS area sum overflowed safe Int64 bounds.",
          batch_id=bid,
        ),
      ])
  }

  let rhs_opt = checked_add_i64(delivered_parts_area, total_kerf_loss)
    .bind(fn(x) { checked_add_i64(x, total_trim_loss) })
    .bind(fn(x) { checked_add_i64(x, total_scrap_area) })
    .bind(fn(x) { checked_add_i64(x, closing_avail_area) })
  let rhs = match rhs_opt {
    Some(v) => v
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "rhs area sum <= \{MAX_SAFE_AREA}",
          "overflow",
          "Batch RHS area sum overflowed safe Int64 bounds.",
          batch_id=bid,
        ),
      ])
  }

  let area_balance_error = lhs - rhs
  if area_balance_error != 0L {
    issues.push(
      make_batch_issue(
        BatchAreaConservationFailed,
        "opening(\{opening_avail_area}) + added(\{added_new_area}) = \{lhs} mm^2",
        "parts(\{delivered_parts_area}) + kerf(\{total_kerf_loss}) + trim(\{total_trim_loss}) + scrap(\{total_scrap_area}) + closing(\{closing_avail_area}) = \{rhs} mm^2",
        "Batch area conservation failed (non-zero residual).",
        batch_id=bid,
      ),
    )
  }

  let recomputed : BatchStats = {
    opening_available_area: opening_avail_area,
    added_new_board_area: added_new_area,
    consumed_new_board_area: consumed_new_area,
    consumed_remnant_area: consumed_rem_area,
    consumed_new_board_count: consumed_new_cnt,
    consumed_remnant_count: consumed_rem_cnt,
    delivered_parts_area,
    kerf_loss: total_kerf_loss,
    trim_loss: total_trim_loss,
    scrap_area: total_scrap_area,
    recovered_remnant_area: total_recovered_area,
    closing_available_area: closing_avail_area,
    total_cuts,
    delivered_part_count,
    unplaced_part_count: missing_cnt,
  }

  if plan.stats != recomputed {
    issues.push(
      make_batch_issue(
        BatchStatsMismatch,
        "recomputed batch stats",
        "declared batch stats",
        "Plan-declared BatchStats do not match independently recomputed batch statistics.",
        batch_id=bid,
      ),
    )
  }

  {
    is_valid: issues.length() == 0,
    issues,
    recomputed_stats: Some(recomputed),
    area_balance_error,
  }
}

///|
/// Independently validate a continuous sequence of batches from `initial_inventory`.
/// Verifies every single batch transition AND enforces cumulative cross-batch area conservation
/// where intermediate recovered-and-reused remnants are never double-counted as new stock.
pub fn validate_multi_batch_sequence(
  initial_inventory : Inventory,
  batches : Array[BatchRecord],
) -> BatchValidationResult {
  let seen_batches : Map[String, Bool] = Map([])
  for rec in batches {
    let bid = rec.order.batch_id
    if seen_batches.contains(bid) {
      return fail_batch_validation([
        make_batch_issue(
          InvalidBatchInput,
          "unique batch_id within one sequence",
          bid,
          "Sequence contains a duplicate batch ID.",
          batch_id=Some(bid),
        ),
      ])
    }
    seen_batches[bid] = true
  }
  // Validate the opening snapshot even when there are zero batches. Without
  // this guard, an empty sequence skips validate_batch_transition entirely and
  // accepts duplicate/inconsistent initial inventory.
  let initial_integrity = validate_inventory_integrity(initial_inventory)
  if initial_integrity.length() > 0 {
    return fail_batch_validation(initial_integrity)
  }

  let init_area = match initial_inventory.available_area() {
    Some(a) => a
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "initial area <= \{MAX_SAFE_AREA}",
          "overflow",
          "Initial inventory available area overflowed safe Int64 bounds.",
        ),
      ])
  }

  let mut cur_inv = initial_inventory
  let mut total_added = 0L
  let mut total_consumed_new = 0L
  let mut total_consumed_rem = 0L
  let mut total_consumed_new_cnt = 0
  let mut total_consumed_rem_cnt = 0
  let mut total_parts = 0L
  let mut total_kerf = 0L
  let mut total_trim = 0L
  let mut total_scrap = 0L
  let mut total_recovered = 0L
  let mut total_cuts = 0
  let mut total_delivered_cnt = 0
  let mut total_unplaced_cnt = 0

  for rec in batches {
    let res = validate_batch_transition(
      cur_inv,
      rec.added_new_boards,
      rec.order,
      rec.plan,
      rec.closing_inventory,
    )
    if !res.is_valid {
      return res
    }
    let st = match res.recomputed_stats {
      Some(s) => s
      None => rec.plan.stats
    }
    match checked_add_i64(total_added, st.added_new_board_area) {
      Some(v) => total_added = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative added <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative added_new_board_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_consumed_new, st.consumed_new_board_area) {
      Some(v) => total_consumed_new = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative consumed_new <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative consumed_new_board_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_consumed_rem, st.consumed_remnant_area) {
      Some(v) => total_consumed_rem = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative consumed_rem <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative consumed_remnant_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_parts, st.delivered_parts_area) {
      Some(v) => total_parts = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative parts <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative delivered_parts_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_kerf, st.kerf_loss) {
      Some(v) => total_kerf = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative kerf <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative kerf_loss overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_trim, st.trim_loss) {
      Some(v) => total_trim = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative trim <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative trim_loss overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_scrap, st.scrap_area) {
      Some(v) => total_scrap = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative scrap <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative scrap_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    match checked_add_i64(total_recovered, st.recovered_remnant_area) {
      Some(v) => total_recovered = v
      None =>
        return fail_batch_validation([
          make_batch_issue(
            ArithmeticOverflow,
            "cumulative recovered <= \{MAX_SAFE_AREA}",
            "overflow",
            "Cumulative recovered_remnant_area overflowed.",
            batch_id=Some(rec.order.batch_id),
          ),
        ])
    }
    total_consumed_new_cnt = total_consumed_new_cnt +
      st.consumed_new_board_count
    total_consumed_rem_cnt = total_consumed_rem_cnt + st.consumed_remnant_count
    total_cuts = total_cuts + st.total_cuts
    total_delivered_cnt = total_delivered_cnt + st.delivered_part_count
    total_unplaced_cnt = total_unplaced_cnt + st.unplaced_part_count
    cur_inv = rec.closing_inventory
  }

  let final_closing = match cur_inv.available_area() {
    Some(a) => a
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "final closing area <= \{MAX_SAFE_AREA}",
          "overflow",
          "Final closing available area overflowed.",
        ),
      ])
  }

  let lhs = match checked_add_i64(init_area, total_added) {
    Some(v) => v
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "cumulative LHS <= \{MAX_SAFE_AREA}",
          "overflow",
          "Cumulative LHS overflowed.",
        ),
      ])
  }
  let rhs_opt = checked_add_i64(total_parts, total_kerf)
    .bind(fn(x) { checked_add_i64(x, total_trim) })
    .bind(fn(x) { checked_add_i64(x, total_scrap) })
    .bind(fn(x) { checked_add_i64(x, final_closing) })
  let rhs = match rhs_opt {
    Some(v) => v
    None =>
      return fail_batch_validation([
        make_batch_issue(
          ArithmeticOverflow,
          "cumulative RHS <= \{MAX_SAFE_AREA}",
          "overflow",
          "Cumulative RHS overflowed.",
        ),
      ])
  }

  let err = lhs - rhs
  let agg_stats : BatchStats = {
    opening_available_area: init_area,
    added_new_board_area: total_added,
    consumed_new_board_area: total_consumed_new,
    consumed_remnant_area: total_consumed_rem,
    consumed_new_board_count: total_consumed_new_cnt,
    consumed_remnant_count: total_consumed_rem_cnt,
    delivered_parts_area: total_parts,
    kerf_loss: total_kerf,
    trim_loss: total_trim,
    scrap_area: total_scrap,
    recovered_remnant_area: total_recovered,
    closing_available_area: final_closing,
    total_cuts,
    delivered_part_count: total_delivered_cnt,
    unplaced_part_count: total_unplaced_cnt,
  }

  if err != 0L {
    return fail_batch_validation(
      [
        make_batch_issue(
          BatchAreaConservationFailed,
          "initial(\{init_area}) + added(\{total_added}) = \{lhs} mm^2",
          "parts(\{total_parts}) + kerf(\{total_kerf}) + trim(\{total_trim}) + scrap(\{total_scrap}) + closing(\{final_closing}) = \{rhs} mm^2",
          "Cumulative multi-batch area conservation failed.",
        ),
      ],
      recomputed=Some(agg_stats),
      area_err=err,
    )
  }

  {
    is_valid: true,
    issues: [],
    recomputed_stats: Some(agg_stats),
    area_balance_error: 0L,
  }
}
