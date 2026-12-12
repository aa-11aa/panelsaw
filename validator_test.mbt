///|
/// Helper: build a valid base 2-stage plan (Benchmark 2) for single-field tampering tests.
fn make_valid_base_plan() -> (@panelsaw.CutPlan, Array[@panelsaw.Part]) {
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::uniform_trim(3, 10, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 200, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let plan : @panelsaw.CutPlan = {
    board,
    rules,
    strategy: VerticalFirst,
    status: Complete,
    cuts: [
      {
        step: 1,
        parent_id: 0,
        direction: Vertical,
        position: 400,
        kerf: 3,
        first_child_id: 1,
        second_child_id: 2,
        stage: 1,
      },
      {
        step: 2,
        parent_id: 1,
        direction: Horizontal,
        position: 200,
        kerf: 3,
        first_child_id: 3,
        second_child_id: 4,
        stage: 2,
      },
    ],
    tree: {
      root_id: 0,
      nodes: [
        {
          id: 0,
          parent_id: None,
          rect: { x: 10, y: 10, width: 980, height: 480, },
          kind: Internal(1),
          left_child_id: Some(1),
          right_child_id: Some(2),
        },
        {
          id: 1,
          parent_id: Some(0),
          rect: { x: 10, y: 10, width: 400, height: 480, },
          kind: Internal(2),
          left_child_id: Some(3),
          right_child_id: Some(4),
        },
        {
          id: 2,
          parent_id: Some(0),
          rect: { x: 413, y: 10, width: 577, height: 480, },
          kind: Remnant,
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 3,
          parent_id: Some(1),
          rect: { x: 10, y: 10, width: 400, height: 200, },
          kind: FinishedPart("A", false),
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 4,
          parent_id: Some(1),
          rect: { x: 10, y: 213, width: 400, height: 277, },
          kind: FinishedPart("B", false),
          left_child_id: None,
          right_child_id: None,
        },
      ],
    },
    unplaced_part_ids: [],
    stats: {
      board_area: 500000L,
      usable_area: 470400L,
      trim_loss: 29600L,
      parts_area: 190800L,
      kerf_loss: 2640L,
      remnant_area: 276960L,
      cut_count: 2,
      stages_used: 2,
      placed_part_count: 2,
      remnant_count: 1,
    },
    input_issues: [],
  }
  (plan, parts)
}

///|
test "illegal inputs: non-positive dimensions, negative kerf, empty usable area, invalid stages" {
  let valid_parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 100, height: 100, allow_rotate: false, },
  ]
  let p_zero = @panelsaw.plan_vertical_first(
    { width: 0, height: 500, },
    @panelsaw.CutRules::simple(3, 2),
    valid_parts,
  )
  assert_eq(p_zero.status, InvalidInput)
  assert_eq(p_zero.input_issues[0].code, InvalidBoardDimension)

  let p_neg_kerf = @panelsaw.plan_vertical_first(
    { width: 500, height: 500, },
    @panelsaw.CutRules::simple(-1, 2),
    valid_parts,
  )
  assert_eq(p_neg_kerf.status, InvalidInput)
  assert_eq(p_neg_kerf.input_issues[0].code, InvalidKerf)

  let p_empty_usable = @panelsaw.plan_vertical_first(
    { width: 100, height: 100, },
    @panelsaw.CutRules::uniform_trim(0, 50, 2),
    valid_parts,
  )
  assert_eq(p_empty_usable.status, InvalidInput)
  assert_eq(p_empty_usable.input_issues[0].code, EmptyUsableArea)

  let p_bad_stages = @panelsaw.plan_vertical_first(
    { width: 500, height: 500, },
    @panelsaw.CutRules::simple(3, 4),
    valid_parts,
  )
  assert_eq(p_bad_stages.status, InvalidInput)
  assert_eq(p_bad_stages.input_issues[0].code, InvalidMaxStages)

  let p_dup_id = @panelsaw.plan_vertical_first(
    { width: 500, height: 500, },
    @panelsaw.CutRules::simple(3, 2),
    [
      { id: "SAME", width: 100, height: 100, allow_rotate: false, },
      { id: "SAME", width: 200, height: 100, allow_rotate: false, },
    ],
  )
  assert_eq(p_dup_id.status, InvalidInput)
  assert_eq(p_dup_id.input_issues[0].code, DuplicatePartId)
}

