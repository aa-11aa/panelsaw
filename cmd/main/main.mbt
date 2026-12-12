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
fn must_admit(res : Result[Unit, @panelsaw.BatchValidationIssue]) -> Unit {
  match res {
    Ok(_) => ()
    Err(iss) =>
      abort(
        "Unexpected inventory admission failure: \{@debug.to_string(iss.code)} - \{iss.message}",
      )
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
  println("")

  // === Phase 2 Demonstrations ===
  println(
    "=== PanelSaw Phase 2 Multi-Board, Remnant Reuse & Cross-Batch Ledger ===",
  )
  println("")

  // Phase 2 Case 1: Cross-order remnant reuse
  println("--- Phase 2 Case 1: Cross-Order Remnant Reuse ---")
  let p2_inv1 = @panelsaw.Inventory::new()
  must_admit(
    p2_inv1.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    ),
  )
  let p2_init1 = p2_inv1.clone()
  let p2_rules = @panelsaw.CutRules::simple(3, 2)
  let p2_rec = @panelsaw.RecoveryRules::strict(100, 100, 0L)
  let ord_a : @panelsaw.BatchOrder = {
    batch_id: "ORDER-A",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (pa, ca) = @panelsaw.plan_batch(
    p2_inv1,
    ord_a,
    RemnantFirst,
    VerticalFirst,
  )
  let va = p2_inv1.commit_batch([], ord_a, pa, ca)
  let rem_a = pa.assignments[0].recovered_remnants[0]
  println(
    "ORDER-A: parts=\{pa.stats.delivered_parts_area}, kerf=\{pa.stats.kerf_loss}, recovered=\{rem_a.id}(\{rem_a.width}x\{rem_a.height}, area=\{pa.stats.recovered_remnant_area}), scrap=\{pa.stats.scrap_area}, valid=\{va.is_valid}, err=\{va.area_balance_error}",
  )
  let ord_b : @panelsaw.BatchOrder = {
    batch_id: "ORDER-B",
    parts: [
      {
        part: { id: "B1", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (pb, cb) = @panelsaw.plan_batch(
    p2_inv1,
    ord_b,
    RemnantFirst,
    VerticalFirst,
  )
  let vb = p2_inv1.commit_batch([], ord_b, pb, cb)
  let sc_b = pb.assignments[0].scrap_records[0]
  println(
    "ORDER-B: new_boards_consumed=\{pb.stats.consumed_new_board_count}, rem_consumed=\{pb.stats.consumed_remnant_count}, parts=\{pb.stats.delivered_parts_area}, kerf=\{pb.stats.kerf_loss}, scrap=\{sc_b.rect.width}x\{sc_b.rect.height}(\{pb.stats.scrap_area}), valid=\{vb.is_valid}, err=\{vb.area_balance_error}",
  )
  let seq1 = @panelsaw.validate_multi_batch_sequence(p2_init1, [
    { added_new_boards: [], order: ord_a, plan: pa, closing_inventory: ca, },
    { added_new_boards: [], order: ord_b, plan: pb, closing_inventory: cb, },
  ])
  match seq1.recomputed_stats {
    Some(st) =>
      println(
        "Cross-Order Ledger: init=\{st.opening_available_area} = parts(\{st.delivered_parts_area}) + kerf(\{st.kerf_loss}) + scrap(\{st.scrap_area}) + closing(\{st.closing_available_area}) | valid=\{seq1.is_valid}, err=\{seq1.area_balance_error}",
      )
    None => ()
  }
  println("")

  // Phase 2 Case 2: Threshold Boundaries
  println("--- Phase 2 Case 2: Recovery Threshold Boundaries ---")
  let c99 = @panelsaw.classify_remnant(
    { x: 0, y: 0, width: 99, height: 500, },
    NoGrain,
    p2_rec,
  )
  let c100 = @panelsaw.classify_remnant(
    { x: 0, y: 0, width: 100, height: 500, },
    NoGrain,
    p2_rec,
  )
  let c101 = @panelsaw.classify_remnant(
    { x: 0, y: 0, width: 101, height: 500, },
    NoGrain,
    p2_rec,
  )
  let ca_eq = @panelsaw.classify_remnant(
    { x: 0, y: 0, width: 100, height: 500, },
    NoGrain,
    @panelsaw.RecoveryRules::strict(100, 100, 50000L),
  )
  let ca_m1 = @panelsaw.classify_remnant(
    { x: 0, y: 0, width: 100, height: 500, },
    NoGrain,
    @panelsaw.RecoveryRules::strict(100, 100, 50001L),
  )
  println(
    "width 99x500=\{c99}, 100x500=\{c100}, 101x500=\{c101} | area_eq(50000)=\{ca_eq}, area_short(50001)=\{ca_m1}",
  )
  println("")

  // Phase 2 Case 3: Duplicate Remnant Consumption
  println("--- Phase 2 Case 3: Duplicate Remnant Consumption ---")
  let ord_c : @panelsaw.BatchOrder = {
    batch_id: "ORDER-C",
    parts: [
      {
        part: { id: "C1", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (pc_dup, cc_dup) = @panelsaw.plan_batch(
    ca,
    ord_c,
    RemnantFirst,
    VerticalFirst,
  )
  let vc_dup = p2_inv1.commit_batch([], ord_c, pc_dup, cc_dup)
  let iss_dup = vc_dup.issues[0]
  println(
    "Duplicate consumption rejected: valid=\{vc_dup.is_valid}, code=\{@debug.to_string(iss_dup.code)}, batch=\{@debug.to_string(iss_dup.batch_id)}, stock=\{@debug.to_string(iss_dup.stock_id)}",
  )
  println("")

  // Phase 2 Case 4: NewStockFirst vs RemnantFirst
  println(
    "--- Phase 2 Case 4: Strategy Difference (NewStockFirst vs RemnantFirst) ---",
  )
  let inv4 = @panelsaw.Inventory::new()
  must_admit(
    inv4.add_new_board(
      @panelsaw.StockItem::new_board("B-NEW", 1000, 500, "MDF", 18),
    ),
  )
  must_admit(
    inv4.add_remnant({
      id: "R-EXIST",
      kind: ReusableRemnant,
      origin_board_id: "B-PREV",
      source_batch_id: "ORDER-PREV",
      source_node_id: Some(2),
      parent_stock_id: Some("B-PREV"),
      width: 397,
      height: 500,
      material: "MDF",
      thickness: 18,
      grain: NoGrain,
      status: Available,
      is_trimmed: true,
    }),
  )
  let ord4 : @panelsaw.BatchOrder = {
    batch_id: "ORDER-CMP",
    parts: [
      {
        part: { id: "D1", width: 300, height: 500, allow_rotate: false, },
        material: "MDF",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let cmp4 = @panelsaw.compare_strategies(inv4, ord4, strategy_pairs=[
    (NewStockFirst, VerticalFirst),
    (RemnantFirst, VerticalFirst),
    (BestFit, VerticalFirst),
  ])
  for entry in cmp4.entries {
    let st = entry.plan.stats
    let b_status = @debug.to_string(
      entry.projected_inventory.get("B-NEW").unwrap().status,
    )
    let r_status = @debug.to_string(
      entry.projected_inventory.get("R-EXIST").unwrap().status,
    )
    println(
      "  \{entry.strategy_id}: new_used=\{st.consumed_new_board_area}, rem_used=\{st.consumed_remnant_area}, kerf=\{st.kerf_loss}, scrap=\{st.scrap_area}, recovered=\{st.recovered_remnant_area}, closing=\{st.closing_available_area}, B-NEW=\{b_status}, R-EXIST=\{r_status}, valid=\{entry.validation.is_valid}",
    )
  }
  println("")

  // Phase 2 Case 5: Continuous 3-batch lineage flow
  println("--- Phase 2 Case 5: Continuous 3-Batch Lineage Flow ---")
  let inv5 = @panelsaw.Inventory::new()
  must_admit(
    inv5.add_new_board(
      @panelsaw.StockItem::new_board("B-ROOT", 1200, 600, "BIRCH", 15),
    ),
  )
  let init5 = inv5.clone()
  let o5_1 : @panelsaw.BatchOrder = {
    batch_id: "BCH-1",
    parts: [
      {
        part: { id: "P1", width: 400, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (p5_1, c5_1) = @panelsaw.plan_batch(
    inv5,
    o5_1,
    RemnantFirst,
    VerticalFirst,
  )
  ignore(inv5.commit_batch([], o5_1, p5_1, c5_1))
  let o5_2 : @panelsaw.BatchOrder = {
    batch_id: "BCH-2",
    parts: [
      {
        part: { id: "P2", width: 300, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (p5_2, c5_2) = @panelsaw.plan_batch(
    inv5,
    o5_2,
    RemnantFirst,
    VerticalFirst,
  )
  ignore(inv5.commit_batch([], o5_2, p5_2, c5_2))
  let o5_3 : @panelsaw.BatchOrder = {
    batch_id: "BCH-3",
    parts: [
      {
        part: { id: "P3", width: 250, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (p5_3, c5_3) = @panelsaw.plan_batch(
    inv5,
    o5_3,
    RemnantFirst,
    VerticalFirst,
  )
  ignore(inv5.commit_batch([], o5_3, p5_3, c5_3))
  let r5_3 = p5_3.assignments[0].recovered_remnants[0]
  let chain5 = match inv5.trace_lineage(r5_3.id) {
    Ok(ch) => @panelsaw.format_strings(ch)
    Err(_) => "ERR"
  }
  let seq5 = @panelsaw.validate_multi_batch_sequence(init5, [
    { added_new_boards: [], order: o5_1, plan: p5_1, closing_inventory: c5_1, },
    { added_new_boards: [], order: o5_2, plan: p5_2, closing_inventory: c5_2, },
    { added_new_boards: [], order: o5_3, plan: p5_3, closing_inventory: c5_3, },
  ])
  match seq5.recomputed_stats {
    Some(st) =>
      println(
        "Lineage: \{chain5} | init=\{st.opening_available_area} = parts(\{st.delivered_parts_area}) + kerf(\{st.kerf_loss}) + scrap(\{st.scrap_area}) + closing(\{st.closing_available_area}) | valid=\{seq5.is_valid}, err=\{seq5.area_balance_error}",
      )
    None => ()
  }
  println("")

  // Phase 2.1 Case 6: New board additions flow (empty opening + 1000x500 added -> 2-batch reuse)
  println(
    "--- Phase 2.1: New Board Additions Benchmark (plan_batch_with_additions) ---",
  )
  let add_inv = @panelsaw.Inventory::new()
  let add_init = add_inv.clone()
  let added_b1 : Array[@panelsaw.StockItem] = [
    @panelsaw.StockItem::new_board("B-ADD-1", 1000, 500, "OAK", 18),
  ]
  let add_o1 : @panelsaw.BatchOrder = {
    batch_id: "ADD-B1",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (add_p1, add_c1) = @panelsaw.plan_batch_with_additions(
    add_inv,
    added_b1,
    add_o1,
    RemnantFirst,
    VerticalFirst,
  )
  let add_v1 = add_inv.commit_batch(added_b1, add_o1, add_p1, add_c1)
  println(
    "ADD-B1: opening=\{add_p1.stats.opening_available_area}, added=\{add_p1.stats.added_new_board_area}, parts=\{add_p1.stats.delivered_parts_area}, kerf=\{add_p1.stats.kerf_loss}, closing=\{add_p1.stats.closing_available_area}, valid=\{add_v1.is_valid}, err=\{add_v1.area_balance_error}",
  )
  let add_o2 : @panelsaw.BatchOrder = {
    batch_id: "ADD-B2",
    parts: [
      {
        part: { id: "A2", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: p2_rules,
    remnant_trim: NoRetrim,
    recovery: p2_rec,
  }
  let (add_p2, add_c2) = @panelsaw.plan_batch_with_additions(
    add_inv,
    [],
    add_o2,
    RemnantFirst,
    VerticalFirst,
  )
  let add_v2 = add_inv.commit_batch([], add_o2, add_p2, add_c2)
  let add_seq = @panelsaw.validate_multi_batch_sequence(add_init, [
    {
      added_new_boards: added_b1,
      order: add_o1,
      plan: add_p1,
      closing_inventory: add_c1,
    },
    {
      added_new_boards: [],
      order: add_o2,
      plan: add_p2,
      closing_inventory: add_c2,
    },
  ])
  println(
    "ADD-B2: opening=\{add_p2.stats.opening_available_area}, added=\{add_p2.stats.added_new_board_area}, parts=\{add_p2.stats.delivered_parts_area}, kerf=\{add_p2.stats.kerf_loss}, scrap=\{add_p2.stats.scrap_area}, closing=\{add_p2.stats.closing_available_area}, valid=\{add_v2.is_valid}, seq_valid=\{add_seq.is_valid}, seq_err=\{add_seq.area_balance_error}",
  )
  println("")

  // Phase 2.1 Case 7: Parent-child double-counting counterexample
  println("--- Phase 2.1: Inventory Integrity Double-Counting Rejection ---")
  let dbl_parent = @panelsaw.StockItem::new_board("P-DBL", 1000, 500, "OAK", 18)
  let dbl_child = @panelsaw.StockItem::new_remnant(
    "R-DBL", dbl_parent, "B0", 2, 397, 500,
  )
  let dbl_errs = @panelsaw.validate_inventory_integrity({
    items: [dbl_parent, dbl_child],
  })
  println(
    "Double-counted inventory rejected: issues=\{dbl_errs.length()}, code=\{@debug.to_string(dbl_errs[0].code)}, stock=\{@debug.to_string(dbl_errs[0].stock_id)}",
  )
  println("")

  // Phase 2 Batch Comparison: 120 business-distinct scenarios x 2 batches x 3 stock strategies = 720 runs
  println(
    "--- Phase 2 Batch Comparison (120 scenarios x 2 batches x 3 strategies = 720 runs) ---",
  )
  let rng2 : DemoRng = { state: 20261212L, }
  let seen_sigs : Map[String, Bool] = Map([])
  let strat_list : Array[@panelsaw.StockSelectionStrategy] = [
    NewStockFirst,
    RemnantFirst,
    BestFit,
  ]
  let runs : Array[Int32] = [0, 0, 0]
  let comp : Array[Int32] = [0, 0, 0]
  let part : Array[Int32] = [0, 0, 0]
  let nopl : Array[Int32] = [0, 0, 0]
  let new_a : Array[Int64] = [0L, 0L, 0L]
  let rem_c : Array[Int32] = [0, 0, 0]
  let rem_a : Array[Int64] = [0L, 0L, 0L]
  let scr_a : Array[Int64] = [0L, 0L, 0L]
  let krf_a : Array[Int64] = [0L, 0L, 0L]
  let cuts_a : Array[Int32] = [0, 0, 0]
  let rep_f : Array[Int32] = [0, 0, 0]
  let are_f : Array[Int32] = [0, 0, 0]
  let mut setup_err = 0

  let mut rem_gt_new = 0
  let mut new_gt_rem = 0
  let mut rem_eq_new = 0
  let mut best_gt_rem = 0
  let mut rem_gt_best = 0
  let mut best_eq_rem = 0
  let mut best_gt_new = 0
  let mut new_gt_best = 0
  let mut best_eq_new = 0
  let mut all_tie = 0

  for sc = 0; sc < 120; sc = sc + 1 {
    let init_inv = @panelsaw.Inventory::new()
    let mat = if sc % 2 == 0 { "OAK" } else { "MDF" }
    let thick : Int32 = if sc % 3 == 0 { 18 } else { 15 }
    let kerf : Int32 = match sc % 3 {
      0 => 0
      1 => 3
      _ => 4
    }
    let trim_val : Int32 = if sc % 4 == 0 { 10 } else { 0 }
    let max_stages : Int32 = if sc % 2 == 0 { 2 } else { 3 }
    let rules = @panelsaw.CutRules::uniform_trim(kerf, trim_val, max_stages)
    let recovery = @panelsaw.RecoveryRules::strict(120, 120, 20000L)

    let n_boards = 2 + rng2.next_int(2)
    for bi = 0; bi < n_boards; bi = bi + 1 {
      let bw = 900 + rng2.next_int(900)
      let bh = 600 + rng2.next_int(600)
      match
        init_inv.add_new_board(
          @panelsaw.StockItem::new_board("S\{sc}-B\{bi}", bw, bh, mat, thick),
        ) {
        Ok(_) => ()
        Err(_) => setup_err = setup_err + 1
      }
    }
    let n_rems = 1 + rng2.next_int(2)
    for ri = 0; ri < n_rems; ri = ri + 1 {
      let rw = 300 + rng2.next_int(550)
      let rh = 300 + rng2.next_int(450)
      match
        init_inv.add_remnant({
          id: "S\{sc}-R0-\{ri}",
          kind: ReusableRemnant,
          origin_board_id: "S\{sc}-HIST-\{ri}",
          source_batch_id: "SEED",
          source_node_id: Some(ri + 1),
          parent_stock_id: Some("S\{sc}-HIST-\{ri}"),
          width: rw,
          height: rh,
          material: mat,
          thickness: thick,
          grain: NoGrain,
          status: Available,
          is_trimmed: true,
        }) {
        Ok(_) => ()
        Err(_) => setup_err = setup_err + 1
      }
    }
    let orders : Array[@panelsaw.BatchOrder] = []
    for b_idx = 0; b_idx < 2; b_idx = b_idx + 1 {
      let parts : Array[@panelsaw.OrderPart] = []
      if sc < 6 && b_idx == 1 {
        parts.push({
          part: {
            id: "S\{sc}-B\{b_idx}-BIG",
            width: 3000,
            height: 3000,
            allow_rotate: true,
          },
          material: mat,
          thickness: thick,
          grain: NoGrain,
        })
      } else {
        let n_parts = 2 + rng2.next_int(5)
        for pi = 0; pi < n_parts; pi = pi + 1 {
          let pw = 180 + rng2.next_int(480)
          let ph = 180 + rng2.next_int(400)
          let rot = (sc + b_idx + pi) % 2 == 0
          parts.push({
            part: {
              id: "S\{sc}-B\{b_idx}-P\{pi}",
              width: pw,
              height: ph,
              allow_rotate: rot,
            },
            material: mat,
            thickness: thick,
            grain: NoGrain,
          })
        }
      }
      orders.push({
        batch_id: "S\{sc}-ORD\{b_idx}",
        parts,
        rules,
        remnant_trim: NoRetrim,
        recovery,
      })
    }

    seen_sigs[@panelsaw.scenario_business_signature(init_inv, orders)] = true
    let sc_scores : Array[@panelsaw.BusinessScore] = []

    for si = 0; si < 3; si = si + 1 {
      let s_strat = strat_list[si]
      let work_inv = init_inv.clone()
      let seq_recs : Array[@panelsaw.BatchRecord] = []
      let mut agg = @panelsaw.BusinessScore::zero()
      for order in orders {
        runs[si] = runs[si] + 1
        let (plan, closing) = @panelsaw.plan_batch(
          work_inv,
          order,
          s_strat,
          VerticalFirst,
        )
        match plan.status {
          Complete | Partial => {
            if plan.status == Complete {
              comp[si] = comp[si] + 1
            } else {
              part[si] = part[si] + 1
            }
            let v = work_inv.commit_batch([], order, plan, closing)
            if !v.is_valid {
              rep_f[si] = rep_f[si] + 1
            }
            if v.area_balance_error != 0L {
              are_f[si] = are_f[si] + 1
            }
            seq_recs.push({
              added_new_boards: [],
              order,
              plan,
              closing_inventory: closing,
            })
            new_a[si] = new_a[si] + plan.stats.consumed_new_board_area
            rem_c[si] = rem_c[si] + plan.stats.consumed_remnant_count
            rem_a[si] = rem_a[si] + plan.stats.consumed_remnant_area
            scr_a[si] = scr_a[si] + plan.stats.scrap_area
            krf_a[si] = krf_a[si] + plan.stats.kerf_loss
            cuts_a[si] = cuts_a[si] + plan.stats.total_cuts
            agg = agg
              .add(@panelsaw.BusinessScore::from_stats(plan.stats))
              .unwrap()
          }
          NoPlanFound => nopl[si] = nopl[si] + 1
          InvalidInput => rep_f[si] = rep_f[si] + 1
        }
      }
      if seq_recs.length() > 0 {
        let sv = @panelsaw.validate_multi_batch_sequence(init_inv, seq_recs)
        if !sv.is_valid {
          rep_f[si] = rep_f[si] + 1
        }
        if sv.area_balance_error != 0L {
          are_f[si] = are_f[si] + 1
        }
      }
      sc_scores.push(agg)
    }

    let c01 = @panelsaw.compare_business_scores(sc_scores[0], sc_scores[1])
    let c12 = @panelsaw.compare_business_scores(sc_scores[1], sc_scores[2])
    let c02 = @panelsaw.compare_business_scores(sc_scores[0], sc_scores[2])
    if c01 > 0 {
      rem_gt_new = rem_gt_new + 1
    } else if c01 < 0 {
      new_gt_rem = new_gt_rem + 1
    } else {
      rem_eq_new = rem_eq_new + 1
    }
    if c12 > 0 {
      best_gt_rem = best_gt_rem + 1
    } else if c12 < 0 {
      rem_gt_best = rem_gt_best + 1
    } else {
      best_eq_rem = best_eq_rem + 1
    }
    if c02 > 0 {
      best_gt_new = best_gt_new + 1
    } else if c02 < 0 {
      new_gt_best = new_gt_best + 1
    } else {
      best_eq_new = best_eq_new + 1
    }
    if c01 == 0 && c12 == 0 && c02 == 0 {
      all_tie = all_tie + 1
    }
  }

  println(
    "  Distinct business signatures (ID-free): \{seen_sigs.length()} | Setup errors: \{setup_err}",
  )
  for si = 0; si < 3; si = si + 1 {
    println(
      "  \{@panelsaw.format_stock_strategy(strat_list[si])}: runs=\{runs[si]}, Complete=\{comp[si]}, Partial=\{part[si]}, NoPlanFound=\{nopl[si]}, new_board_area=\{new_a[si]}, rem_reuse_cnt=\{rem_c[si]}, rem_reuse_area=\{rem_a[si]}, scrap_area=\{scr_a[si]}, kerf_loss=\{krf_a[si]}, total_cuts=\{cuts_a[si]}, replay_failed=\{rep_f[si]}, area_failed=\{are_f[si]}",
    )
  }
  println(
    "  Unified BusinessScore Pairwise (120 scenarios): RemnantFirst>NewStockFirst=\{rem_gt_new}, NewStockFirst>RemnantFirst=\{new_gt_rem}, Tie=\{rem_eq_new} | BestFit>RemnantFirst=\{best_gt_rem}, RemnantFirst>BestFit=\{rem_gt_best}, Tie=\{best_eq_rem} | BestFit>NewStockFirst=\{best_gt_new}, NewStockFirst>BestFit=\{new_gt_best}, Tie=\{best_eq_new} | All3Tie=\{all_tie}",
  )
}
