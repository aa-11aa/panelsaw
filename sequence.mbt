///|
/// One isolated simulation of every requested batch. A failed commit remains
/// in the diagnostic snapshot. Its closing stock is never used by a later batch.
fn simulate_sequence(
  opening : Inventory,
  batches : Array[(Array[StockItem], BatchOrder)],
  stock : StockSelectionStrategy,
  cut : PlanStrategy,
  reserved : Array[String],
  pairs : PairSearch,
) -> (Array[BatchRecord], BatchValidationResult, Bool) {
  let working = opening.clone()
  let records : Array[BatchRecord] = []
  let mut aborted = false
  for entry in batches {
    let (added_new_boards, order) = entry
    let (plan, closing_inventory) = plan_batch_with_pairs(
      working, added_new_boards, order, stock, cut, reserved, pairs,
    )
    let committed = working.commit_batch(
      added_new_boards, order, plan, closing_inventory,
    )
    records.push({ added_new_boards, order, plan, closing_inventory, })
    if !committed.is_valid {
      aborted = true
      break
    }
  }
  (records, validate_multi_batch_sequence(opening, records), aborted)
}

///|
/// An unsuccessful batch is diagnostic only. For a stock shortage, the
/// committed prefix can still be compared, but only after independent replay.
fn comparable_score(
  opening : Inventory,
  run : (Array[BatchRecord], BatchValidationResult, Bool),
) -> BusinessScore? {
  let (records, validation, aborted) = run
  let checked = if validation.is_valid {
    validation
  } else {
    guard aborted &&
      records.last() is Some({ plan: { status: NoPlanFound, .. }, .. }) &&
      validation.issues is [{ code: InvalidBatchPlanStatus, .. }, ..] else {
      return None
    }
    validate_multi_batch_sequence(
      opening,
      records[:records.length() - 1].to_owned(),
    )
  }
  guard checked.is_valid && checked.recomputed_stats is Some(stats) else {
    return None
  }
  Some(BusinessScore::from_stats(stats))
}

///|
/// Prefer a fully validated ledger to a diagnostic snapshot. When both
/// attempts fail, keep input and integrity errors ahead of a stock shortage.
/// Only a tie between two shortages is decided using their committed prefixes.
fn select_sequence(
  opening : Inventory,
  batches : Array[(Array[StockItem], BatchOrder)],
  stock : StockSelectionStrategy,
  cut : PlanStrategy,
  reserved : Array[String],
) -> (Array[BatchRecord], BatchValidationResult, Bool) {
  let pairs : PairSearch = { enabled: true, used: false, }
  let paired = simulate_sequence(opening, batches, stock, cut, reserved, pairs)
  if !pairs.used {
    return paired
  }
  guard comparable_score(opening, paired) is Some(current) else {
    return paired
  }
  let greedy = simulate_sequence(opening, batches, stock, cut, reserved, {
    enabled: false,
    used: false,
  })
  if paired.1.is_valid != greedy.1.is_valid {
    return if paired.1.is_valid { paired } else { greedy }
  }
  guard comparable_score(opening, greedy) is Some(other) else {
    // Prefer a definite input or validation error over a shortage.
    return if paired.1.is_valid { paired } else { greedy }
  }
  if compare_business_scores(other, current) < 0 {
    greedy
  } else {
    paired
  }
}

///|
/// Evaluate the requested strategy on isolated inventory snapshots. The
/// last flag records a refused transition, distinct from aggregate validation.
#internal(sequence, "For the protocol's cross-batch order execution")
pub fn plan_batch_sequence(
  opening : Inventory,
  batches : Array[(Array[StockItem], BatchOrder)],
  stock : StockSelectionStrategy,
  cut : PlanStrategy,
) -> (Array[BatchRecord], BatchValidationResult, Bool) {
  let reserved = []
  for entry in batches {
    for board in entry.0 {
      reserved.push(board.id)
    }
  }
  select_sequence(opening, batches, stock, cut, reserved)
}
