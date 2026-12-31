///|
/// Quantitative metrics row for one strategy in a strategy comparison report.
/// Utilization and remnant_reuse_rate are None (encoded as JSON null) when denominator is 0.
#derive(Eq, Debug)
pub(all) struct StrategyMetricsRow {
  strategy_id : String
  stock_strategy : @panelsaw.StockSelectionStrategy
  cut_strategy : @panelsaw.PlanStrategy
  rank : Int32
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  delivered_parts_area : Int64
  processed_material_area : Int64
  external_input_material_area : Int64
  single_batch_utilization_bps : Int64?
  cross_batch_utilization_bps : Int64?
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  total_cuts : Int32
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  opening_available_remnant_area : Int64
  consumed_opening_remnant_area : Int64
  remnant_reuse_rate_bps : Int64?
  is_valid : Bool
  area_balance_error : Int64
}

///|
pub extend StrategyMetricsRow with Eq::{equal, not_equal}

///|
pub extend StrategyMetricsRow with @debug.Debug::{to_repr}

///|
/// Per-batch summary inside a cross-batch strategy comparison entry.
pub(all) struct CrossBatchStepMetric {
  batch_id : String
  status : @panelsaw.PlanStatus
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  delivered_parts_area : Int64
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  recovered_remnant_area : Int64
  total_cuts : Int32
  single_batch_utilization_bps : Int64?
}

///|
/// Cumulative cross-batch strategy comparison row.
pub(all) struct CrossBatchStrategyRow {
  rank : Int32
  strategy_id : String
  stock_strategy : @panelsaw.StockSelectionStrategy
  cut_strategy : @panelsaw.PlanStrategy
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  delivered_parts_area : Int64
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  processed_material_area : Int64
  external_input_material_area : Int64
  cross_batch_utilization_bps : Int64?
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  total_cuts : Int32
  is_valid : Bool
  area_balance_error : Int64
  planned_batch_count : Int32
  executed_batch_count : Int32
  aborted : Bool
  failed_batch_id : String?
  skipped_batch_ids : Array[String]
  abort_reason : String?
  batches : Array[CrossBatchStepMetric]
}

///|
/// Full cross-batch multi-strategy comparison result.
pub(all) struct CrossBatchComparisonResult {
  batch_count : Int32
  best_strategy_id : String?
  rows : Array[CrossBatchStrategyRow]
}

///|
fn strategy_label(
  ss : @panelsaw.StockSelectionStrategy,
  cs : @panelsaw.PlanStrategy,
) -> String {
  let s_str = match ss {
    NewStockFirst => "NewStockFirst"
    RemnantFirst => "RemnantFirst"
    BestFit => "BestFit"
  }
  let c_str = match cs {
    VerticalFirst => "VerticalFirst"
    HorizontalFirst => "HorizontalFirst"
  }
  "\{s_str}+\{c_str}"
}

///|
/// A valid cumulative area may fit while its product with 10,000 does not.
/// Keep the checked arithmetic API unchanged and compute such report ratios
/// by comparing delivered against ceil(candidate * total / 10,000).
fn report_utilization_bps(delivered : Int64, total : Int64) -> Int64? {
  if total <= 0L ||
    delivered < 0L ||
    delivered > total ||
    total > @panelsaw.MAX_SAFE_AREA {
    return None
  }
  if @panelsaw.checked_util_bps(delivered, total) is Some(bps) {
    return Some(bps)
  }
  let scale = 10_000L
  let quotient = total / scale
  let remainder = total % scale
  let mut low = 0L
  let mut high = scale
  while low < high {
    let mid = (low + high + 1L) / 2L
    // The whole threshold is at most total. The remainder product is below 10^8.
    let threshold = mid * quotient + (mid * remainder + scale - 1L) / scale
    if delivered >= threshold {
      low = mid
    } else {
      high = mid - 1L
    }
  }
  Some(low)
}

///|
/// Independently run NewStockFirst, RemnantFirst, and BestFit on identical
/// clones of `doc.initial_inventory` across the full multi-batch sequence.
/// Intermediate recycled remnants are NEVER double-counted in
/// `external_input_material_area` when computing `cross_batch_utilization`.
pub fn compare_cross_batch_strategies(
  doc : CrossBatchOrderDoc,
  cut_strategy : @panelsaw.PlanStrategy,
) -> CrossBatchComparisonResult {
  compare_cross_batch_with_details(doc, cut_strategy, fn(_, _, _) { () })
}

