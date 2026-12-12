///|
/// Helper to build a failed ValidationResult with a single fatal issue or collected issues.
fn fail_validation(
  issues : Array[ValidationIssue],
  recomputed~ : PlanStats? = None,
  area_err~ : Int64 = 0L,
) -> ValidationResult {
  {
    is_valid: false,
    issues,
    recomputed_stats: recomputed,
    area_balance_error: area_err,
  }
}

///|
/// Independently validate a CutPlan against external caller-supplied order constraints
/// (`board`, `rules`, `parts`) by checking order fidelity and replaying every guillotine cut
/// strictly from the external board and process rules.
///
/// Trust boundary:
/// - `validate_plan_against(board, rules, parts, plan)` treats the caller-supplied `board`,
///   `rules`, and `parts` as the authoritative specification. Any discrepancy between
///   `plan.board` / `plan.rules` and the external order is rejected with structured errors
///   even if `plan` is internally self-consistent.
/// - Use this entry point whenever validating untrusted or externally supplied plans.
pub fn validate_plan_against(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
  plan : CutPlan,
) -> ValidationResult {
  // 1. Validate external caller-supplied order inputs independently.
  let input_issues = validate_problem(board, rules, parts)
  if input_issues.length() > 0 {
    return fail_validation(input_issues)
  }

  // 2. Reject any plan that modifies external board or process rule constraints.
  let mismatch_issues : Array[ValidationIssue] = []
  if plan.board != board {
    mismatch_issues.push(
      make_issue(
        BoardMismatch,
        "\{board.width}x\{board.height}",
        "\{plan.board.width}x\{plan.board.height}",
        "Plan board dimensions do not match external order board.",
      ),
    )
  }
  if plan.rules.kerf != rules.kerf {
    mismatch_issues.push(
      make_issue(
        RulesKerfMismatch,
        "kerf = \{rules.kerf}",
        "kerf = \{plan.rules.kerf}",
        "Plan kerf width does not match external order process rules.",
      ),
    )
  }
  if plan.rules.trim_left != rules.trim_left ||
    plan.rules.trim_right != rules.trim_right ||
    plan.rules.trim_top != rules.trim_top ||
    plan.rules.trim_bottom != rules.trim_bottom {
    mismatch_issues.push(
      make_issue(
        RulesTrimMismatch,
        "L:\{rules.trim_left}, R:\{rules.trim_right}, T:\{rules.trim_top}, B:\{rules.trim_bottom}",
        "L:\{plan.rules.trim_left}, R:\{plan.rules.trim_right}, T:\{plan.rules.trim_top}, B:\{plan.rules.trim_bottom}",
        "Plan four-side trim allowances do not match external order process rules.",
      ),
    )
  }
  if plan.rules.max_stages != rules.max_stages {
    mismatch_issues.push(
      make_issue(
        RulesMaxStagesMismatch,
        "max_stages = \{rules.max_stages}",
        "max_stages = \{plan.rules.max_stages}",
        "Plan max_stages does not match external order process rules.",
      ),
    )
  }
  if mismatch_issues.length() > 0 {
    return fail_validation(mismatch_issues)
  }

  // 3. Replay strictly using external board and rules.
  validate_plan_core(board, rules, parts, plan)
}

///|
/// Independently validate a CutPlan's internal self-consistency and demand satisfaction
/// using `plan.board` and `plan.rules`.
///
/// Trust boundary:
/// - `validate_plan(plan, parts)` reads `board` and `rules` from `plan` itself. It verifies
///   every cut, stage rule, tree node, part dimension/rotation, and exact area conservation,
///   but assumes the caller already trusts `plan.board` and `plan.rules`.
/// - To verify an untrusted plan against authoritative external order conditions, call
///   `validate_plan_against(board, rules, parts, plan)`.
pub fn validate_plan(plan : CutPlan, parts : Array[Part]) -> ValidationResult {
  validate_plan_core(plan.board, plan.rules, parts, plan)
}

