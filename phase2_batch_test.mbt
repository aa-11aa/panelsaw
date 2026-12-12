///|
priv struct Phase2Rng {
  mut state : Int64
}

///|
fn Phase2Rng::next_int(self : Phase2Rng, bound : Int32) -> Int32 {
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
priv struct StrategyBatchMetrics {
  mut total_runs : Int32
  mut complete_cnt : Int32
  mut partial_cnt : Int32
  mut no_plan_cnt : Int32
  mut new_board_area : Int64
  mut remnant_reuse_cnt : Int32
  mut remnant_reuse_area : Int64
  mut scrap_area : Int64
  mut kerf_loss : Int64
  mut replay_failed : Int32
  mut area_failed : Int32
}

///|
fn StrategyBatchMetrics::new() -> StrategyBatchMetrics {
  {
    total_runs: 0,
    complete_cnt: 0,
    partial_cnt: 0,
    no_plan_cnt: 0,
    new_board_area: 0L,
    remnant_reuse_cnt: 0,
    remnant_reuse_area: 0L,
    scrap_area: 0L,
    kerf_loss: 0L,
    replay_failed: 0,
    area_failed: 0,
  }
}

///|
test "phase2 batch: 120 distinct multi-board multi-batch scenarios x 3 stock strategies" {
  let rng : Phase2Rng = { state: 20261212L, }
  let seen_scenarios : Map[String, Bool] = Map([])

  let m_new = StrategyBatchMetrics::new()
  let m_rem = StrategyBatchMetrics::new()
  let m_best = StrategyBatchMetrics::new()

  let mut new_strict_wins = 0
  let mut rem_strict_wins = 0
  let mut best_strict_wins = 0
  let mut all_tie_scenarios = 0
  let mut rem_beats_new = 0
  let mut new_beats_rem = 0
  let mut best_beats_rem = 0
  let mut rem_beats_best = 0

  let stock_strategies : Array[
    (@panelsaw.StockSelectionStrategy, StrategyBatchMetrics),
  ] = [(NewStockFirst, m_new), (RemnantFirst, m_rem), (BestFit, m_best)]

  for sc = 0; sc < 120; sc = sc + 1 {
    // Build initial inventory: 2-3 new boards of varied sizes + 1-2 existing remnants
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

    let sig = StringBuilder()
    sig.write_string(
      "S\{sc}|\{mat}|\{thick}|k=\{kerf}|t=\{trim_val}|s=\{max_stages}|",
    )

    let n_boards = 2 + rng.next_int(2)
    for bi = 0; bi < n_boards; bi = bi + 1 {
      let bw = 900 + rng.next_int(900)
      let bh = 600 + rng.next_int(600)
      ignore(
        init_inv.add_new_board(
          @panelsaw.StockItem::new_board("S\{sc}-B\{bi}", bw, bh, mat, thick),
        ),
      )
      sig.write_string("B\{bw}x\{bh},")
    }

    let n_rems = 1 + rng.next_int(2)
    for ri = 0; ri < n_rems; ri = ri + 1 {
      let rw = 300 + rng.next_int(550)
      let rh = 300 + rng.next_int(450)
      let rem_item : @panelsaw.StockItem = {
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
      }
      ignore(init_inv.add_remnant(rem_item))
      sig.write_string("R\{rw}x\{rh},")
    }

    // Two sequential orders per scenario (Batch 1 then Batch 2 reusing Batch 1 remnants)
    let orders : Array[@panelsaw.BatchOrder] = []
    for batch_idx = 0; batch_idx < 2; batch_idx = batch_idx + 1 {
      let parts : Array[@panelsaw.OrderPart] = []
      if sc < 6 && batch_idx == 1 {
        // Deliberately unfulfillable oversized demand to test NoPlanFound classification
        parts.push({
          part: {
            id: "S\{sc}-B\{batch_idx}-BIG",
            width: 3000,
            height: 3000,
            allow_rotate: true,
          },
          material: mat,
          thickness: thick,
          grain: NoGrain,
        })
      } else {
        let n_parts = 2 + rng.next_int(5)
        for pi = 0; pi < n_parts; pi = pi + 1 {
          let pw = 180 + rng.next_int(480)
          let ph = 180 + rng.next_int(400)
          let rot = (sc + batch_idx + pi) % 2 == 0
          parts.push({
            part: {
              id: "S\{sc}-B\{batch_idx}-P\{pi}",
              width: pw,
              height: ph,
              allow_rotate: rot,
            },
            material: mat,
            thickness: thick,
            grain: NoGrain,
          })
          sig.write_string("P\{pw}x\{ph}:\{rot},")
        }
      }
      orders.push({
        batch_id: "S\{sc}-ORD\{batch_idx}",
        parts,
        rules,
        remnant_trim: NoRetrim,
        recovery,
      })
    }
    seen_scenarios[sig.to_string()] = true

    // Evaluate all 3 stock strategies on identical initial inventory snapshot
    let strat_delivered : Array[Int32] = []
    let strat_new_area : Array[Int64] = []
    let strat_scrap : Array[Int64] = []

    for pair in stock_strategies {
      let (s_strat, metrics) = pair
      let work_inv = init_inv.clone()
      let seq_records : Array[@panelsaw.BatchRecord] = []
      let mut sc_deliv = 0
      let mut sc_new_area = 0L
      let mut sc_scrap = 0L

      for order in orders {
        metrics.total_runs = metrics.total_runs + 1
        let (plan, closing) = @panelsaw.plan_batch(
          work_inv,
          order,
          s_strat,
          VerticalFirst,
        )
        match plan.status {
          Complete | Partial => {
            if plan.status == Complete {
              metrics.complete_cnt = metrics.complete_cnt + 1
            } else {
              metrics.partial_cnt = metrics.partial_cnt + 1
            }
            let v = work_inv.commit_batch([], order, plan, closing)
            if !v.is_valid {
              metrics.replay_failed = metrics.replay_failed + 1
            }
            if v.area_balance_error != 0L {
              metrics.area_failed = metrics.area_failed + 1
            }
            seq_records.push({
              added_new_boards: [],
              order,
              plan,
              closing_inventory: closing,
            })
            metrics.new_board_area = metrics.new_board_area +
              plan.stats.consumed_new_board_area
            metrics.remnant_reuse_cnt = metrics.remnant_reuse_cnt +
              plan.stats.consumed_remnant_count
            metrics.remnant_reuse_area = metrics.remnant_reuse_area +
              plan.stats.consumed_remnant_area
            metrics.scrap_area = metrics.scrap_area + plan.stats.scrap_area
            metrics.kerf_loss = metrics.kerf_loss + plan.stats.kerf_loss
            sc_deliv = sc_deliv + plan.stats.delivered_part_count
            sc_new_area = sc_new_area + plan.stats.consumed_new_board_area
            sc_scrap = sc_scrap + plan.stats.scrap_area
          }
          NoPlanFound => {
            metrics.no_plan_cnt = metrics.no_plan_cnt + 1
            let v = @panelsaw.validate_batch_transition(
              work_inv,
              [],
              order,
              plan,
              closing,
            )
            assert_false(v.is_valid)
          }
          InvalidInput => metrics.replay_failed = metrics.replay_failed + 1
        }
      }

      // Verify end-to-end multi-batch sequence conservation
      if seq_records.length() > 0 {
        let seq_val = @panelsaw.validate_multi_batch_sequence(
          init_inv, seq_records,
        )
        if !seq_val.is_valid {
          metrics.replay_failed = metrics.replay_failed + 1
        }
        if seq_val.area_balance_error != 0L {
          metrics.area_failed = metrics.area_failed + 1
        }
      }

      strat_delivered.push(sc_deliv)
      strat_new_area.push(sc_new_area)
      strat_scrap.push(sc_scrap)
    }

    // Score helper: (delivered desc, new_area asc, scrap asc)
    let score_cmp = fn(i : Int32, j : Int32) -> Int32 {
      if strat_delivered[i] != strat_delivered[j] {
        strat_delivered[j].compare(strat_delivered[i])
      } else if strat_new_area[i] != strat_new_area[j] {
        strat_new_area[i].compare(strat_new_area[j])
      } else {
        strat_scrap[i].compare(strat_scrap[j])
      }
    }
    let c01 = score_cmp(0, 1) // NewStockFirst vs RemnantFirst
    let c02 = score_cmp(0, 2) // NewStockFirst vs BestFit
    let c12 = score_cmp(1, 2) // RemnantFirst vs BestFit

    if c01 > 0 {
      rem_beats_new = rem_beats_new + 1
    } else if c01 < 0 {
      new_beats_rem = new_beats_rem + 1
    }
    if c12 > 0 {
      best_beats_rem = best_beats_rem + 1
    } else if c12 < 0 {
      rem_beats_best = rem_beats_best + 1
    }

    if c01 == 0 && c02 == 0 && c12 == 0 {
      all_tie_scenarios = all_tie_scenarios + 1
    } else if c01 < 0 && c02 < 0 {
      new_strict_wins = new_strict_wins + 1
    } else if c01 > 0 && c12 < 0 {
      rem_strict_wins = rem_strict_wins + 1
    } else if c02 > 0 && c12 > 0 {
      best_strict_wins = best_strict_wins + 1
    }
  }

  // Assert uniqueness and zero validation / area conservation errors across all 720 runs
  assert_eq(seen_scenarios.length(), 120)
  for pair in stock_strategies {
    let (_, m) = pair
    assert_eq(m.total_runs, 240)
    assert_eq(m.complete_cnt + m.partial_cnt + m.no_plan_cnt, 240)
    assert_eq(m.replay_failed, 0)
    assert_eq(m.area_failed, 0)
    assert_true(m.complete_cnt > 0)
    assert_true(m.no_plan_cnt >= 6)
  }
  assert_true(m_rem.remnant_reuse_cnt > 0)
  assert_true(m_best.remnant_reuse_cnt > 0)
  assert_true(rem_beats_new > 0)
  assert_true(
    new_strict_wins + rem_strict_wins + best_strict_wins + all_tie_scenarios >=
    0,
  )
  assert_true(new_beats_rem >= 0 && best_beats_rem >= 0 && rem_beats_best >= 0)
}