///|
test "counterexample: invalid cut position and kerf squeezing remaining width" {
  let (base, parts) = make_valid_base_plan()

  // Invalid cut position (position = 0)
  let bad_pos : @panelsaw.CutPlan = {
    ..base,
    cuts: [{ ..base.cuts[0], position: 0, }, base.cuts[1]],
  }
  let r_pos = @panelsaw.validate_plan(bad_pos, parts)
  assert_false(r_pos.is_valid)
  assert_eq(r_pos.issues[0].code, InvalidCutPosition)
  assert_eq(r_pos.issues[0].step, Some(1))

  // Kerf exceeds remaining span (usable width 980, position 978, kerf 3 -> 981 >= 980)
  let bad_kerf_span : @panelsaw.CutPlan = {
    ..base,
    cuts: [{ ..base.cuts[0], position: 978, }, base.cuts[1]],
  }
  let r_ks = @panelsaw.validate_plan(bad_kerf_span, parts)
  assert_false(r_ks.is_valid)
  assert_eq(r_ks.issues[0].code, KerfExceedsSpan)
  assert_eq(r_ks.issues[0].step, Some(1))
}

///|
test "counterexample: consumed parent, non-existent parent, duplicate child ID" {
  let (base, parts) = make_valid_base_plan()

  // Re-cutting already consumed parent 0 at step 2
  let consumed : @panelsaw.CutPlan = {
    ..base,
    cuts: [base.cuts[0], { ..base.cuts[1], parent_id: 0, }],
  }
  let r_cons = @panelsaw.validate_plan(consumed, parts)
  assert_false(r_cons.is_valid)
  assert_eq(r_cons.issues[0].code, ParentAlreadyConsumed)
  assert_eq(r_cons.issues[0].step, Some(2))

  // Referencing non-existent parent 99
  let missing_parent : @panelsaw.CutPlan = {
    ..base,
    cuts: [base.cuts[0], { ..base.cuts[1], parent_id: 99, }],
  }
  let r_mp = @panelsaw.validate_plan(missing_parent, parts)
  assert_false(r_mp.is_valid)
  assert_eq(r_mp.issues[0].code, ParentNotFound)
  assert_eq(r_mp.issues[0].step, Some(2))

  // Duplicate child ID (reusing node 1 as child of step 2)
  let dup_child : @panelsaw.CutPlan = {
    ..base,
    cuts: [
      base.cuts[0],
      { ..base.cuts[1], first_child_id: 1, second_child_id: 4, },
    ],
  }
  let r_dc = @panelsaw.validate_plan(dup_child, parts)
  assert_false(r_dc.is_valid)
  assert_eq(r_dc.issues[0].code, DuplicateNodeId)
  assert_eq(r_dc.issues[0].step, Some(2))
}

