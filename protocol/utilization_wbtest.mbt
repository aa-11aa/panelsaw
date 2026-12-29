///|
test "exact report ratios across every basis point, including very large totals" {
  // For total = 10000*q + 1, the first numerator yielding k basis
  // points is k*q + 1 for every k from 1 to 10000.
  let q = 800_000_000_000_000L
  let total = 10_000L * q + 1L
  for k in 1..<=10_000 {
    let bps = k.to_int64()
    let before = bps * q
    assert_eq(report_utilization_bps(before, total), Some(bps - 1L))
    assert_eq(report_utilization_bps(before + 1L, total), Some(bps))
  }
  let limit = @panelsaw.MAX_SAFE_AREA
  assert_eq(report_utilization_bps(limit, limit), Some(10_000L))
  assert_eq(report_utilization_bps(0L, limit), Some(0L))
  assert_eq(report_utilization_bps(1L, 3L), Some(3333L))
  assert_eq(report_utilization_bps(0L, 0L), None)
  assert_eq(report_utilization_bps(-1L, 1L), None)
  assert_eq(report_utilization_bps(2L, 1L), None)
  assert_eq(report_utilization_bps(1L, limit + 1L), None)
}
