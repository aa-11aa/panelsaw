///|
test "replay: 3-stage single-board step-by-step conservation, jump, backward, and tree parity" {
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let rules = @panelsaw.CutRules::simple(3, 3)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 600, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]
  let plan = @panelsaw.plan_vertical_first(board, rules, parts)
  assert_eq(plan.status, Complete)
  assert_eq(plan.stats.stages_used, 3)

  let rep = @replay.build_single_board_replay(board, rules, parts, plan)
  assert_true(rep.is_valid)
  assert_eq(rep.steps.length(), 6)

  // Step 0: single usable root panel, 0 kerf, Active role, 0 area error
  let f0 = @replay.reconstruct_frame(rep, 0).unwrap()
  assert_eq(f0.step, 0)
  assert_eq(f0.panels.length(), 1)
  assert_eq(f0.panels[0].role, Active)
  assert_eq(f0.active_area, 600000L)
  assert_eq(f0.finished_parts_area, 0L)
  assert_eq(f0.cumulative_kerf_loss, 0L)
  assert_eq(f0.area_balance_error, 0L)

  // Every intermediate step 1..5 keeps panels Active and conserves 600000 mm^2 exactly
  for k = 1; k < rep.steps.length(); k = k + 1 {
    let fk = @replay.reconstruct_frame(rep, k).unwrap()
    assert_eq(fk.step, k)
    assert_eq(fk.area_balance_error, 0L)
    assert_eq(fk.finished_parts_area, 0L)
    assert_eq(fk.panels.length(), k + 1)
    for p in fk.panels {
      assert_eq(p.role, Active)
    }
  }

  // Final step 6 matches CutTree leaves 1-to-1
  let f_last = @replay.reconstruct_frame(rep, 6).unwrap()
  assert_eq(f_last.area_balance_error, 0L)
  assert_eq(f_last.active_area, 0L)
  assert_eq(f_last.finished_parts_area, plan.stats.parts_area)
  assert_eq(f_last.unclassified_remnant_area, plan.stats.remnant_area)
  assert_eq(f_last.cumulative_kerf_loss, plan.stats.kerf_loss)

  // Backward reconstruction: jumping 6 -> 3 -> 2 produces exact identical state as forward 0 -> 2
  let f3 = @replay.reconstruct_frame(rep, 3).unwrap()
  let f2_back = @replay.reconstruct_frame(rep, f3.step - 1).unwrap()
  let f2_fwd = @replay.reconstruct_frame(rep, 2).unwrap()
  assert_eq(f2_back, f2_fwd)
  assert_eq(@replay.reconstruct_frame(rep, -1), None)
  assert_eq(@replay.reconstruct_frame(rep, 7), None)
}

///|
test "replay: zero-cut exact match plan and tampered cut sequence rejection" {
  // Zero-cut plan
  let board0 : @panelsaw.Board = { width: 800, height: 600, }
  let rules0 = @panelsaw.CutRules::simple(3, 2)
  let parts0 : Array[@panelsaw.Part] = [
    { id: "FULL", width: 800, height: 600, allow_rotate: false, },
  ]
  let plan0 = @panelsaw.plan_vertical_first(board0, rules0, parts0)
  let rep0 = @replay.build_single_board_replay(board0, rules0, parts0, plan0)
  assert_true(rep0.is_valid)
  assert_eq(rep0.steps.length(), 0)
  let f0 = @replay.reconstruct_frame(rep0, 0).unwrap()
  assert_eq(f0.panels.length(), 1)
  assert_eq(f0.panels[0].role, FinishedPart("FULL", false))
  assert_eq(f0.finished_parts_area, 480000L)
  assert_eq(f0.area_balance_error, 0L)

  // Tampered cut order rejected by independent validator inside replay builder
  let b2 : @panelsaw.Board = { width: 1000, height: 500, }
  let r2 = @panelsaw.CutRules::uniform_trim(3, 10, 2)
  let p2 : Array[@panelsaw.Part] = [
    { id: "A", width: 400, height: 200, allow_rotate: false, },
    { id: "B", width: 400, height: 277, allow_rotate: false, },
  ]
  let valid_plan = @panelsaw.plan_vertical_first(b2, r2, p2)
  let bad_plan : @panelsaw.CutPlan = {
    ..valid_plan,
    cuts: [valid_plan.cuts[0], { ..valid_plan.cuts[1], stage: 1, }],
  }
  let bad_rep = @replay.build_single_board_replay(b2, r2, p2, bad_plan)
  assert_false(bad_rep.is_valid)
  assert_eq(bad_rep.validation.issues[0].code, StageDirectionMismatch)
}

///|
test "replay: multi-board replay preserves recovered remnant IDs and scrap classification" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let order : @panelsaw.BatchOrder = {
    batch_id: "ORD-R",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan, closing) = @panelsaw.plan_batch(
    inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  let mrep = @replay.build_multi_board_replay(inv, [], order, plan, closing)
  assert_true(mrep.is_valid)
  assert_eq(mrep.board_replays.length(), 1)
  let f_end = @replay.reconstruct_frame(mrep.board_replays[0], 1).unwrap()
  assert_eq(f_end.finished_parts_area, 300000L)
  assert_eq(f_end.reusable_remnant_area, 198500L)
  assert_eq(f_end.cumulative_kerf_loss, 1500L)
  assert_eq(f_end.area_balance_error, 0L)
}