///|
test "counterexample: forged child rect, forged part dimensions, illegal rotation, duplicate delivery" {
  let (base, parts) = make_valid_base_plan()

  // Forged child rect coordinate (shift node 2 x from 413 to 410)
  let nodes_forged = base.tree.nodes.copy()
  nodes_forged[2] = {
    ..nodes_forged[2],
    rect: { x: 410, y: 10, width: 577, height: 480, },
  }
  let r_rect = @panelsaw.validate_plan(
    { ..base, tree: { ..base.tree, nodes: nodes_forged, }, },
    parts,
  )
  assert_false(r_rect.is_valid)
  assert_eq(r_rect.issues[0].code, TreeNodeMismatch)
  assert_eq(r_rect.issues[0].node_id, Some(2))

  // Forged finished part dimensions (request A as 400x201 while replayed leaf is 400x200)
  let parts_diff : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 201, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let r_dim = @panelsaw.validate_plan(base, parts_diff)
  assert_false(r_dim.is_valid)
  assert_eq(r_dim.issues[0].code, PartDimensionMismatch)
  assert_eq(r_dim.issues[0].part_id, Some("A"))

  // Illegal rotation (mark node 3 as rotated=true when allow_rotate=false)
  let nodes_rot = base.tree.nodes.copy()
  nodes_rot[3] = { ..nodes_rot[3], kind: FinishedPart("A", true), }
  let parts_rot_check : Array[@panelsaw.Part] = [
    { id: "A", width: 200, height: 400, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let r_rot = @panelsaw.validate_plan(
    { ..base, tree: { ..base.tree, nodes: nodes_rot, }, },
    parts_rot_check,
  )
  assert_false(r_rot.is_valid)
  assert_eq(r_rot.issues[0].code, IllegalRotation)
  assert_eq(r_rot.issues[0].part_id, Some("A"))

  // Duplicate delivery of part A (node 3 and node 4 both claim FinishedPart("A", false))
  let nodes_dup_del = base.tree.nodes.copy()
  nodes_dup_del[4] = { ..nodes_dup_del[4], kind: FinishedPart("A", false), }
  let r_dup = @panelsaw.validate_plan(
    { ..base, tree: { ..base.tree, nodes: nodes_dup_del, }, },
    parts,
  )
  assert_false(r_dup.is_valid)
  let mut has_dup = false
  for iss in r_dup.issues {
    if iss.code == DuplicatePartDelivery {
      has_dup = true
    }
  }
  assert_true(has_dup)
}

///|
test "counterexample: stage 3 in 2-stage mode, stage 4 in 3-stage mode, stage regression" {
  let (base, parts) = make_valid_base_plan()

  // Stage 3 cut in 2-stage mode
  let stage3_in_2 : @panelsaw.CutPlan = {
    ..base,
    cuts: [
      base.cuts[0],
      base.cuts[1],
      {
        step: 3,
        parent_id: 3,
        direction: Vertical,
        position: 200,
        kerf: 3,
        first_child_id: 5,
        second_child_id: 6,
        stage: 3,
      },
    ],
  }
  let r_s3 = @panelsaw.validate_plan(stage3_in_2, parts)
  assert_false(r_s3.is_valid)
  assert_eq(r_s3.issues[0].code, StageLimitExceeded)
  assert_eq(r_s3.issues[0].step, Some(3))

  // Stage 4 cut in 3-stage mode
  let stage4_in_3 : @panelsaw.CutPlan = {
    ..base,
    rules: { ..base.rules, max_stages: 3, },
    cuts: [
      base.cuts[0],
      base.cuts[1],
      {
        step: 3,
        parent_id: 3,
        direction: Vertical,
        position: 200,
        kerf: 3,
        first_child_id: 5,
        second_child_id: 6,
        stage: 3,
      },
      {
        step: 4,
        parent_id: 5,
        direction: Horizontal,
        position: 100,
        kerf: 3,
        first_child_id: 7,
        second_child_id: 8,
        stage: 4,
      },
    ],
  }
  let r_s4 = @panelsaw.validate_plan(stage4_in_3, parts)
  assert_false(r_s4.is_valid)
  assert_eq(r_s4.issues[0].code, StageLimitExceeded)
  assert_eq(r_s4.issues[0].step, Some(4))

  // Stage regression (stage 2 followed by stage 1)
  let regress : @panelsaw.CutPlan = {
    ..base,
    cuts: [
      base.cuts[0],
      base.cuts[1],
      {
        step: 3,
        parent_id: 2,
        direction: Vertical,
        position: 200,
        kerf: 3,
        first_child_id: 5,
        second_child_id: 6,
        stage: 1,
      },
    ],
  }
  let r_reg = @panelsaw.validate_plan(regress, parts)
  assert_false(r_reg.is_valid)
  assert_eq(r_reg.issues[0].code, StageRegression)
  assert_eq(r_reg.issues[0].step, Some(3))
}

///|
test "counterexample: forged stats and tree-vs-cut-sequence inconsistency" {
  let (base, parts) = make_valid_base_plan()

  // Single-field tampering: forge kerf_loss by 1 mm^2
  let forged_stats : @panelsaw.CutPlan = {
    ..base,
    stats: { ..base.stats, kerf_loss: base.stats.kerf_loss - 1L, },
  }
  let r_stats = @panelsaw.validate_plan(forged_stats, parts)
  assert_false(r_stats.is_valid)
  assert_eq(r_stats.issues[0].code, StatsMismatch)

  // Tree inconsistent with cut sequence (orphan node 99 in CutTree)
  let nodes_orphan = base.tree.nodes.copy()
  nodes_orphan.push({
    id: 99,
    parent_id: Some(2),
    rect: { x: 413, y: 10, width: 100, height: 100, },
    kind: Remnant,
    left_child_id: None,
    right_child_id: None,
  })
  let r_orphan = @panelsaw.validate_plan(
    { ..base, tree: { ..base.tree, nodes: nodes_orphan, }, },
    parts,
  )
  assert_false(r_orphan.is_valid)
  assert_eq(r_orphan.issues[0].code, TreeOrphanNode)
  assert_eq(r_orphan.issues[0].node_id, Some(99))
}

///|
test "independence: non-overlapping geometric layout with unexecutable cut sequence" {
  // Four non-overlapping parts fit geometrically inside 1000x500 (kerf=0):
  //   P1: (0,0, 400x200), P2: (0,200, 400x300),
  //   P3: (400,0, 600x250), P4: (400,250, 600x250).
  // Suppose a buggy plan claims:
  //   Step 1 [Stage 1, Vertical]: split root 0 at x=400 -> (1, 2)
  //   Step 2 [Stage 2, Horizontal]: split left 1 at y=200 -> (3, 4)
  //   Step 3 [Stage 2, Vertical]: mistakenly tries a Vertical cut in Stage 2 on right 2!
  // Final rectangles would be completely non-overlapping, yet Step 3 violates
  // same-stage direction consistency and is pinpointed at step=3.
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::simple(0, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 200, allow_rotate: false, },
    { id: "P2", width: 400, height: 300, allow_rotate: false, },
    { id: "P3", width: 300, height: 500, allow_rotate: false, },
    { id: "P4", width: 300, height: 500, allow_rotate: false, },
  ]
  let bad_seq : @panelsaw.CutPlan = {
    board,
    rules,
    strategy: VerticalFirst,
    status: Complete,
    cuts: [
      {
        step: 1,
        parent_id: 0,
        direction: Vertical,
        position: 400,
        kerf: 0,
        first_child_id: 1,
        second_child_id: 2,
        stage: 1,
      },
      {
        step: 2,
        parent_id: 1,
        direction: Horizontal,
        position: 200,
        kerf: 0,
        first_child_id: 3,
        second_child_id: 4,
        stage: 2,
      },
      {
        step: 3,
        parent_id: 2,
        direction: Vertical,
        position: 300,
        kerf: 0,
        first_child_id: 5,
        second_child_id: 6,
        stage: 2,
      },
    ],
    tree: {
      root_id: 0,
      nodes: [
        {
          id: 0,
          parent_id: None,
          rect: { x: 0, y: 0, width: 1000, height: 500, },
          kind: Internal(1),
          left_child_id: Some(1),
          right_child_id: Some(2),
        },
        {
          id: 1,
          parent_id: Some(0),
          rect: { x: 0, y: 0, width: 400, height: 500, },
          kind: Internal(2),
          left_child_id: Some(3),
          right_child_id: Some(4),
        },
        {
          id: 2,
          parent_id: Some(0),
          rect: { x: 400, y: 0, width: 600, height: 500, },
          kind: Internal(3),
          left_child_id: Some(5),
          right_child_id: Some(6),
        },
        {
          id: 3,
          parent_id: Some(1),
          rect: { x: 0, y: 0, width: 400, height: 200, },
          kind: FinishedPart("P1", false),
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 4,
          parent_id: Some(1),
          rect: { x: 0, y: 200, width: 400, height: 300, },
          kind: FinishedPart("P2", false),
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 5,
          parent_id: Some(2),
          rect: { x: 400, y: 0, width: 300, height: 500, },
          kind: FinishedPart("P3", false),
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 6,
          parent_id: Some(2),
          rect: { x: 700, y: 0, width: 300, height: 500, },
          kind: FinishedPart("P4", false),
          left_child_id: None,
          right_child_id: None,
        },
      ],
    },
    unplaced_part_ids: [],
    stats: {
      board_area: 500000L,
      usable_area: 500000L,
      trim_loss: 0L,
      parts_area: 500000L,
      kerf_loss: 0L,
      remnant_area: 0L,
      cut_count: 3,
      stages_used: 2,
      placed_part_count: 4,
      remnant_count: 0,
    },
    input_issues: [],
  }
  let res = @panelsaw.validate_plan(bad_seq, parts)
  assert_false(res.is_valid)
  assert_eq(res.issues[0].code, StageDirectionMismatch)
  assert_eq(res.issues[0].step, Some(3))
  assert_eq(res.issues[0].parent_id, Some(2))
}
