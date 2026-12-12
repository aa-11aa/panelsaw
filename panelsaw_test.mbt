///|
test "benchmark 1: single vertical cut with 3mm kerf (hand-crafted + planner)" {
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::simple(3, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 500, allow_rotate: false, },
    { id: "P2", width: 597, height: 500, allow_rotate: false, },
  ]

  // Hand-crafted plan verified independently without planner
  let hand_plan : @panelsaw.CutPlan = {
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
          kind: FinishedPart("P1", false),
          left_child_id: None,
          right_child_id: None,
        },
        {
          id: 2,
          parent_id: Some(0),
          rect: { x: 403, y: 0, width: 597, height: 500, },
          kind: FinishedPart("P2", false),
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
      parts_area: 498500L,
      kerf_loss: 1500L,
      remnant_area: 0L,
      cut_count: 1,
      stages_used: 1,
      placed_part_count: 2,
      remnant_count: 0,
    },
    input_issues: [],
  }
  let v_hand = @panelsaw.validate_plan(hand_plan, parts)
  assert_true(v_hand.is_valid)
  assert_eq(v_hand.area_balance_error, 0L)
  assert_eq(v_hand.recomputed_stats, Some(hand_plan.stats))

  // Planner run with VerticalFirst
  let (plan, v_plan) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v_plan.is_valid)
  assert_eq(v_plan.area_balance_error, 0L)
  assert_eq(plan.stats.board_area, 500000L)
  assert_eq(plan.stats.parts_area, 498500L)
  assert_eq(plan.stats.kerf_loss, 1500L)
  assert_eq(plan.stats.remnant_area, 0L)
  assert_eq(plan.stats.cut_count, 1)
}

///|
test "benchmark 2: four-side 10mm trim and 2-stage cutting (hand-crafted + planner)" {
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::uniform_trim(3, 10, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 200, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]

  // Hand-crafted exact benchmark tree
  let hand_plan : @panelsaw.CutPlan = {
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
  let v_hand = @panelsaw.validate_plan(hand_plan, parts)
  assert_true(v_hand.is_valid)
  assert_eq(v_hand.area_balance_error, 0L)
  assert_eq(v_hand.recomputed_stats, Some(hand_plan.stats))

  // Planner verification
  let (plan, v_plan) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v_plan.is_valid)
  assert_eq(v_plan.area_balance_error, 0L)
  assert_eq(plan.stats.trim_loss, 29600L)
  assert_eq(plan.stats.parts_area, 190800L)
  assert_eq(plan.stats.kerf_loss, 2640L)
  assert_eq(plan.stats.remnant_area, 276960L)
  assert_eq(plan.stats.stages_used, 2)
  assert_eq(plan.stats.cut_count, 2)
}

///|
test "normal: zero kerf and unequal four-side trim" {
  let board : @panelsaw.Board = { width: 1020, height: 530, }
  let rules : @panelsaw.CutRules = {
    kerf: 0,
    trim_left: 5,
    trim_right: 15,
    trim_top: 10,
    trim_bottom: 20,
    max_stages: 2,
  }
  // Usable: 1000 x 500, trim_loss = 1020*530 - 500000 = 540600 - 500000 = 40600
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 500, height: 250, allow_rotate: false, },
    { id: "P2", width: 500, height: 250, allow_rotate: false, },
    { id: "P3", width: 500, height: 500, allow_rotate: false, },
  ]
  let (plan, v) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v.is_valid)
  assert_eq(v.area_balance_error, 0L)
  assert_eq(plan.stats.trim_loss, 40600L)
  assert_eq(plan.stats.kerf_loss, 0L)
  assert_eq(plan.stats.parts_area, 500000L)
  assert_eq(plan.stats.remnant_area, 0L)
}

///|
test "normal: exact board match with zero cuts" {
  let board : @panelsaw.Board = { width: 800, height: 600, }
  let rules = @panelsaw.CutRules::simple(4, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "FULL", width: 800, height: 600, allow_rotate: false, },
  ]
  let (plan, v) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v.is_valid)
  assert_eq(plan.stats.cut_count, 0)
  assert_eq(plan.stats.stages_used, 0)
  assert_eq(plan.stats.kerf_loss, 0L)
  assert_eq(plan.stats.remnant_area, 0L)
  assert_eq(plan.stats.parts_area, 480000L)
}

