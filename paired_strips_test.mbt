///|
fn fixed_strips(
  spans : Array[Int32],
  room : Int32,
  kerf : Int32,
  axis : @panelsaw.PlanStrategy,
  stages : Int32,
) -> @panelsaw.CutPlan raise {
  let vertical = axis == VerticalFirst
  let (w, h) = if vertical { (400 + kerf, room) } else { (room, 400 + kerf) }
  let board : @panelsaw.Board = { width: w + 8, height: h + 6, }
  let rules : @panelsaw.CutRules = {
    kerf,
    max_stages: stages,
    trim_left: 3,
    trim_right: 5,
    trim_top: 2,
    trim_bottom: 4,
  }
  let parts : Array[@panelsaw.Part] = Array::makei(spans.length(), i => {
    let (width, height) = if vertical {
      (200, spans[i])
    } else {
      (spans[i], 200)
    }
    { id: "p\{i}", width, height, allow_rotate: false, }
  })
  let (plan, result) = @panelsaw.plan_and_validate(board, rules, parts, axis)
  assert_true(result.is_valid)
  assert_eq(result.area_balance_error, 0L)
  assert_true(plan.stats.stages_used <= stages)
  plan
}

///|
test "a full pair of strips can need a different split of the same ordered parts" {
  let axes : Array[@panelsaw.PlanStrategy] = [VerticalFirst, HorizontalFirst]
  for axis in axes {
    for stages in [2, 3] {
      let spans = [597, 497, 297, 197, 197, 197]
      let plan = fixed_strips(spans, 997, 3, axis, stages)
      assert_eq(plan.status, Complete)
      assert_eq(plan.stats.cut_count, 5)
      assert_eq(plan.stats.parts_area, 396400L)
      assert_eq(plan.stats.kerf_loss, 5391L)
      assert_eq(plan.stats.remnant_area, 0L)
      assert_eq(plan.stats.stages_used, 2)
      assert_eq(plan, fixed_strips(spans, 997, 3, axis, stages))
      for short_gap in [1, 2, 3] {
        let short = fixed_strips(spans, 997 + short_gap, 3, axis, stages)
        assert_eq(short.status, Partial)
      }
      assert_eq(fixed_strips(spans, 1001, 3, axis, stages).status, Complete)
    }
  }
}

///|
/// Independently enumerate the assignments to two strips. Every span in
/// this family includes one kerf and both strips must be filled exactly.
fn split_in_half(items : Array[Int32]) -> Bool {
  for mask in 1..<(1 << items.length()) {
    let mut total = 0
    for i, v in items {
      if (mask & (1 << i)) != 0 {
        total += v
      }
    }
    if total == 10 {
      return true
    }
  }
  false
}

///|
test "all four to eight piece partitions of twenty agree with two-strip enumeration" {
  let mut checked = 0
  let mut feasible = 0
  let mut missed = 0
  let mut invalid = 0
  fn visit(
    xs : Array[Int32],
    remaining : Int32,
    max_item : Int32,
  ) -> Unit raise {
    if remaining == 0 && xs.length() >= 4 {
      let expected = split_in_half(xs)
      checked += 1
      if expected {
        feasible += 1
      }
      for kerf in [0, 3] {
        let spans = xs.map(x => x * 10 - kerf)
        let axes : Array[@panelsaw.PlanStrategy] = [
          VerticalFirst,
          HorizontalFirst,
        ]
        for axis in axes {
          let p = fixed_strips(spans, 100 - kerf, kerf, axis, 2)
          if expected && p.status != Complete {
            missed += 1
          }
          if !expected && p.status == Complete {
            invalid += 1
          }
        }
      }
    } else if xs.length() < 8 {
      for x in 1..<=max_item {
        if x <= remaining {
          let next = xs.copy()
          next.push(x)
          visit(next, remaining - x, x)
        }
      }
    }
  }
  visit([], 20, 9)
  println(
    "PAIR partitions=\{checked} feasible=\{feasible} runs=\{checked*4} incomplete=\{missed} invalid=\{invalid}",
  )
  assert_eq(checked, 294)
  assert_eq(feasible, 252)
  assert_eq(invalid, 0)
  assert_eq(missed, 0)
}

///|
test "an exhausted pair search leaves the greedy plan intact" {
  // Both odd-length strips would have to be exactly filled with even pieces.
  // The first sixteen pieces after the largest reach 65536 distinct sums.
  let spans = [131070]
  for n in 1..<=16 {
    spans.push(1 << n)
  }
  spans.push(2)
  let original = fixed_strips(spans, 131071, 0, VerticalFirst, 2)
  assert_eq(original.status, Partial)
  assert_eq(original.stats.placed_part_count, 17)
  assert_eq(original.stats.remnant_area, 400L)
  assert_eq(original.unplaced_part_ids, ["p17"])
}
