///|
test "joint history distinguishes constructive, contradictory and unresolved capacities" {
  let groups : Array[(Int64, Array[Int32])] = [
    (6L, [0, 1]),
    (5L, [0, 1]),
    (3L, [0, 1]),
    (2L, [0, 1]),
    (2L, [0, 1]),
    (2L, [0, 1]),
  ]
  assert_true(check_joint_history_capacity(groups, [10L, 10L]) is Fits)
  assert_true(joint_history_fits(groups, [10L, 10L], 0, [0]) is Unresolved)
  assert_true(joint_history_fits(groups, [10L, 10L], 0, [1]) is Unresolved)
  assert_true(
    check_joint_history_capacity([(6L, [0, 1]), (6L, [0, 1]), (6L, [0, 1])], [
      10L, 10L,
    ])
    is Impossible,
  )
  let capacities = [10L, 10L]
  for i in 0..<16 {
    capacities.push(1L)
    groups.push((1L, [i + 2]))
  }
  assert_true(check_joint_history_capacity(groups, capacities) is Unresolved)
  let simple : Array[(Int64, Array[Int32])] = []
  for _ in 0..<24 {
    simple.push((1L, [0, 1]))
  }
  assert_true(check_joint_history_capacity(simple, [12L, 12L]) is Fits)
}

///|
test "threshold count detects large impossible groups within their eligible slots" {
  let eight : Array[(Int64, Array[Int32])] = []
  for _ in 0..<9 {
    eight.push((70L, [0, 1, 2, 3, 4, 5, 6, 7]))
  }
  assert_true(
    check_joint_history_capacity(eight, [
      125L, 125L, 125L, 125L, 125L, 125L, 125L, 125L, 10000L,
    ])
    is Impossible,
  )
  let many : Array[(Int64, Array[Int32])] = [
    (300L, [0, 1]),
    (300L, [0, 1]),
    (300L, [0, 1]),
  ]
  for _ in 0..<18 {
    many.push((5L, [0, 1]))
  }
  assert_true(check_joint_history_capacity(many, [500L, 500L]) is Impossible)
}
