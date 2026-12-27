///|
// Build exact two-part orders from physical lengths. The expected areas use
// only the original dimensions, independently of the generated cut tree.
test "single cut conserves area in both directions with asymmetric trims" {
  for along_width in [true, false] {
    for kerf in [0, 1, 3] {
      for trim in [0, 1, 3] {
        for left in [37, 92] {
          for right in [37, 113] {
            let span = left + kerf + right
            let cross = 79
            let w = if along_width { span } else { cross }
            let h = if along_width { cross } else { span }
            let board : @panelsaw.Board = {
              width: w + 3 * trim,
              height: h + 7 * trim,
            }
            let rules : @panelsaw.CutRules = {
              kerf,
              trim_left: trim,
              trim_right: 2 * trim,
              trim_top: 3 * trim,
              trim_bottom: 4 * trim,
              max_stages: 2,
            }
            let parts : Array[@panelsaw.Part] = [left, right].mapi(fn(i, len) {
              {
                id: "P\{i}",
                width: if along_width {
                  len
                } else {
                  cross
                },
                height: if along_width {
                  cross
                } else {
                  len
                },
                allow_rotate: false,
              }
            })
            let strategy : @panelsaw.PlanStrategy = if along_width {
              VerticalFirst
            } else {
              HorizontalFirst
            }
            let (plan, result) = @panelsaw.plan_and_validate(
              board, rules, parts, strategy,
            )
            assert_eq(plan.status, Complete)
            assert_true(result.is_valid)
            assert_eq(result.area_balance_error, 0L)
            assert_eq(plan.cuts.length(), 1)
            assert_eq(
              plan.cuts[0].direction,
              if along_width {
                Vertical
              } else {
                Horizontal
              },
            )
            let total = board.width * board.height
            assert_eq(plan.stats.trim_loss, (total - w * h).to_int64())
            assert_eq(plan.stats.kerf_loss, (kerf * cross).to_int64())
            assert_eq(
              plan.stats.parts_area,
              ((left + right) * cross).to_int64(),
            )
            assert_eq(plan.stats.remnant_area, 0L)
            let wrong = { ..rules, kerf: kerf + 1, }
            let external = @panelsaw.validate_plan_against(
              board, wrong, parts, plan,
            )
            assert_false(external.is_valid)
            assert_true(
              external.issues.any(fn(i) { i.code == RulesKerfMismatch }),
            )
          }
        }
      }
    }
  }
}

///|
test "recovery requires inclusive width, height and area with grain-aware orientation" {
  let rect : @panelsaw.Rect = { x: 0, y: 0, width: 40, height: 70, }
  for dw in [-1, 0, 1] {
    for dh in [-1, 0, 1] {
      for da in [-1L, 0L, 1L] {
        let rules : @panelsaw.RecoveryRules = {
          min_width: 40 + dw,
          min_height: 70 + dh,
          min_area: 2800L + da,
          allow_swap_dimensions: false,
        }
        let ok = dw <= 0 && dh <= 0 && da <= 0L
        assert_eq(@panelsaw.classify_remnant(rect, NoGrain, rules), ok)
        let rotated = { ..rect, width: 70, height: 40, }
        assert_false(@panelsaw.classify_remnant(rotated, NoGrain, rules))
        let swap = { ..rules, allow_swap_dimensions: true, }
        assert_eq(@panelsaw.classify_remnant(rotated, NoGrain, swap), ok)
        assert_false(@panelsaw.classify_remnant(rotated, HorizontalGrain, swap))
        assert_false(@panelsaw.classify_remnant(rotated, VerticalGrain, swap))
      }
    }
  }
}