///|
/// The Web bridge renders each selected ledger as it is evaluated. Keep the
/// three simulations and their ranking identical to the CLI summary.
#internal(sequence, "Stream selected ledgers to the Web bridge")
pub fn compare_cross_batch_with_details(
  doc : CrossBatchOrderDoc,
  cut_strategy : @panelsaw.PlanStrategy,
  render : (
    Array[@panelsaw.BatchRecord],
    @panelsaw.BatchValidationResult,
    CrossBatchStrategyRow,
  ) -> Unit,
) -> CrossBatchComparisonResult {
  let seen_batches : Map[String, Bool] = Map([])
  for b in doc.batches {
    if seen_batches.contains(b.order.batch_id) {
      return {
        batch_count: doc.batches.length(),
        best_strategy_id: None,
        rows: [],
      }
    }
    seen_batches[b.order.batch_id] = true
  }
  let stock_strategies : Array[@panelsaw.StockSelectionStrategy] = [
    NewStockFirst,
    RemnantFirst,
    BestFit,
  ]

  let rows = []
  for ss in stock_strategies {
    let (records, validation, row) = execute_cross_batch(doc, ss, cut_strategy)
    render(records, validation, row)
    rows.push(row)
  }
  rank_cross_batch_rows(doc.batches.length(), rows)
}