///|
/// Core independent cut-by-cut replay engine.
/// Never invokes the planner, never trusts planner-supplied coordinates, stages, or statistics.
fn validate_plan_core(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
  plan : CutPlan,
) -> ValidationResult {
  // 1. Validate raw problem inputs independently.
  let input_issues = validate_problem(board, rules, parts)
  if input_issues.length() > 0 {
    return fail_validation(input_issues)
  }

  // Only Complete and Partial plans represent executable cutting plans.
  match plan.status {
    Complete | Partial => ()
    InvalidInput | NoPlanFound =>
      return fail_validation([
        make_issue(
          InvalidPlanStatus,
          "Complete or Partial",
          "\{format_status(plan.status)}",
          "Plan status \{format_status(plan.status)} does not represent a valid executable cutting plan.",
        ),
      ])
  }

  // 2. Independently compute usable (post-trim) region and trim loss.
  let usable = match compute_usable_rect(board, rules) {
    Some(r) => r
    None =>
      return fail_validation([
        make_issue(
          EmptyUsableArea,
          "positive usable area",
          "empty",
          "Usable area after four-side trim is non-positive.",
        ),
      ])
  }

  let raw_board_area = board_area(board)
  let usable_area = rect_area(usable)
  let trim_loss = raw_board_area - usable_area

  // 3. Independent replay state starting from root panel id = 0.
  let active_panels : Map[Int32, Rect] = Map([])
  let consumed_panels : Map[Int32, Bool] = Map([])
  let all_rects : Map[Int32, Rect] = Map([])
  let replayed_parents : Map[Int32, Int32?] = Map([])
  let replayed_cuts : Map[Int32, (Int32, Int32, Int32)] = Map([])

  active_panels[0] = usable
  all_rects[0] = usable
  replayed_parents[0] = None

  let mut current_stage = 0
  let mut stage1_dir : CutDirection? = None
  let mut total_kerf_loss = 0L

  // 4. Replay cuts strictly in execution order; stop on first fatal structural error.
  for idx = 0; idx < plan.cuts.length(); idx = idx + 1 {
    let cut = plan.cuts[idx]
    let expected_step = idx + 1

    if cut.step != expected_step {
      return fail_validation([
        make_issue(
          InvalidCutStepSequence,
          "step = \{expected_step}",
          "step = \{cut.step}",
          "Cut step numbering must be strictly contiguous starting from 1.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    if consumed_panels.contains(cut.parent_id) {
      return fail_validation([
        make_issue(
          ParentAlreadyConsumed,
          "unconsumed active panel",
          "panel \{cut.parent_id} already consumed",
          "Cut references a parent panel that was already consumed by an earlier cut.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    let parent_rect = match active_panels.get(cut.parent_id) {
      Some(r) => r
      None =>
        return fail_validation([
          make_issue(
            ParentNotFound,
            "existing active panel id",
            "panel \{cut.parent_id} not found",
            "Cut references a parent panel ID that does not exist.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ])
    }

    if cut.first_child_id < 0 ||
      cut.second_child_id < 0 ||
      cut.first_child_id == cut.second_child_id ||
      all_rects.contains(cut.first_child_id) ||
      all_rects.contains(cut.second_child_id) {
      return fail_validation([
        make_issue(
          DuplicateNodeId,
          "two distinct unused non-negative child IDs",
          "(\{cut.first_child_id}, \{cut.second_child_id})",
          "Cut produces duplicate, negative, or already-allocated child panel IDs.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    if cut.kerf != rules.kerf {
      return fail_validation([
        make_issue(
          KerfMismatch,
          "kerf = \{rules.kerf}",
          "kerf = \{cut.kerf}",
          "Cut kerf width does not match configured process rules.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    let parent_span = match cut.direction {
      Vertical => parent_rect.width
      Horizontal => parent_rect.height
    }

    if cut.position <= 0 || cut.position >= parent_span {
      return fail_validation([
        make_issue(
          InvalidCutPosition,
          "0 < position < \{parent_span}",
          "position = \{cut.position}",
          "Cut position is outside the parent panel span.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    let pos_plus_kerf = cut.position.to_int64() + cut.kerf.to_int64()
    if pos_plus_kerf >= parent_span.to_int64() {
      return fail_validation([
        make_issue(
          KerfExceedsSpan,
          "position + kerf < \{parent_span}",
          "\{cut.position} + \{cut.kerf} = \{pos_plus_kerf} >= \{parent_span}",
          "Cut position plus kerf consumes or exceeds the remaining parent span, leaving non-positive child size.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    // Stage ordering and alternating direction verification.
    if cut.stage <= 0 {
      return fail_validation([
        make_issue(
          InvalidStageNumber,
          "stage >= 1",
          "stage = \{cut.stage}",
          "Cut stage number must be positive.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }
    if cut.stage > rules.max_stages {
      return fail_validation([
        make_issue(
          StageLimitExceeded,
          "stage <= \{rules.max_stages}",
          "stage = \{cut.stage}",
          "Cut stage exceeds configured max_stages limit.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    if current_stage == 0 {
      if cut.stage != 1 {
        return fail_validation([
          make_issue(
            InvalidStageNumber,
            "first cut stage = 1",
            "stage = \{cut.stage}",
            "First cut in execution order must belong to stage 1.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ])
      }
      stage1_dir = Some(cut.direction)
      current_stage = 1
    } else {
      if cut.stage < current_stage {
        return fail_validation([
          make_issue(
            StageRegression,
            "stage >= \{current_stage}",
            "stage = \{cut.stage}",
            "Global cut stage regressed to an earlier stage.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ])
      }
      if cut.stage > current_stage + 1 {
        return fail_validation([
          make_issue(
            InvalidStageNumber,
            "stage in {\{current_stage}, \{current_stage + 1}}",
            "stage = \{cut.stage}",
            "Cut skipped an intermediate stage.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ])
      }
      let base_dir = match stage1_dir {
        Some(d) => d
        None => cut.direction
      }
      let expected_dir = if cut.stage % 2 == 1 {
        base_dir
      } else {
        base_dir.opposite()
      }
      if cut.direction != expected_dir {
        return fail_validation([
          make_issue(
            StageDirectionMismatch,
            "\{format_dir(expected_dir)} for stage \{cut.stage}",
            "\{format_dir(cut.direction)}",
            "Cut direction violates same-stage consistency or adjacent-stage alternation.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ])
      }
      current_stage = cut.stage
    }

    // Independently compute child rectangles and exact kerf area.
    let (child1_rect, child2_rect, step_kerf_area) = match cut.direction {
      Vertical => {
        let left : Rect = {
          x: parent_rect.x,
          y: parent_rect.y,
          width: cut.position,
          height: parent_rect.height,
        }
        let right : Rect = {
          x: parent_rect.x + cut.position + cut.kerf,
          y: parent_rect.y,
          width: parent_rect.width - cut.position - cut.kerf,
          height: parent_rect.height,
        }
        let k_area = cut.kerf.to_int64() * parent_rect.height.to_int64()
        (left, right, k_area)
      }
      Horizontal => {
        let top : Rect = {
          x: parent_rect.x,
          y: parent_rect.y,
          width: parent_rect.width,
          height: cut.position,
        }
        let bottom : Rect = {
          x: parent_rect.x,
          y: parent_rect.y + cut.position + cut.kerf,
          width: parent_rect.width,
          height: parent_rect.height - cut.position - cut.kerf,
        }
        let k_area = cut.kerf.to_int64() * parent_rect.width.to_int64()
        (top, bottom, k_area)
      }
    }

    if !rect_contains(parent_rect, child1_rect) ||
      !rect_contains(parent_rect, child2_rect) {
      return fail_validation([
        make_issue(
          OutOfBoundsRect,
          "children contained in \{format_rect(parent_rect)}",
          "c1=\{format_rect(child1_rect)}, c2=\{format_rect(child2_rect)}",
          "Replayed child rectangle falls outside its parent rectangle.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    if rects_overlap(child1_rect, child2_rect) {
      return fail_validation([
        make_issue(
          OverlapDetected,
          "disjoint child rectangles",
          "c1=\{format_rect(child1_rect)}, c2=\{format_rect(child2_rect)}",
          "Replayed child rectangles overlap.",
          step=Some(cut.step),
          parent_id=Some(cut.parent_id),
        ),
      ])
    }

    // Per-cut exact area conservation: parent = child1 + child2 + kerf.
    let parent_area = rect_area(parent_rect)
    let rhs_area = rect_area(child1_rect) +
      rect_area(child2_rect) +
      step_kerf_area
    if parent_area != rhs_area {
      return fail_validation(
        [
          make_issue(
            AreaConservationFailed,
            "\{parent_area} mm^2",
            "\{rhs_area} mm^2",
            "Per-cut area conservation failed.",
            step=Some(cut.step),
            parent_id=Some(cut.parent_id),
          ),
        ],
        area_err=parent_area - rhs_area,
      )
    }

    active_panels.remove(cut.parent_id)
    consumed_panels[cut.parent_id] = true
    active_panels[cut.first_child_id] = child1_rect
    active_panels[cut.second_child_id] = child2_rect
    all_rects[cut.first_child_id] = child1_rect
    all_rects[cut.second_child_id] = child2_rect
    replayed_parents[cut.first_child_id] = Some(cut.parent_id)
    replayed_parents[cut.second_child_id] = Some(cut.parent_id)
    replayed_cuts[cut.parent_id] = (
      cut.step,
      cut.first_child_id,
      cut.second_child_id,
    )
    total_kerf_loss = total_kerf_loss + step_kerf_area
  }

  // 5. Global active leaf geometric checks (bounds + pairwise non-overlap).
  let issues : Array[ValidationIssue] = []
  let active_list : Array[(Int32, Rect)] = []
  for id, r in active_panels {
    active_list.push((id, r))
    if !rect_contains(usable, r) {
      issues.push(
        make_issue(
          OutOfBoundsRect,
          "contained in usable \{format_rect(usable)}",
          "\{format_rect(r)}",
          "Active leaf panel lies outside usable board region.",
          node_id=Some(id),
        ),
      )
    }
  }
  for i = 0; i < active_list.length(); i = i + 1 {
    for j = i + 1; j < active_list.length(); j = j + 1 {
      let (id_a, rect_a) = active_list[i]
      let (id_b, rect_b) = active_list[j]
      if rects_overlap(rect_a, rect_b) {
        issues.push(
          make_issue(
            OverlapDetected,
            "non-overlapping leaves",
            "node \{id_a} \{format_rect(rect_a)} overlaps node \{id_b} \{format_rect(rect_b)}",
            "Active leaf panels overlap.",
            node_id=Some(id_a),
          ),
        )
      }
    }
  }

  // 6. Verify CutTree matches replayed panels and cut sequence 1-to-1.
  if plan.tree.root_id != 0 {
    issues.push(
      make_issue(
        TreeRootMismatch,
        "root_id = 0",
        "root_id = \{plan.tree.root_id}",
        "CutTree root_id must be 0.",
        node_id=Some(plan.tree.root_id),
      ),
    )
  }

  let tree_map : Map[Int32, CutNode] = Map([])
  for node in plan.tree.nodes {
    if tree_map.contains(node.id) {
      issues.push(
        make_issue(
          DuplicateNodeId,
          "unique tree node id",
          "node \{node.id}",
          "Duplicate node ID in CutTree.",
          node_id=Some(node.id),
        ),
      )
    } else {
      tree_map[node.id] = node
    }
  }

  for node in plan.tree.nodes {
    match all_rects.get(node.id) {
      None =>
        issues.push(
          make_issue(
            TreeOrphanNode,
            "node produced by cut replay",
            "orphan node \{node.id}",
            "CutTree contains a node that does not exist in the replayed cut sequence.",
            node_id=Some(node.id),
          ),
        )
      Some(exp_rect) => {
        if node.rect != exp_rect {
          issues.push(
            make_issue(
              TreeNodeMismatch,
              "rect = \{format_rect(exp_rect)}",
              "rect = \{format_rect(node.rect)}",
              "CutTree node rectangle does not match independently replayed geometry.",
              node_id=Some(node.id),
            ),
          )
        }
        let exp_parent = match replayed_parents.get(node.id) {
          Some(p) => p
          None => None
        }
        if node.parent_id != exp_parent {
          issues.push(
            make_issue(
              TreeNodeMismatch,
              "parent_id = \{format_opt_int(exp_parent)}",
              "parent_id = \{format_opt_int(node.parent_id)}",
              "CutTree node parent_id does not match replayed parent.",
              node_id=Some(node.id),
            ),
          )
        }
        match replayed_cuts.get(node.id) {
          Some((exp_step, exp_c1, exp_c2)) => {
            let kind_ok = match node.kind {
              Internal(s) => s == exp_step
              _ => false
            }
            if !kind_ok ||
              node.left_child_id != Some(exp_c1) ||
              node.right_child_id != Some(exp_c2) {
              issues.push(
                make_issue(
                  TreeCutMismatch,
                  "Internal(\{exp_step}) with children (\{exp_c1}, \{exp_c2})",
                  "kind=\{format_node_kind(node.kind)}, children=(\{format_opt_int(node.left_child_id)}, \{format_opt_int(node.right_child_id)})",
                  "CutTree internal node does not match replayed cut step or child IDs.",
                  step=Some(exp_step),
                  node_id=Some(node.id),
                ),
              )
            }
          }
          None =>
            match node.kind {
              Internal(_) =>
                issues.push(
                  make_issue(
                    TreeCutMismatch,
                    "FinishedPart or Remnant leaf",
                    "\{format_node_kind(node.kind)}",
                    "Unconsumed leaf node is marked as Internal in CutTree.",
                    node_id=Some(node.id),
                  ),
                )
              FinishedPart(_, _) | Remnant =>
                if node.left_child_id != None || node.right_child_id != None {
                  issues.push(
                    make_issue(
                      TreeCutMismatch,
                      "no children on leaf node",
                      "children=(\{format_opt_int(node.left_child_id)}, \{format_opt_int(node.right_child_id)})",
                      "Leaf node in CutTree must not reference child IDs.",
                      node_id=Some(node.id),
                    ),
                  )
                }
            }
        }
      }
    }
  }

  for id, _ in all_rects {
    if !tree_map.contains(id) {
      issues.push(
        make_issue(
          TreeMissingNode,
          "node \{id} present in CutTree",
          "missing",
          "Replayed panel node is missing from CutTree.",
          node_id=Some(id),
        ),
      )
    }
  }

  // 7. Verify finished parts against requested parts (IDs, uniqueness, dimensions, rotation).
  let req_map : Map[String, Part] = Map([])
  for p in parts {
    req_map[p.id] = p
  }

  let delivered : Map[String, Int32] = Map([])
  let mut parts_area_sum = 0L
  let mut remnant_area_sum = 0L
  let mut placed_part_count = 0
  let mut remnant_count = 0

  for id, replayed_rect in active_panels {
    match tree_map.get(id) {
      Some(node) =>
        match node.kind {
          FinishedPart(pid, rotated) => {
            placed_part_count = placed_part_count + 1
            parts_area_sum = parts_area_sum + rect_area(replayed_rect)
            match req_map.get(pid) {
              None =>
                issues.push(
                  make_issue(
                    UnknownPartId,
                    "requested part id",
                    pid,
                    "Finished part references an unknown part ID not in demand list.",
                    node_id=Some(id),
                    part_id=Some(pid),
                  ),
                )
              Some(req) => {
                if delivered.contains(pid) {
                  issues.push(
                    make_issue(
                      DuplicatePartDelivery,
                      "single delivery of part \{pid}",
                      "duplicate at node \{id}",
                      "Same requested part ID is delivered more than once.",
                      node_id=Some(id),
                      part_id=Some(pid),
                    ),
                  )
                } else {
                  delivered[pid] = id
                }
                if rotated && !req.allow_rotate {
                  issues.push(
                    make_issue(
                      IllegalRotation,
                      "rotated = false (allow_rotate = false)",
                      "rotated = true",
                      "Part was rotated 90 degrees despite rotation being forbidden.",
                      node_id=Some(id),
                      part_id=Some(pid),
                    ),
                  )
                }
                let (exp_w, exp_h) = if rotated {
                  (req.height, req.width)
                } else {
                  (req.width, req.height)
                }
                if replayed_rect.width != exp_w || replayed_rect.height != exp_h {
                  issues.push(
                    make_issue(
                      PartDimensionMismatch,
                      "\{exp_w}x\{exp_h} (rotated=\{rotated})",
                      "\{replayed_rect.width}x\{replayed_rect.height}",
                      "Replayed leaf dimensions do not match requested part dimensions.",
                      node_id=Some(id),
                      part_id=Some(pid),
                    ),
                  )
                }
              }
            }
          }
          Remnant => {
            remnant_count = remnant_count + 1
            remnant_area_sum = remnant_area_sum + rect_area(replayed_rect)
          }
          Internal(_) => ()
        }
      None => ()
    }
  }

  // Check missing parts vs plan.status and plan.unplaced_part_ids.
  let actual_missing : Map[String, Bool] = Map([])
  let mut missing_count = 0
  for p in parts {
    if !delivered.contains(p.id) {
      actual_missing[p.id] = true
      missing_count = missing_count + 1
    }
  }

  match plan.status {
    Complete => {
      if missing_count > 0 {
        for p in parts {
          if !delivered.contains(p.id) {
            issues.push(
              make_issue(
                MissingPart,
                "part \{p.id} delivered",
                "missing",
                "Plan claims Complete status but requested part is missing.",
                part_id=Some(p.id),
              ),
            )
          }
        }
      }
      if plan.unplaced_part_ids.length() > 0 {
        issues.push(
          make_issue(
            UnplacedListMismatch,
            "empty unplaced_part_ids for Complete plan",
            "\{format_strings(plan.unplaced_part_ids)}",
            "Complete plan must not list unplaced part IDs.",
          ),
        )
      }
    }
    Partial => {
      if placed_part_count == 0 {
        issues.push(
          make_issue(
            InvalidPlanStatus,
            "placed_part_count > 0 for Partial plan",
            "0",
            "Partial plan must deliver at least one requested part.",
          ),
        )
      }
      if missing_count == 0 {
        issues.push(
          make_issue(
            InvalidPlanStatus,
            "missing parts > 0 for Partial plan",
            "0",
            "Plan marked Partial but all requested parts were delivered.",
          ),
        )
      }
      let listed_unplaced : Map[String, Bool] = Map([])
      for uid in plan.unplaced_part_ids {
        if listed_unplaced.contains(uid) || !actual_missing.contains(uid) {
          issues.push(
            make_issue(
              UnplacedListMismatch,
              "exact set of missing part IDs",
              uid,
              "Unplaced part list contains a duplicate or already-placed/unknown part ID.",
              part_id=Some(uid),
            ),
          )
        } else {
          listed_unplaced[uid] = true
        }
      }
      for mid, _ in actual_missing {
        if !listed_unplaced.contains(mid) {
          issues.push(
            make_issue(
              UnplacedListMismatch,
              "missing part \{mid} listed in unplaced_part_ids",
              "omitted",
              "Unplaced part was silently omitted from unplaced_part_ids.",
              part_id=Some(mid),
            ),
          )
        }
      }
    }
    InvalidInput | NoPlanFound => ()
  }

  // 8. Global exact area conservation (strictly 0 mm^2 error) and stats verification.
  let accounted_area = trim_loss +
    parts_area_sum +
    total_kerf_loss +
    remnant_area_sum
  let area_balance_error = raw_board_area - accounted_area

  let recomputed : PlanStats = {
    board_area: raw_board_area,
    usable_area,
    trim_loss,
    parts_area: parts_area_sum,
    kerf_loss: total_kerf_loss,
    remnant_area: remnant_area_sum,
    cut_count: plan.cuts.length(),
    stages_used: current_stage,
    placed_part_count,
    remnant_count,
  }

  if area_balance_error != 0L {
    issues.push(
      make_issue(
        AreaConservationFailed,
        "board_area = \{raw_board_area} mm^2",
        "trim(\{trim_loss}) + parts(\{parts_area_sum}) + kerf(\{total_kerf_loss}) + remnant(\{remnant_area_sum}) = \{accounted_area} mm^2",
        "Global area conservation violated (non-zero residual).",
      ),
    )
  }

  if plan.stats != recomputed {
    issues.push(
      make_issue(
        StatsMismatch,
        "\{format_stats(recomputed)}",
        "\{format_stats(plan.stats)}",
        "Plan-declared statistics do not match independently recomputed values.",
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