///|
test "normal: rotation allowed vs rotation forbidden" {
  let board : @panelsaw.Board = { width: 500, height: 1000, }
  let rules = @panelsaw.CutRules::simple(3, 2)
  let rot_ok : Array[@panelsaw.Part] = [
    { id: "R1", width: 900, height: 400, allow_rotate: true, },
  ]
  let (plan_ok, v_ok) = @panelsaw.plan_and_validate(
    board,
    rules,
    rot_ok,
    VerticalFirst,
  )
  assert_eq(plan_ok.status, Complete)
  assert_true(v_ok.is_valid)
  let finished = plan_ok.tree.finished_part_nodes()
  assert_eq(finished.length(), 1)
  assert_eq(finished[0].kind, FinishedPart("R1", true))

  let rot_no : Array[@panelsaw.Part] = [
    { id: "R1", width: 900, height: 400, allow_rotate: false, },
  ]
  let plan_no = @panelsaw.plan_vertical_first(board, rules, rot_no)
  assert_eq(plan_no.status, NoPlanFound)
  assert_eq(plan_no.unplaced_part_ids, ["R1"])
}

///|
test "normal: multiple identical-dimension parts with distinct IDs" {
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let rules = @panelsaw.CutRules::simple(2, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "DUP-1", width: 300, height: 250, allow_rotate: false, },
    { id: "DUP-2", width: 300, height: 250, allow_rotate: false, },
    { id: "DUP-3", width: 300, height: 250, allow_rotate: false, },
    { id: "DUP-4", width: 300, height: 250, allow_rotate: false, },
  ]
  let (plan, v) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v.is_valid)
  assert_eq(plan.stats.placed_part_count, 4)
}

///|
test "strategies: both executable on same input and produce different results on asymmetric input" {
  // Case 1: Both strategies complete cleanly
  let board1 : @panelsaw.Board = { width: 1000, height: 800, }
  let rules1 = @panelsaw.CutRules::simple(3, 2)
  let parts1 : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 300, allow_rotate: false, },
  ]
  let (p_v1, v_v1) = @panelsaw.plan_and_validate(
    board1,
    rules1,
    parts1,
    VerticalFirst,
  )
  let (p_h1, v_h1) = @panelsaw.plan_and_validate(
    board1,
    rules1,
    parts1,
    HorizontalFirst,
  )
  assert_eq(p_v1.status, Complete)
  assert_eq(p_h1.status, Complete)
  assert_true(v_v1.is_valid)
  assert_true(v_h1.is_valid)

  // Case 2: Different completion counts between VerticalFirst and HorizontalFirst in 2-stage mode
  // Board 1000x600, kerf 3, max_stages 2.
  // Parts: 600x300, 390x300, 390x290 (same height 300 for first two -> HorizontalFirst puts both in one 300-high strip;
  // VerticalFirst puts 600x300 in a 600-wide strip and 390x300 + 390x290 in a 390-wide strip!)
  // Now pick parts that VerticalFirst completes but HorizontalFirst only partially completes:
  // Board 1000x500, kerf 3, max_stages 2, no rotation:
  // P1: 500x240, P2: 500x240, P3: 490x240, P4: 490x240
  // VerticalFirst: strip1 w=500 (P1+P2: 240+3+240=483<=500), strip2 w=490 (500+3+490=993<=1000, P3+P4). Complete! (4 parts)
  // HorizontalFirst: strip1 h=240 (P1+P3: 500+3+490=993<=1000), strip2 h=240 (P2+P4). Both complete, let's test cut/completion difference!
  // Better: Board 1000x500, kerf 3, max_stages 2, no rotation:
  // P1: 400x240, P2: 400x250, P3: 590x490
  // VerticalFirst: strip1 w=590 (P3 h=490), strip2 w=400 (590+3+400=993<=1000, P1 h=240 + P2 h=250: 240+3+250=493<=500) -> Complete (3 parts)!
  // HorizontalFirst: strip1 h=490 (P3 w=590, remaining_w=407; P1 w=400 has h=240 != 490 -> cannot fit in 2-stage!), remaining_h = 7 -> cannot open new strip -> Partial (only 1 part)!
  let board2 : @panelsaw.Board = { width: 1000, height: 500, }
  let rules2 = @panelsaw.CutRules::simple(3, 2)
  let parts2 : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 240, allow_rotate: false, },
    { id: "B", width: 400, height: 250, allow_rotate: false, },
    { id: "C", width: 590, height: 490, allow_rotate: false, },
  ]
  let (plan_a, val_a) = @panelsaw.plan_and_validate(
    board2,
    rules2,
    parts2,
    VerticalFirst,
  )
  let (plan_b, val_b) = @panelsaw.plan_and_validate(
    board2,
    rules2,
    parts2,
    HorizontalFirst,
  )
  assert_eq(plan_a.status, Complete)
  assert_eq(plan_a.stats.placed_part_count, 3)
  assert_true(val_a.is_valid)
  assert_eq(plan_b.status, Partial)
  assert_eq(plan_b.stats.placed_part_count, 1)
  assert_eq(plan_b.unplaced_part_ids.length(), 2)
  assert_true(val_b.is_valid)
}