///|
/// Summarize only the selected ledger. CLI and Web replay these same records.
/// A failed attempt stays visible in the diagnostics but does not consume stock.
#internal(sequence, "Shared by the CLI and Web frontends")
pub fn execute_cross_batch(
  doc : CrossBatchOrderDoc,
  ss : @panelsaw.StockSelectionStrategy,
  cut_strategy : @panelsaw.PlanStrategy,
) -> (
  Array[@panelsaw.BatchRecord],
  @panelsaw.BatchValidationResult,
  CrossBatchStrategyRow,
) {
  let (recs, seq_val, aborted) = @panelsaw.plan_batch_sequence(
    doc.initial_inventory,
    doc.batches.map(fn(batch) { (batch.added_new_boards, batch.order) }),
    ss,
    cut_strategy,
  )
  let step_metrics : Array[CrossBatchStepMetric] = []

  let mut tot_delivered_cnt = 0
  let mut tot_unplaced_cnt = 0
  let mut tot_new_cnt = 0
  let mut tot_new_area = 0L
  let mut tot_rem_cnt = 0
  let mut tot_rem_area = 0L
  let mut tot_parts_area = 0L
  let mut tot_kerf = 0L
  let mut tot_trim = 0L
  let mut tot_scrap = 0L
  let mut tot_cuts = 0
  let mut ext_input_area = 0L
  // New boards are counted on consumption. Only remnants present at
  // the start of this window can contribute additional external area.
  let opening_remnants : Map[String, Int64] = Map([])
  for item in doc.initial_inventory.items {
    if item.kind == ReusableRemnant && item.status == Available {
      opening_remnants[item.id] = @panelsaw.stock_area(item)
    }
  }
  let mut failed_batch_id : String? = None
  let skipped_batch_ids : Array[String] = []
  let mut abort_reason : String? = None

  for b_idx, b in recs {
    let plan = b.plan
    let failed = aborted && b_idx + 1 == recs.length()
    let st = plan.stats
    tot_delivered_cnt = tot_delivered_cnt + st.delivered_part_count
    tot_unplaced_cnt = tot_unplaced_cnt + st.unplaced_part_count
    tot_new_cnt = tot_new_cnt + st.consumed_new_board_count
    tot_new_area = tot_new_area + st.consumed_new_board_area
    tot_rem_cnt = tot_rem_cnt + st.consumed_remnant_count
    tot_rem_area = tot_rem_area + st.consumed_remnant_area
    tot_parts_area = tot_parts_area + st.delivered_parts_area
    tot_kerf = tot_kerf + st.kerf_loss
    tot_trim = tot_trim + st.trim_loss
    tot_scrap = tot_scrap + st.scrap_area
    tot_cuts = tot_cuts + st.total_cuts

    let batch_proc = st.consumed_new_board_area + st.consumed_remnant_area
    step_metrics.push({
      batch_id: b.order.batch_id,
      status: plan.status,
      delivered_part_count: st.delivered_part_count,
      unplaced_part_count: st.unplaced_part_count,
      consumed_new_board_count: st.consumed_new_board_count,
      consumed_new_board_area: st.consumed_new_board_area,
      consumed_remnant_count: st.consumed_remnant_count,
      consumed_remnant_area: st.consumed_remnant_area,
      delivered_parts_area: st.delivered_parts_area,
      kerf_loss: st.kerf_loss,
      trim_loss: st.trim_loss,
      scrap_area: st.scrap_area,
      recovered_remnant_area: st.recovered_remnant_area,
      total_cuts: st.total_cuts,
      single_batch_utilization_bps: report_utilization_bps(
        st.delivered_parts_area,
        batch_proc,
      ),
    })

    if !failed {
      ext_input_area = ext_input_area + st.consumed_new_board_area
      for asgn in plan.assignments {
        if opening_remnants.get(asgn.stock_id) is Some(area) {
          ext_input_area = ext_input_area + area
          opening_remnants.remove(asgn.stock_id)
        }
      }
    }
    if failed {
      failed_batch_id = Some(b.order.batch_id)
      abort_reason = Some(
        if plan.status == InvalidInput {
          match plan.input_issues.get(0) {
            Some(issue) if issue.code == HistoryCapacityUnresolved =>
              "HistoryCapacityUnresolved: batch \{b.order.batch_id} needs more stock lineage to verify capacity within the search budget. Infeasibility is unproven."
            Some(issue) if issue.code == ParentChildrenAreaExceeded =>
              "ParentChildrenAreaExceeded: batch \{b.order.batch_id} has a proven inventory capacity conflict."
            Some(issue) if issue.code == RemnantExceedsParent =>
              "RemnantExceedsParent: batch \{b.order.batch_id} violates parent stock dimensions."
            _ => "Batch \{b.order.batch_id} has invalid input."
          }
        } else if plan.status == NoPlanFound {
          "Batch \{b.order.batch_id} found no feasible cutting plan for current stock; remaining batches skipped."
        } else {
          "Batch \{b.order.batch_id} failed independent validation commit; remaining batches skipped."
        },
      )
      for rem_idx = b_idx + 1
          rem_idx < doc.batches.length()
          rem_idx = rem_idx + 1 {
        skipped_batch_ids.push(doc.batches[rem_idx].order.batch_id)
      }
      break
    }
  }
  let sid = strategy_label(ss, cut_strategy)
  let proc_area = tot_new_area + tot_rem_area
  let metrics : CrossBatchStrategyRow = {
    rank: 0,
    strategy_id: sid,
    stock_strategy: ss,
    cut_strategy,
    delivered_part_count: tot_delivered_cnt,
    unplaced_part_count: tot_unplaced_cnt,
    consumed_new_board_count: tot_new_cnt,
    consumed_new_board_area: tot_new_area,
    delivered_parts_area: tot_parts_area,
    consumed_remnant_count: tot_rem_cnt,
    consumed_remnant_area: tot_rem_area,
    processed_material_area: proc_area,
    external_input_material_area: ext_input_area,
    cross_batch_utilization_bps: report_utilization_bps(
      tot_parts_area, ext_input_area,
    ),
    kerf_loss: tot_kerf,
    trim_loss: tot_trim,
    scrap_area: tot_scrap,
    total_cuts: tot_cuts,
    is_valid: seq_val.is_valid,
    area_balance_error: seq_val.area_balance_error,
    planned_batch_count: doc.batches.length(),
    executed_batch_count: step_metrics.length(),
    aborted,
    failed_batch_id,
    skipped_batch_ids,
    abort_reason,
    batches: step_metrics,
  }
  (recs, seq_val, metrics)
}

