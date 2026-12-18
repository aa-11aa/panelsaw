///|
test "render: valid 3-stage single-board SVG contains viewBox, parts, cuts, no scripts/externals" {
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let rules = @panelsaw.CutRules::simple(3, 3)
  let parts : Array[@panelsaw.Part] = [
    { id: "门板<A>&1", width: 600, height: 300, allow_rotate: false, },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]
  let plan = @panelsaw.plan_vertical_first(board, rules, parts)
  let svg = @render.render_single_board_svg(board, rules, parts, plan)

  assert_true(svg.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"))
  assert_true(svg.contains("viewBox=\"0 0 960.00 "))
  assert_true(svg.contains("VALID / 校验通过"))
  assert_true(svg.contains("门板&lt;A&gt;&amp;1"))
  assert_true(svg.contains("S3-V"))
  assert_false(svg.contains("<script"))
  assert_false(svg.contains("http://external"))
  assert_false(svg.contains("INVALID / 校验失败"))
}

///|
test "render: XML-1.0-invalid control in a legal JSON identifier stays visible but safe" {
  let board : @panelsaw.Board = { width: 100, height: 100, }
  let rules = @panelsaw.CutRules::simple(0, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "A\u{0000}B", width: 100, height: 100, allow_rotate: false, },
  ]
  let plan = @panelsaw.plan_vertical_first(board, rules, parts)
  let svg = @render.render_single_board_svg(board, rules, parts, plan)
  // Raw U+0000 is invisible/invalid in XML; render it as a deterministic visible escape.
  assert_false(svg.contains("\u{0000}"))
  assert_true(svg.contains("A\\u{0}B"))
  assert_true(svg.contains("PART A\\u{0}B"))
  assert_true(svg.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"))
}

///|
test "render: invalid plan SVG shows INVALID banner and conflict, never green PASS" {
  let board : @panelsaw.Board = { width: 1000, height: 500, }
  let rules = @panelsaw.CutRules::simple(3, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 500, allow_rotate: false, },
    { id: "P2", width: 597, height: 500, allow_rotate: false, },
  ]
  let plan = @panelsaw.plan_vertical_first(board, rules, parts)
  // Tamper kerf to 0 mm while external rules require 3 mm
  let bad_plan : @panelsaw.CutPlan = {
    ..plan,
    rules: @panelsaw.CutRules::simple(0, 2),
  }
  let svg = @render.render_single_board_svg(board, rules, parts, bad_plan)

  assert_true(svg.contains("INVALID / 校验失败"))
  assert_true(svg.contains("RulesKerfMismatch"))
  assert_false(svg.contains("VALID / 校验通过"))
}

///|
test "render: multi-board SVG renders stock IDs, remnants, and scrap hatch pattern" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let ord : @panelsaw.BatchOrder = {
    batch_id: "SVG-MB",
    parts: [
      {
        part: { id: "A1", width: 910, height: 500, allow_rotate: false, },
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
    ord,
    RemnantFirst,
    VerticalFirst,
  )
  let svg = @render.render_multi_board_svg(inv, [], ord, plan, closing)
  assert_true(svg.contains("Board #1: B1"))
  assert_true(svg.contains("url(#scrap-hatch)"))
  assert_true(svg.contains("VALID / 校验通过"))
  assert_false(svg.contains("<script"))
}

///|
test "render: cut sequence table, long part ID truncation, and narrow remnants stay cleanly separated" {
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let rules = @panelsaw.CutRules::simple(3, 3)
  let parts : Array[@panelsaw.Part] = [
    {
      id: "SUPER_LONG_CABINET_SIDE_PANEL_IDENTIFIER_2026_A1",
      width: 600,
      height: 300,
      allow_rotate: false,
    },
    { id: "P2", width: 400, height: 290, allow_rotate: false, },
    { id: "P3", width: 390, height: 590, allow_rotate: false, },
  ]
  let plan = @panelsaw.plan_vertical_first(board, rules, parts)
  let svg = @render.render_single_board_svg(board, rules, parts, plan)

  assert_true(svg.contains("Cut Sequence"))
  assert_true(svg.contains("Panels &amp; Remnants:"))
  assert_true(svg.contains("#1 S1-V"))
  assert_true(svg.contains("#6 S3-V"))
  // Adaptive truncation inside rectangle + full ID in detail table
  assert_true(svg.contains("SUPER_LONG_CABINET_"))
  assert_true(svg.contains("4x600 mm"))
}
