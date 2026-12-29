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
  assert_true(svg.contains("交付未确认"))
  assert_false(svg.contains("全部交付"))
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
  assert_true(svg.contains("本批全部交付 1/1 件"))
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

///|
test "render: zero cuts can mean complete or partial delivery" {
  let board : @panelsaw.Board = { width: 531, height: 331, }
  let rules : @panelsaw.CutRules = {
    ..@panelsaw.CutRules::simple(4, 2),
    trim_left: 5,
    trim_right: 6,
    trim_top: 7,
    trim_bottom: 4,
  }
  let parts : Array[@panelsaw.Part] = [
    { id: "框料・甲𠮷", width: 320, height: 520, allow_rotate: true, },
  ]
  let complete = @panelsaw.plan_vertical_first(board, rules, parts)
  let first = @render.render_single_board_svg(board, rules, parts, complete)
  assert_eq(complete.stats.cut_count, 0)
  assert_true(first.contains("全部交付 1/1 件"))
  parts.push({
    id: "余件-β<&\"'\u{0000}",
    width: 19,
    height: 21,
    allow_rotate: false,
  })
  let partial = @panelsaw.plan_vertical_first(board, rules, parts)
  let second = @render.render_single_board_svg(board, rules, parts, partial)
  assert_eq(partial.stats.cut_count, 0)
  assert_true(second.contains("VALID / 校验通过"))
  assert_true(
    second.contains(">部分交付 1/2 件 · 未完成 1 件 / PARTIAL"),
  )
  assert_true(second.contains("余件-β&lt;&amp;&quot;&apos;\\u{0}"))
  assert_false(second.contains("\u{0000}"))
  assert_false(second.contains("全部交付"))
  let bad = { ..partial, unplaced_part_ids: ["伪造"], }
  let invalid = @render.render_single_board_svg(board, rules, parts, bad)
  assert_true(invalid.contains("交付未确认"))
  assert_false(invalid.contains("Unplaced IDs"))
  assert_false(invalid.contains("部分交付"))
}

///|
test "render: missing IDs are bounded and multi-board delivery is per batch" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("板甲", 100, 80, "A", 18),
    )
    is Ok(_),
  )
  let order : @panelsaw.BatchOrder = {
    batch_id: "批次<&>",
    parts: [
      {
        part: { id: "成品", width: 100, height: 80, allow_rotate: false, },
        material: "A",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(4, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(10, 10, 0L),
  }
  for i in 0..<7 {
    order.parts.push({
      ..order.parts[0],
      part: {
        id: "缺\{i}𠮷<&>0123456789012345678901234567890123456789尾",
        width: 101,
        height: 80,
        allow_rotate: false,
      },
    })
  }
  let (plan, closing) = @panelsaw.plan_batch(
    inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  let svg = @render.render_multi_board_svg(inv, [], order, plan, closing)
  assert_true(svg.contains("本批部分交付 1/8 件 · 未完成 7 件"))
  assert_true(svg.contains("批次&lt;&amp;&gt;"))
  assert_true(svg.contains("𠮷&lt;&amp;&gt;"))
  assert_true(svg.contains("已截断"))
  assert_false(svg.contains("尾"))
  let fake = { ..plan, stats: { ..plan.stats, delivered_part_count: 88, }, }
  let bad = @render.render_multi_board_svg(inv, [], order, fake, closing)
  assert_true(bad.contains("交付未确认"))
  assert_false(bad.contains("Parts: 88"))
  assert_false(bad.contains("部分交付"))
  assert_false(bad.contains("VALID / 校验通过"))
}