///|
/// Preserve the existing ranking without planning each strategy a second time.
fn rank_cross_batch_rows(
  batch_count : Int32,
  unsorted : Array[CrossBatchStrategyRow],
) -> CrossBatchComparisonResult {
  let scores : Array[@panelsaw.BusinessScore] = []
  for row in unsorted {
    scores.push({
      delivered_part_count: row.delivered_part_count,
      consumed_new_board_area: row.consumed_new_board_area,
      scrap_area: row.scrap_area,
      kerf_loss: row.kerf_loss,
      total_cuts: row.total_cuts,
    })
  }
  // Deterministic ranking using accepted BusinessScore + valid-first + strategy_id tie-break
  let order : Array[Int32] = []
  for i = 0; i < unsorted.length(); i = i + 1 {
    order.push(i)
  }
  for i = 0; i < order.length(); i = i + 1 {
    let mut best = i
    for j = i + 1; j < order.length(); j = j + 1 {
      let a = order[best]
      let b = order[j]
      let ra = unsorted[a]
      let rb = unsorted[b]
      let better = if rb.is_valid && !ra.is_valid {
        true
      } else if !rb.is_valid && ra.is_valid {
        false
      } else {
        let cmp_s = @panelsaw.compare_business_scores(scores[b], scores[a])
        if cmp_s < 0 {
          true
        } else if cmp_s > 0 {
          false
        } else {
          rb.strategy_id < ra.strategy_id
        }
      }
      if better {
        best = j
      }
    }
    if best != i {
      let tmp = order[i]
      order[i] = order[best]
      order[best] = tmp
    }
  }

  let ranked : Array[CrossBatchStrategyRow] = []
  for r = 0; r < order.length(); r = r + 1 {
    let row = unsorted[order[r]]
    ranked.push({ ..row, rank: r + 1, })
  }
  let best_id : String? = if ranked.length() > 0 &&
    ranked[0].is_valid &&
    !ranked[0].aborted &&
    ranked[0].delivered_part_count > 0 {
    Some(ranked[0].strategy_id)
  } else {
    None
  }
  { batch_count, best_strategy_id: best_id, rows: ranked, }
}

///|
/// Encode a CrossBatchComparisonResult (`kind = "cross_batch_strategy_comparison"`).
pub fn encode_cross_batch_strategy_comparison(
  cmp : CrossBatchComparisonResult,
) -> JsonVal {
  let rows_json = cmp.rows.map(fn(r) {
    let b_json = r.batches.map(fn(bm) {
      JObject([
        ("batch_id", JString(bm.batch_id)),
        ("status", encode_plan_status(bm.status)),
        ("delivered_part_count", encode_i32(bm.delivered_part_count)),
        ("unplaced_part_count", encode_i32(bm.unplaced_part_count)),
        ("consumed_new_board_count", encode_i32(bm.consumed_new_board_count)),
        (
          "consumed_new_board_area",
          encode_i64_string(bm.consumed_new_board_area),
        ),
        ("consumed_remnant_count", encode_i32(bm.consumed_remnant_count)),
        ("consumed_remnant_area", encode_i64_string(bm.consumed_remnant_area)),
        ("delivered_parts_area", encode_i64_string(bm.delivered_parts_area)),
        ("kerf_loss", encode_i64_string(bm.kerf_loss)),
        ("trim_loss", encode_i64_string(bm.trim_loss)),
        ("scrap_area", encode_i64_string(bm.scrap_area)),
        ("recovered_remnant_area", encode_i64_string(bm.recovered_remnant_area)),
        ("total_cuts", encode_i32(bm.total_cuts)),
        (
          "single_batch_utilization",
          encode_opt_ratio_bps(bm.single_batch_utilization_bps),
        ),
      ])
    })
    JObject([
      ("rank", encode_i32(r.rank)),
      ("strategy_id", JString(r.strategy_id)),
      ("stock_strategy", encode_stock_strategy(r.stock_strategy)),
      ("cut_strategy", encode_plan_strategy(r.cut_strategy)),
      ("delivered_part_count", encode_i32(r.delivered_part_count)),
      ("unplaced_part_count", encode_i32(r.unplaced_part_count)),
      ("consumed_new_board_count", encode_i32(r.consumed_new_board_count)),
      ("consumed_new_board_area", encode_i64_string(r.consumed_new_board_area)),
      ("delivered_parts_area", encode_i64_string(r.delivered_parts_area)),
      ("consumed_remnant_count", encode_i32(r.consumed_remnant_count)),
      ("consumed_remnant_area", encode_i64_string(r.consumed_remnant_area)),
      ("processed_material_area", encode_i64_string(r.processed_material_area)),
      (
        "external_input_material_area",
        encode_i64_string(r.external_input_material_area),
      ),
      (
        "cross_batch_utilization",
        encode_opt_ratio_bps(r.cross_batch_utilization_bps),
      ),
      ("kerf_loss", encode_i64_string(r.kerf_loss)),
      ("trim_loss", encode_i64_string(r.trim_loss)),
      ("scrap_area", encode_i64_string(r.scrap_area)),
      ("total_cuts", encode_i32(r.total_cuts)),
      ("is_valid", JBool(r.is_valid)),
      ("area_balance_error", encode_i64_string(r.area_balance_error)),
      ("planned_batch_count", encode_i32(r.planned_batch_count)),
      ("executed_batch_count", encode_i32(r.executed_batch_count)),
      ("aborted", JBool(r.aborted)),
      (
        "failed_batch_id",
        match r.failed_batch_id {
          Some(s) => JString(s)
          None => JNull
        },
      ),
      (
        "skipped_batch_ids",
        JArray(r.skipped_batch_ids.map(fn(s) { JString(s) })),
      ),
      (
        "abort_reason",
        match r.abort_reason {
          Some(s) => JString(s)
          None => JNull
        },
      ),
      ("batches", JArray(b_json)),
    ])
  })
  let best_id : JsonVal = match cmp.best_strategy_id {
    Some(s) => JString(s)
    None => JNull
  }
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cross_batch_strategy_comparison")),
    ("batch_count", encode_i32(cmp.batch_count)),
    ("best_strategy_id", best_id),
    (
      "ranking_rule",
      JString(
        "valid-first (sequence), BusinessScore(delivered desc, new_board_area asc, scrap asc, kerf asc, cuts asc), strategy_id asc (MoonBit string order)",
      ),
    ),
    ("strategies", JArray(rows_json)),
  ])
}