///|
test "planner 3-stage positive case: requires Stage 3 trim to complete all parts" {
  // Board 1000x600, kerf 3, no rotation.
  // P1: 600x300, P2: 400x290, P3: 390x590
  // Under VerticalFirst:
  //   Sorted by width desc: P1(600x300), P2(400x290), P3(390x590).
  //   - P1 opens strip1 width=600 (rem_w = 1000 - 600 - 3 = 397, strip1 rem_h = 600 - 300 - 3 = 297).
  //   - In 2-stage: P2(400x290) cannot fit in strip1 (400 != 600) AND cannot open new strip (400 > 397)!
  //     So 2-stage only places P1 and P3 -> Partial (2/3 parts).
  //   - In 3-stage: P2(400x290) fits inside strip1 (400 + 3 < 600, 290 + 3 < 297) via a Stage 3 Vertical trim!
  //     P3(390x590) opens strip2 (390 + 3 < 397).
  //     Result: Complete (3/3 parts) with stages_used == 3!
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 600, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]

  let (plan2, val2) = @panelsaw.plan_and_validate(
    board,
    @panelsaw.CutRules::simple(3, 2),
    parts,
    VerticalFirst,
  )
  assert_eq(plan2.status, Partial)
  assert_eq(plan2.unplaced_part_ids, ["P2"])
  assert_true(val2.is_valid)
  assert_true(plan2.stats.stages_used <= 2)

  let (plan3, val3) = @panelsaw.plan_and_validate(
    board,
    @panelsaw.CutRules::simple(3, 3),
    parts,
    VerticalFirst,
  )
  assert_eq(plan3.status, Complete)
  assert_eq(plan3.unplaced_part_ids.length(), 0)
  assert_eq(plan3.stats.stages_used, 3)
  assert_true(val3.is_valid)
  assert_eq(val3.area_balance_error, 0L)
}

///|
test "determinism: identical inputs produce identical plans" {
  let board : @panelsaw.Board = { width: 1200, height: 800, }
  let rules = @panelsaw.CutRules::uniform_trim(3, 5, 3)
  let parts : Array[@panelsaw.Part] = [
    { id: "X1", width: 500, height: 300, allow_rotate: true, },
    { id: "X2", width: 450, height: 350, allow_rotate: false, },
    { id: "X3", width: 300, height: 200, allow_rotate: true, },
    { id: "X4", width: 250, height: 400, allow_rotate: true, },
  ]
  let p1 = @panelsaw.plan_vertical_first(board, rules, parts)
  let p2 = @panelsaw.plan_vertical_first(board, rules, parts)
  assert_eq(p1, p2)
  let h1 = @panelsaw.plan_horizontal_first(board, rules, parts)
  let h2 = @panelsaw.plan_horizontal_first(board, rules, parts)
  assert_eq(h1, h2)
}

///|
test "integer overflow safety: large dimensions use Int64 promotion and reject over-limit inputs" {
  // 50_000 * 50_000 = 2_500_000_000 > Int32::max (2_147_483_647)
  let big_board : @panelsaw.Board = { width: 50_000, height: 50_000, }
  assert_eq(@panelsaw.board_area(big_board), 2_500_000_000L)
  let rules = @panelsaw.CutRules::simple(5, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "BIG", width: 30_000, height: 40_000, allow_rotate: false, },
  ]
  let (plan, v) = @panelsaw.plan_and_validate(
    big_board,
    rules,
    parts,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(v.is_valid)
  assert_eq(v.area_balance_error, 0L)
  assert_eq(plan.stats.board_area, 2_500_000_000L)
  assert_eq(plan.stats.parts_area, 1_200_000_000L)

  // Exceeding MAX_DIMENSION must be rejected cleanly without panic
  let too_big : @panelsaw.Board = {
    width: @panelsaw.MAX_DIMENSION + 1,
    height: 1000,
  }
  let bad = @panelsaw.plan_vertical_first(too_big, rules, parts)
  assert_eq(bad.status, InvalidInput)
  assert_eq(bad.input_issues[0].code, DimensionOverflow)
}
