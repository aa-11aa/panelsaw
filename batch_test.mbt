///|
/// Deterministic LCG (Park-Miller / Knuth-style 64-bit) for reproducible batch testing.
priv struct DetRng {
  mut state : Int64
}

///|
fn DetRng::next_int(self : DetRng, bound : Int32) -> Int32 {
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
test "batch verification: 120 distinct valid inputs x 2 strategies independently replayed" {
  let rng : DetRng = { state: 20261201L, }
  let mut complete_count = 0
  let mut partial_count = 0
  let mut no_plan_count = 0
  let mut validation_failed_count = 0
  let mut validated_plans = 0
  let mut stage3_plans = 0
  let seen_inputs : Map[String, Bool] = Map([])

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
      // Intentionally oversized parts so NoPlanFound is exercised and never counted as valid.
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

    let sig = StringBuilder()
    sig.write_string(
      "\{bw}x\{bh}|k=\{kerf}|t=\{trim_l},\{trim_r},\{trim_t},\{trim_b}|s=\{max_stages}|",
    )
    for p in parts {
      sig.write_string("\{p.width}x\{p.height}:\{p.allow_rotate};")
    }
    seen_inputs[sig.to_string()] = true

    for strat in strategies {
      let plan = @panelsaw.plan_cuts(board, rules, parts, strat)
      match plan.status {
        Complete => {
          complete_count = complete_count + 1
          let v = @panelsaw.validate_plan_against(board, rules, parts, plan)
          if v.is_valid && v.area_balance_error == 0L {
            validated_plans = validated_plans + 1
            if plan.stats.stages_used == 3 {
              stage3_plans = stage3_plans + 1
            }
          } else {
            validation_failed_count = validation_failed_count + 1
          }
        }
        Partial => {
          partial_count = partial_count + 1
          let v = @panelsaw.validate_plan_against(board, rules, parts, plan)
          if v.is_valid && v.area_balance_error == 0L {
            validated_plans = validated_plans + 1
            if plan.stats.stages_used == 3 {
              stage3_plans = stage3_plans + 1
            }
          } else {
            validation_failed_count = validation_failed_count + 1
          }
        }
        NoPlanFound => {
          no_plan_count = no_plan_count + 1
          // Must NOT be counted as validation success.
          let v = @panelsaw.validate_plan_against(board, rules, parts, plan)
          assert_false(v.is_valid)
        }
        InvalidInput => validation_failed_count = validation_failed_count + 1
      }
    }
  }

  assert_eq(seen_inputs.length(), 120)
  assert_eq(complete_count + partial_count + no_plan_count, 240)
  assert_eq(validation_failed_count, 0)
  assert_eq(validated_plans, complete_count + partial_count)
  assert_eq(complete_count, 125)
  assert_eq(partial_count, 95)
  assert_eq(no_plan_count, 20)
  assert_eq(validated_plans, 220)
  assert_eq(stage3_plans, 106)
}
