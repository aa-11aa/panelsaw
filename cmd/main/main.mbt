///|
priv struct DemoRng {
  mut state : Int64
}

///|
fn DemoRng::next_int(self : DemoRng, bound : Int32) -> Int32 {
  self.state = (self.state * 6364136223846793005L + 1442695040888963407L) &
    0x7FFF_FFFF_FFFF_FFFFL
  let v = ((self.state >> 16) % bound.to_int64()).to_int()
  if v < 0 {
    -v
  } else {
    v
  }
}

///|
fn print_validation(label : String, res : @panelsaw.ValidationResult) -> Unit {
  println(
    "[\{label}] valid=\{res.is_valid}, area_balance_error=\{res.area_balance_error} mm^2, issues=\{res.issues.length()}",
  )
  for iss in res.issues {
    println(
      "  issue: code=\{@debug.to_string(iss.code)} step=\{@panelsaw.format_opt_int(iss.step)} parent=\{@panelsaw.format_opt_int(iss.parent_id)} node=\{@panelsaw.format_opt_int(iss.node_id)} expected=[\{iss.expected}] actual=[\{iss.actual}] msg=\{iss.message}",
    )
  }
}

///|
fn main {
  println("=== PanelSaw Phase 1 Minimal Runnable Example ===")
  println("")

  // 1. Benchmark Case 1: Single vertical cut with 3mm kerf
  println("--- Case 1: Single Kerf Cut Benchmark ---")
  let b1 : @panelsaw.Board = { width: 1000, height: 500, }
  let r1 = @panelsaw.CutRules::simple(3, 2)
  let p1 : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 500, allow_rotate: false, },
    { id: "P2", width: 597, height: 500, allow_rotate: false, },
  ]
  let (plan1, val1) = @panelsaw.plan_and_validate(b1, r1, p1, VerticalFirst)
  println(@panelsaw.format_plan_summary(plan1))
  print_validation("Case 1 Replay", val1)
  println("")

  // 2. Benchmark Case 2: Four-side 10mm trim + 2-stage cutting
  println("--- Case 2: Four-Side Trim + 2-Stage Benchmark ---")
  let b2 : @panelsaw.Board = { width: 1000, height: 500, }
  let r2 = @panelsaw.CutRules::uniform_trim(3, 10, 2)
  let p2 : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 200, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let (plan2, val2) = @panelsaw.plan_and_validate(b2, r2, p2, VerticalFirst)
  println(@panelsaw.format_plan_summary(plan2))
  print_validation("Case 2 Replay", val2)
  println("")

  // 3. 3-Stage actual planning case
  println("--- Case 3: 3-Stage Staged Planning Positive Case ---")
  let b3 : @panelsaw.Board = { width: 1000, height: 600, }
  let p3 : Array[@panelsaw.Part] = [
    { id: "P1", width: 600, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]
  let (plan3_2s, val3_2s) = @panelsaw.plan_and_validate(
    b3,
    @panelsaw.CutRules::simple(3, 2),
    p3,
    VerticalFirst,
  )
  println("[2-stage attempt]")
  println(@panelsaw.format_plan_summary(plan3_2s))
  print_validation("Case 3 (2-stage) Replay", val3_2s)

  let (plan3_3s, val3_3s) = @panelsaw.plan_and_validate(
    b3,
    @panelsaw.CutRules::simple(3, 3),
    p3,
    VerticalFirst,
  )
  println("[3-stage attempt]")
  println(@panelsaw.format_plan_summary(plan3_3s))
  print_validation("Case 3 (3-stage) Replay", val3_3s)
  println("")

  // 4. Counterexample: Non-overlapping layout with unexecutable cut sequence
  println(
    "--- Case 4: Non-Overlapping Layout with Unexecutable Cut Sequence ---",
  )
  let b4 : @panelsaw.Board = { width: 1000, height: 500, }
  let r4 = @panelsaw.CutRules::simple(0, 2)
  let p4 : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 200, allow_rotate: false, },
    { id: "P2", width: 400, height: 300, allow_rotate: false, },
    { id: "P3", width: 300, height: 500, allow_rotate: false, },
    { id: "P4", width: 300, height: 500, allow_rotate: false, },
  ]
  let bad_plan : @panelsaw.CutPlan = {
    board: b4,
    rules: r4,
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
  let val4 = @panelsaw.validate_plan_against(b4, r4, p4, bad_plan)
  print_validation("Case 4 Counterexample Replay", val4)
  println("")

  // 4b. External order mismatch counterexample (internally valid plan violates external order)
  println("--- Case 4b: External Order Mismatch (validate_plan_against) ---")
  let ext_board : @panelsaw.Board = { width: 1000, height: 500, }
  let ext_rules = @panelsaw.CutRules::uniform_trim(3, 10, 2)
  let ext_parts : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 200, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let cheated_plan = @panelsaw.plan_vertical_first(
    { width: 1100, height: 600, },
    @panelsaw.CutRules::simple(0, 3),
    ext_parts,
  )
  let val_internal = @panelsaw.validate_plan(cheated_plan, ext_parts)
  let val_external = @panelsaw.validate_plan_against(
    ext_board, ext_rules, ext_parts, cheated_plan,
  )
  print_validation("Case 4b Internal Self-Check", val_internal)
  print_validation("Case 4b External Order Check", val_external)
  println("")

  // 5. Batch summary (120 distinct valid inputs x 2 strategies = 240 runs)
  println(
    "--- Batch Verification Summary (120 inputs x 2 strategies = 240 runs) ---",
  )
  let rng : DemoRng = { state: 20261201L, }
  let mut complete_cnt = 0
  let mut partial_cnt = 0
  let mut no_plan_cnt = 0
  let mut validated_cnt = 0
  let mut failed_cnt = 0
  let mut stage3_cnt = 0
  let strategies : Array[@panelsaw.PlanStrategy] = [
    VerticalFirst,
    HorizontalFirst,
  ]
  for case_idx = 0; case_idx < 120; case_idx = case_idx + 1 {
    let bw = 800 + rng.next_int(1600)
    let bh = 600 + rng.next_int(1200)
    let kerf = match case_idx % 4 {
      0 => 0
      1 => 3
      2 => 4
      _ => 5
    }
    let trim_l = if case_idx % 3 == 0 { 0 } else { 5 + rng.next_int(15) }
    let trim_r = if case_idx % 3 == 0 { 0 } else { 5 + rng.next_int(15) }
    let trim_t = if case_idx % 3 == 0 { 0 } else { 5 + rng.next_int(15) }
    let trim_b = if case_idx % 3 == 0 { 0 } else { 5 + rng.next_int(15) }
    let max_stages = if case_idx % 2 == 0 { 2 } else { 3 }
    let board : @panelsaw.Board = { width: bw, height: bh, }
    let rules : @panelsaw.CutRules = {
      kerf,
      trim_left: trim_l,
      trim_right: trim_r,
      trim_top: trim_t,
      trim_bottom: trim_b,
      max_stages,
    }
    let parts : Array[@panelsaw.Part] = []
    if case_idx < 10 {
      parts.push({
        id: "OVERSIZE-\{case_idx}",
        width: bw + 100,
        height: bh + 100,
        allow_rotate: true,
      })
    } else {
      let n_parts = 2 + rng.next_int(8)
      for pi = 0; pi < n_parts; pi = pi + 1 {
        let pw = 120 + rng.next_int(550)
        let ph = 120 + rng.next_int(450)
        let allow_rot = (case_idx + pi) % 2 == 0
        parts.push({
          id: "C\{case_idx}-P\{pi}",
          width: pw,
          height: ph,
          allow_rotate: allow_rot,
        })
      }
    }
    for strat in strategies {
      let plan = @panelsaw.plan_cuts(board, rules, parts, strat)
      match plan.status {
        Complete => {
          complete_cnt = complete_cnt + 1
          let v = @panelsaw.validate_plan_against(board, rules, parts, plan)
          if v.is_valid && v.area_balance_error == 0L {
            validated_cnt = validated_cnt + 1
            if plan.stats.stages_used == 3 {
              stage3_cnt = stage3_cnt + 1
            }
          } else {
            failed_cnt = failed_cnt + 1
          }
        }
        Partial => {
          partial_cnt = partial_cnt + 1
          let v = @panelsaw.validate_plan_against(board, rules, parts, plan)
          if v.is_valid && v.area_balance_error == 0L {
            validated_cnt = validated_cnt + 1
            if plan.stats.stages_used == 3 {
              stage3_cnt = stage3_cnt + 1
            }
          } else {
            failed_cnt = failed_cnt + 1
          }
        }
        NoPlanFound => no_plan_cnt = no_plan_cnt + 1
        InvalidInput => failed_cnt = failed_cnt + 1
      }
    }
  }
  println(
    "Complete=\{complete_cnt}, Partial=\{partial_cnt}, NoPlanFound=\{no_plan_cnt}, Validated=\{validated_cnt}, Stage3=\{stage3_cnt}, ValidationFailed=\{failed_cnt}",
  )
}