///|
/// Format basis points [0..10000] as a clean decimal ratio string (e.g. 7523 -> "0.7523")
/// or JNull when None (denominator == 0).
fn encode_opt_ratio_bps(bps : Int64?) -> JsonVal {
  match bps {
    None => JNull
    Some(v) => {
      let whole = v / 10000L
      let frac = v % 10000L
      let f_str = if frac < 10L {
        "000\{frac}"
      } else if frac < 100L {
        "00\{frac}"
      } else if frac < 1000L {
        "0\{frac}"
      } else {
        "\{frac}"
      }
      JString("\{whole}.\{f_str}")
    }
  }
}

///|
/// Compute quantitative metrics rows for a single-batch StrategyComparisonResult.
/// - single_batch_utilization = delivered_parts_area / (consumed_new_board_area + consumed_remnant_area)
/// - remnant_reuse_rate = consumed_opening_remnant_area / opening_available_remnant_area
///   (strictly excludes remnants newly produced in the same batch from the numerator)
pub fn build_comparison_metrics(
  opening_inventory : @panelsaw.Inventory,
  cmp : @panelsaw.StrategyComparisonResult,
) -> Array[StrategyMetricsRow] {
  let opening_rem_ids : Map[String, Int64] = Map([])
  let mut opening_rem_total = 0L
  for item in opening_inventory.items {
    if item.kind == ReusableRemnant && item.status == Available {
      let a = @panelsaw.stock_area(item)
      opening_rem_ids[item.id] = a
      opening_rem_total = opening_rem_total + a
    }
  }

  let rows : Array[StrategyMetricsRow] = []
  for rank_idx = 0
      rank_idx < cmp.ranked_indices.length()
      rank_idx = rank_idx + 1 {
    let idx = cmp.ranked_indices[rank_idx]
    let entry = cmp.entries[idx]
    let st = entry.plan.stats
    let processed = st.consumed_new_board_area + st.consumed_remnant_area
    let single_util = report_utilization_bps(st.delivered_parts_area, processed)

    // Sum ONLY opening available remnants actually consumed in this batch
    let mut consumed_opening_rem = 0L
    for asgn in entry.plan.assignments {
      match opening_rem_ids.get(asgn.stock_id) {
        Some(a) => consumed_opening_rem = consumed_opening_rem + a
        None => ()
      }
    }
    let reuse_rate = if opening_rem_total > 0L {
      report_utilization_bps(consumed_opening_rem, opening_rem_total)
    } else {
      None
    }

    rows.push({
      strategy_id: entry.strategy_id,
      stock_strategy: entry.stock_strategy,
      cut_strategy: entry.cut_strategy,
      rank: rank_idx + 1,
      delivered_part_count: st.delivered_part_count,
      unplaced_part_count: st.unplaced_part_count,
      consumed_new_board_count: st.consumed_new_board_count,
      consumed_new_board_area: st.consumed_new_board_area,
      delivered_parts_area: st.delivered_parts_area,
      processed_material_area: processed,
      external_input_material_area: st.consumed_new_board_area +
      consumed_opening_rem,
      single_batch_utilization_bps: single_util,
      cross_batch_utilization_bps: report_utilization_bps(
        st.delivered_parts_area,
        st.consumed_new_board_area + consumed_opening_rem,
      ),
      kerf_loss: st.kerf_loss,
      trim_loss: st.trim_loss,
      scrap_area: st.scrap_area,
      total_cuts: st.total_cuts,
      consumed_remnant_count: st.consumed_remnant_count,
      consumed_remnant_area: st.consumed_remnant_area,
      opening_available_remnant_area: opening_rem_total,
      consumed_opening_remnant_area: consumed_opening_rem,
      remnant_reuse_rate_bps: reuse_rate,
      is_valid: entry.validation.is_valid,
      area_balance_error: entry.validation.area_balance_error,
    })
  }
  rows
}

