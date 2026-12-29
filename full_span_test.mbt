///|
test "a strip spanning the usable board leaves stage two for trimming" {
  let strategies : Array[@panelsaw.PlanStrategy] = [
    VerticalFirst,
    HorizontalFirst,
  ]
  for strategy in strategies {
    let vertical = strategy == VerticalFirst
    let board : @panelsaw.Board = if vertical {
      { width: 1000, height: 600, }
    } else {
      { width: 600, height: 1000, }
    }
    let parts : Array[@panelsaw.Part] = if vertical {
      [
        { id: "A", width: 1000, height: 300, allow_rotate: false, },
        { id: "B", width: 400, height: 297, allow_rotate: false, },
      ]
    } else {
      [
        { id: "A", width: 300, height: 1000, allow_rotate: false, },
        { id: "B", width: 297, height: 400, allow_rotate: false, },
      ]
    }
    let (plan, result) = @panelsaw.plan_and_validate(
      board,
      @panelsaw.CutRules::simple(3, 2),
      parts,
      strategy,
    )
    assert_true(result.is_valid)
    assert_eq(result.area_balance_error, 0L)
    assert_eq(plan.status, Complete)
    assert_eq(plan.stats.placed_part_count, 2)
    assert_eq(plan.stats.parts_area, 418800L)
    assert_eq(plan.stats.kerf_loss, 3891L)
    assert_eq(plan.stats.stages_used, 2)
    assert_eq(plan.cuts.length(), 2)
    assert_eq(
      plan.cuts[0].direction,
      if vertical {
        Horizontal
      } else {
        Vertical
      },
    )
    assert_eq(plan.cuts[1].direction, plan.cuts[0].direction.opposite())
  }
}

///|
test "several final trims including a rotated part stay in stage two" {
  let board : @panelsaw.Board = { width: 800, height: 600, }
  let parts : Array[@panelsaw.Part] = [
    { id: "A", width: 800, height: 200, allow_rotate: false, },
    { id: "B", width: 500, height: 200, allow_rotate: false, },
    { id: "C", width: 194, height: 300, allow_rotate: true, },
  ]
  let (plan, result) = @panelsaw.plan_and_validate(
    board,
    @panelsaw.CutRules::simple(3, 2),
    parts,
    VerticalFirst,
  )
  assert_true(result.is_valid)
  assert_eq(result.area_balance_error, 0L)
  assert_eq(plan.status, Complete)
  assert_eq(plan.cuts.map(c => c.stage), [1, 1, 2, 2])
  assert_eq(plan.stats.parts_area, 318200L)
}

///|
test "trim fallback preserves later exact rotated fits in the full strip" {
  let board : @panelsaw.Board = { width: 1000, height: 600, }
  let parts : Array[@panelsaw.Part] = [
    { id: "A", width: 1000, height: 200, allow_rotate: false, },
    { id: "B", width: 700, height: 397, allow_rotate: false, },
    { id: "C", width: 197, height: 1000, allow_rotate: true, },
    { id: "D", width: 197, height: 1000, allow_rotate: true, },
  ]
  let (plan, result) = @panelsaw.plan_and_validate(
    board,
    @panelsaw.CutRules::simple(3, 2),
    parts,
    VerticalFirst,
  )
  assert_true(result.is_valid)
  assert_eq(plan.unplaced_part_ids, ["B"])
  assert_eq(plan.stats.placed_part_count, 3)
  assert_eq(plan.stats.stages_used, 1)
}

///|
test "two-stage trim needs a full strip and positive material beyond the kerf" {
  for kerf in [0, 1, 3, 10] {
    for margin in [0, 7] {
      let board : @panelsaw.Board = {
        width: 1000 + 2 * margin,
        height: 600 + 2 * margin,
      }
      let rules = @panelsaw.CutRules::uniform_trim(kerf, margin, 2)
      for strip_width in [1000, 900] {
        for gap in [1, 2, 3, 4, 10, 11] {
          let parts : Array[@panelsaw.Part] = [
            { id: "A", width: strip_width, height: 300, allow_rotate: false, },
            {
              id: "B",
              width: strip_width - gap,
              height: 300 - kerf,
              allow_rotate: false,
            },
          ]
          let (plan, result) = @panelsaw.plan_and_validate(
            board,
            rules,
            parts,
            VerticalFirst,
          )
          assert_true(result.is_valid)
          assert_eq(result.area_balance_error, 0L)
          assert_true(plan.stats.stages_used <= 2)
          assert_eq(plan.status == Complete, strip_width == 1000 && gap > kerf)
        }
      }
    }
  }
}
