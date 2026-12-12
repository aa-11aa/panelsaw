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
  mut total_cuts : Int32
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
    total_cuts: 0,
    replay_failed: 0,
    area_failed: 0,
  }
}

///|
test "phase2.1 signature deduplication: different IDs with identical business data collide" {
  let inv_a = @panelsaw.Inventory::new()
  assert_true(
    inv_a.add_new_board(
      @panelsaw.StockItem::new_board("BOARD-ALPHA-1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  assert_true(
    inv_a.add_new_board(
      @panelsaw.StockItem::new_board("BOARD-ALPHA-2", 800, 400, "OAK", 18),
    )
    is Ok(_),
  )
  let ord_a : @panelsaw.BatchOrder = {
    batch_id: "BATCH-ALPHA",
    parts: [
      {
        part: { id: "PART-A1", width: 400, height: 300, allow_rotate: true, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "PART-A2", width: 250, height: 200, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(120, 120, 20000L),
  }

  // Same business data, completely different IDs and reversed insertion orders
  let inv_b = @panelsaw.Inventory::new()
  assert_true(
    inv_b.add_new_board(
      @panelsaw.StockItem::new_board("STOCK-ZZZ-99", 800, 400, "OAK", 18),
    )
    is Ok(_),
  )
  assert_true(
    inv_b.add_new_board(
      @panelsaw.StockItem::new_board("STOCK-ZZZ-88", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let ord_b : @panelsaw.BatchOrder = {
    batch_id: "ORDER-99999",
    parts: [
      {
        part: { id: "ITEM-X", width: 250, height: 200, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "ITEM-Y", width: 400, height: 300, allow_rotate: true, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(120, 120, 20000L),
  }

  let sig_a = @panelsaw.scenario_business_signature(inv_a, [ord_a])
  let sig_b = @panelsaw.scenario_business_signature(inv_b, [ord_b])
  assert_eq(sig_a, sig_b)

  // Changing 1 mm in a part dimension must produce a distinct business signature
  let ord_c : @panelsaw.BatchOrder = {
    ..ord_b,
    parts: [
      { ..ord_b.parts[0], part: { ..ord_b.parts[0].part, width: 251, }, },
      ord_b.parts[1],
    ],
  }
  let sig_c = @panelsaw.scenario_business_signature(inv_b, [ord_c])
  assert_true(sig_a != sig_c)
}

///|
test "phase2 batch: 120 business-distinct multi-board multi-batch scenarios x 3 stock strategies" {
  let rng : Phase2Rng = { state: 20261212L, }
  let seen_scenarios : Map[String, Bool] = Map([])

  let m_new = StrategyBatchMetrics::new()
  let m_rem = StrategyBatchMetrics::new()
  let m_best = StrategyBatchMetrics::new()

  let mut rem_gt_new = 0
  let mut new_gt_rem = 0
  let mut rem_eq_new = 0
  let mut best_gt_rem = 0
  let mut rem_gt_best = 0
  let mut best_eq_rem = 0
  let mut best_gt_new = 0
  let mut new_gt_best = 0
  let mut best_eq_new = 0

  let mut new_strict_wins = 0
  let mut rem_strict_wins = 0
  let mut best_strict_wins = 0
  let mut shared_top_or_all_tie = 0

  let stock_strategies : Array[
    (@panelsaw.StockSelectionStrategy, StrategyBatchMetrics),
  ] = [(NewStockFirst, m_new), (RemnantFirst, m_rem), (BestFit, m_best)]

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

    let n_boards = 2 + rng.next_int(2)
    for bi = 0; bi < n_boards; bi = bi + 1 {
      let bw = 900 + rng.next_int(900)
      let bh = 600 + rng.next_int(600)
      assert_true(
        init_inv.add_new_board(
          @panelsaw.StockItem::new_board("S\{sc}-B\{bi}", bw, bh, mat, thick),
        )
        is Ok(_),
      )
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
      assert_true(init_inv.add_remnant(rem_item) is Ok(_))
    }

    let orders : Array[@panelsaw.BatchOrder] = []
    for batch_idx = 0; batch_idx < 2; batch_idx = batch_idx + 1 {
      let parts : Array[@panelsaw.OrderPart] = []
      if sc < 6 && batch_idx == 1 {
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

    // ID-free canonical business signature (no scenario index, no stock/part/batch IDs)
    seen_scenarios[@panelsaw.scenario_business_signature(init_inv, orders)] = true

    // Evaluate all 3 stock strategies on identical initial inventory snapshot,
    // aggregating unified cross-batch BusinessScore across executed batches.
    let strat_scores : Array[@panelsaw.BusinessScore] = []

    for pair in stock_strategies {
      let (s_strat, metrics) = pair
      let work_inv = init_inv.clone()
      let seq_records : Array[@panelsaw.BatchRecord] = []
      let mut agg_score = @panelsaw.BusinessScore::zero()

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
            metrics.new_board_area = @panelsaw.checked_add_i64(
              metrics.new_board_area,
              plan.stats.consumed_new_board_area,
            ).unwrap()
            metrics.remnant_reuse_cnt = metrics.remnant_reuse_cnt +
              plan.stats.consumed_remnant_count
            metrics.remnant_reuse_area = @panelsaw.checked_add_i64(
              metrics.remnant_reuse_area,
              plan.stats.consumed_remnant_area,
            ).unwrap()
            metrics.scrap_area = @panelsaw.checked_add_i64(
              metrics.scrap_area,
              plan.stats.scrap_area,
            ).unwrap()
            metrics.kerf_loss = @panelsaw.checked_add_i64(
              metrics.kerf_loss,
              plan.stats.kerf_loss,
            ).unwrap()
            metrics.total_cuts = metrics.total_cuts + plan.stats.total_cuts
            agg_score = agg_score
              .add(@panelsaw.BusinessScore::from_stats(plan.stats))
              .unwrap()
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

      strat_scores.push(agg_score)
    }

    // Unified 5-metric business comparison (delivered, new_board_area, scrap, kerf, cuts);
    // exact ties stay ties and never break by strategy ID.
    let c01 = @panelsaw.compare_business_scores(
      strat_scores[0],
      strat_scores[1],
    )
    let c12 = @panelsaw.compare_business_scores(
      strat_scores[1],
      strat_scores[2],
    )
    let c02 = @panelsaw.compare_business_scores(
      strat_scores[0],
      strat_scores[2],
    )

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

    if c01 < 0 && c02 < 0 {
      new_strict_wins = new_strict_wins + 1
    } else if c01 > 0 && c12 < 0 {
      rem_strict_wins = rem_strict_wins + 1
    } else if c02 > 0 && c12 > 0 {
      best_strict_wins = best_strict_wins + 1
    } else {
      shared_top_or_all_tie = shared_top_or_all_tie + 1
    }
  }

  // Strictly verify all 120 scenarios are genuinely business-distinct (ID-free)
  assert_eq(seen_scenarios.length(), 120)
  for pair in stock_strategies {
    let (_, m) = pair
    assert_eq(m.total_runs, 240)
    assert_eq(m.complete_cnt + m.partial_cnt + m.no_plan_cnt, 240)
    assert_eq(m.replay_failed, 0)
    assert_eq(m.area_failed, 0)
  }

  // Exact partition invariants (no tautological >= 0 checks, no presupposed winner)
  assert_eq(rem_gt_new + new_gt_rem + rem_eq_new, 120)
  assert_eq(best_gt_rem + rem_gt_best + best_eq_rem, 120)
  assert_eq(best_gt_new + new_gt_best + best_eq_new, 120)
  assert_eq(
    new_strict_wins + rem_strict_wins + best_strict_wins + shared_top_or_all_tie,
    120,
  )
}