///|
/// Encode a StrategyComparisonResult + quantitative metrics (`kind = "strategy_comparison"`).
pub fn encode_strategy_comparison(
  opening_inventory : @panelsaw.Inventory,
  cmp : @panelsaw.StrategyComparisonResult,
) -> JsonVal {
  let rows = build_comparison_metrics(opening_inventory, cmp)
  let rows_json = rows.map(fn(r) {
    JObject([
      ("rank", encode_i32(r.rank)),
      ("strategy_id", JString(r.strategy_id)),
      ("stock_strategy", encode_stock_strategy(r.stock_strategy)),
      ("cut_strategy", encode_plan_strategy(r.cut_strategy)),
      ("delivered_part_count", encode_i32(r.delivered_part_count)),
      ("unplaced_part_count", encode_i32(r.unplaced_part_count)),
      ("consumed_new_board_count", encode_i32(r.consumed_new_board_count)),
      ("consumed_new_board_area", encode_i64_string(r.consumed_new_board_area)),
      ("delivered_parts_area", encode_i64_string(r.delivered_parts_area)),
      ("processed_material_area", encode_i64_string(r.processed_material_area)),
      (
        "external_input_material_area",
        encode_i64_string(r.external_input_material_area),
      ),
      (
        "single_batch_utilization",
        encode_opt_ratio_bps(r.single_batch_utilization_bps),
      ),
      (
        "cross_batch_utilization",
        encode_opt_ratio_bps(r.cross_batch_utilization_bps),
      ),
      ("kerf_loss", encode_i64_string(r.kerf_loss)),
      ("trim_loss", encode_i64_string(r.trim_loss)),
      ("scrap_area", encode_i64_string(r.scrap_area)),
      ("total_cuts", encode_i32(r.total_cuts)),
      ("consumed_remnant_count", encode_i32(r.consumed_remnant_count)),
      ("consumed_remnant_area", encode_i64_string(r.consumed_remnant_area)),
      (
        "opening_available_remnant_area",
        encode_i64_string(r.opening_available_remnant_area),
      ),
      (
        "consumed_opening_remnant_area",
        encode_i64_string(r.consumed_opening_remnant_area),
      ),
      ("remnant_reuse_rate", encode_opt_ratio_bps(r.remnant_reuse_rate_bps)),
      ("is_valid", JBool(r.is_valid)),
      ("area_balance_error", encode_i64_string(r.area_balance_error)),
    ])
  })
  let best_id : JsonVal = match cmp.best_index {
    Some(i) => JString(cmp.entries[i].strategy_id)
    None => JNull
  }
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("strategy_comparison")),
    ("batch_id", JString(cmp.batch_id)),
    ("best_strategy_id", best_id),
    (
      "ranking_rule",
      JString(
        "valid-first (complete or partial), BusinessScore(delivered desc, new_board_area asc, scrap asc, kerf asc, cuts asc), strategy_id asc (MoonBit string order)",
      ),
    ),
    ("strategies", JArray(rows_json)),
  ])
}
