///|
test "real-engine perturbation: part size, kerf, recovery threshold, max_stages, and stock strategy all drive real JSON/SVG/replay changes" {
  // 1. Perturbation 1: Part dimensions (600x500 -> 700x500)
  let b : @panelsaw.Board = { width: 1000, height: 500, }
  let r_k3 = @panelsaw.CutRules::simple(3, 2)
  let p_600 : Array[@panelsaw.Part] = [
    { id: "A1", width: 600, height: 500, allow_rotate: false, },
  ]
  let p_700 : Array[@panelsaw.Part] = [
    { id: "A1", width: 700, height: 500, allow_rotate: false, },
  ]
  let plan_600 = @panelsaw.plan_vertical_first(b, r_k3, p_600)
  let plan_700 = @panelsaw.plan_vertical_first(b, r_k3, p_700)
  assert_eq(plan_600.stats.parts_area, 300000L)
  assert_eq(plan_700.stats.parts_area, 350000L)
  let svg_600 = @render.render_single_board_svg(b, r_k3, p_600, plan_600)
  let svg_700 = @render.render_single_board_svg(b, r_k3, p_700, plan_700)
  assert_true(svg_600.contains("600x500"))
  assert_true(svg_700.contains("700x500"))
  assert_true(svg_600 != svg_700)
  let rep_600 = @replay.build_single_board_replay(b, r_k3, p_600, plan_600)
  let rep_700 = @replay.build_single_board_replay(b, r_k3, p_700, plan_700)
  assert_eq(rep_600.steps[0].position, 600)
  assert_eq(rep_700.steps[0].position, 700)

  // 2. Perturbation 2: Kerf width (3 mm -> 5 mm)
  let r_k5 = @panelsaw.CutRules::simple(5, 2)
  let plan_k5 = @panelsaw.plan_vertical_first(b, r_k5, p_600)
  assert_eq(plan_600.stats.kerf_loss, 1500L)
  assert_eq(plan_k5.stats.kerf_loss, 2500L)
  let svg_k5 = @render.render_single_board_svg(b, r_k5, p_600, plan_k5)
  assert_true(svg_k5.contains("kerf=2500"))
  assert_true(svg_600 != svg_k5)

  // 3. Perturbation 3: Recovery threshold (min_width 100 -> 450 flips 397x500 from ReusableRemnant to Scrap)
  let inv_rec = @panelsaw.Inventory::new()
  assert_true(
    inv_rec.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let ord_rec100 : @panelsaw.BatchOrder = {
    batch_id: "PERT-REC",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: r_k3,
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let ord_rec450 : @panelsaw.BatchOrder = {
    ..ord_rec100,
    recovery: @panelsaw.RecoveryRules::strict(450, 100, 0L),
  }
  let (mp_100, cl_100) = @panelsaw.plan_batch(
    inv_rec,
    ord_rec100,
    RemnantFirst,
    VerticalFirst,
  )
  let (mp_450, cl_450) = @panelsaw.plan_batch(
    inv_rec,
    ord_rec450,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(mp_100.stats.recovered_remnant_area, 198500L)
  assert_eq(mp_100.stats.scrap_area, 0L)
  assert_eq(mp_450.stats.recovered_remnant_area, 0L)
  assert_eq(mp_450.stats.scrap_area, 198500L)
  let svg_r100 = @render.render_multi_board_svg(
    inv_rec,
    [],
    ord_rec100,
    mp_100,
    cl_100,
  )
  let svg_r450 = @render.render_multi_board_svg(
    inv_rec,
    [],
    ord_rec450,
    mp_450,
    cl_450,
  )
  assert_true(svg_r100.contains("REUSABLE"))
  assert_true(svg_r450.contains("SCRAP"))

  // 4. Perturbation 4: Max stages (2 -> 3 changes Partial 2/3 to Complete 3/3 with Stage 3 cut)
  let b3 : @panelsaw.Board = { width: 1000, height: 600, }
  let p3 : Array[@panelsaw.Part] = [
    { id: "P1", width: 600, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]
  let plan_s2 = @panelsaw.plan_vertical_first(
    b3,
    @panelsaw.CutRules::simple(3, 2),
    p3,
  )
  let plan_s3 = @panelsaw.plan_vertical_first(
    b3,
    @panelsaw.CutRules::simple(3, 3),
    p3,
  )
  assert_eq(plan_s2.status, Partial)
  assert_eq(plan_s3.status, Complete)
  assert_eq(plan_s2.stats.stages_used, 2)
  assert_eq(plan_s3.stats.stages_used, 3)
  let rep_s2 = @replay.build_single_board_replay(
    b3,
    @panelsaw.CutRules::simple(3, 2),
    p3,
    plan_s2,
  )
  let rep_s3 = @replay.build_single_board_replay(
    b3,
    @panelsaw.CutRules::simple(3, 3),
    p3,
    plan_s3,
  )
  assert_eq(rep_s2.steps.length(), 4)
  assert_eq(rep_s3.steps.length(), 6)

  // 5. Perturbation 5: Stock strategy (NewStockFirst vs RemnantFirst changes consumed stock & new_board_area)
  let inv_st = @panelsaw.Inventory::new()
  assert_true(
    inv_st.add_new_board(
      @panelsaw.StockItem::new_board("B-NEW", 1000, 500, "MDF", 18),
    )
    is Ok(_),
  )
  assert_true(
    inv_st.add_remnant({
      id: "R-OLD",
      kind: ReusableRemnant,
      origin_board_id: "B-HIST",
      source_batch_id: "HIST",
      source_node_id: Some(2),
      parent_stock_id: Some("B-HIST"),
      width: 397,
      height: 500,
      material: "MDF",
      thickness: 18,
      grain: NoGrain,
      status: Available,
      is_trimmed: true,
    })
    is Ok(_),
  )
  let ord_st : @panelsaw.BatchOrder = {
    batch_id: "PERT-STRAT",
    parts: [
      {
        part: { id: "D1", width: 300, height: 500, allow_rotate: false, },
        material: "MDF",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: r_k3,
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (mp_new, cl_new) = @panelsaw.plan_batch(
    inv_st,
    ord_st,
    NewStockFirst,
    VerticalFirst,
  )
  let (mp_rem, cl_rem) = @panelsaw.plan_batch(
    inv_st,
    ord_st,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(mp_new.stats.consumed_new_board_area, 500000L)
  assert_eq(mp_rem.stats.consumed_new_board_area, 0L)
  let svg_new = @render.render_multi_board_svg(
    inv_st,
    [],
    ord_st,
    mp_new,
    cl_new,
  )
  let svg_rem = @render.render_multi_board_svg(
    inv_st,
    [],
    ord_st,
    mp_rem,
    cl_rem,
  )
  assert_true(svg_new.contains("Board #1: B-NEW"))
  assert_true(svg_rem.contains("Board #1: R-OLD"))
}
