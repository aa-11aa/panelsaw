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
  assert_false(greedy_history_fits(groups, capacities))
  assert_true(greedy_history_fits(groups, capacities, spread=true))
  assert_true(check_joint_history_capacity(groups, capacities) is Fits)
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

///|
test "history threshold assignment agrees with independent mixed-dimension two-slot enumeration" {
  let shapes = [(2, 4), (4, 2), (6, 4), (4, 6), (5, 6), (5, 5)]
  for a in shapes {
    for b in shapes {
      for c in shapes {
        let boxes = [a, b, c]
        let groups : Array[HistoricalFootprint] = []
        for i, size in boxes {
          let (w, h) = size
          let slots : Array[Int32] = []
          if w <= 5 && h <= 10 {
            slots.push(0)
          }
          if w <= 10 && h <= 5 {
            slots.push(1)
          }
          groups.push({
            id: "G\{i}",
            area: (w * h).to_int64(),
            width: w,
            height: h,
            carrier_area: 0L,
            carrier_width: 0,
            carrier_height: 0,
            carriers: [],
            slot: if slots.length() == 1 {
              Some(slots[0])
            } else {
              None
            },
            slots,
          })
        }
        // Try every assignment of three rectangles to independently named
        // slots. This oracle does not use the threshold sweep or its masks.
        let mut feasible = false
        for x in 0..<=1 {
          for y in 0..<=1 {
            for z in 0..<=1 {
              let choices = [x, y, z]
              let used = [0, 0]
              let mut dimensions_fit = true
              for i, size in boxes {
                let (w, h) = size
                let slot = choices[i]
                if (slot == 0 && (w > 5 || h > 10)) ||
                  (slot == 1 && (w > 10 || h > 5)) {
                  dimensions_fit = false
                }
                used[slot] = used[slot] + w * h
              }
              if dimensions_fit && used[0] <= 40 && used[1] <= 40 {
                feasible = true
              }
            }
          }
        }
        for order in [groups, groups.rev()] {
          let result = historical_scope_thresholds(order, [40L, 40L], 80L)
          assert_false(result is Unresolved)
          assert_eq(result is Fits, feasible)
        }
      }
    }
  }
}

///|
test "width threshold proves non-nesting with unequal areas and permits nesting at endpoints" {
  let larger : HistoricalFootprint = {
    id: "large",
    area: 90L,
    width: 8,
    height: 10,
    carrier_area: 70L,
    carrier_width: 7,
    carrier_height: 10,
    carriers: [(70L, 7, 10)],
    slot: Some(0),
    slots: [0],
  }
  let smaller : HistoricalFootprint = {
    id: "small",
    area: 40L,
    width: 8,
    height: 5,
    carrier_area: 15L,
    carrier_width: 3,
    carrier_height: 5,
    carriers: [(15L, 3, 5)],
    slot: Some(0),
    slots: [0],
  }
  assert_true(
    historical_scope_thresholds([larger, smaller], [120L], 120L) is Impossible,
  )
  let can_nest = { ..larger, carrier_width: 8, carriers: [(70L, 8, 10)], }
  assert_true(
    historical_scope_thresholds([can_nest, smaller], [120L], 120L) is Fits,
  )
}

///|
test "large historical threshold without a constructive assignment remains unresolved" {
  let groups : Array[HistoricalFootprint] = []
  let capacities = [20L, 20L]
  for i, area in [9L, 8L, 7L, 5L, 5L, 4L, 2L] {
    groups.push({
      id: "L\{i}",
      area,
      width: area.to_int(),
      height: 1,
      carrier_area: 0L,
      carrier_width: 0,
      carrier_height: 0,
      carriers: [],
      slot: None,
      slots: [0, 1],
    })
  }
  for i in 0..<16 {
    capacities.push(1L)
    groups.push({
      id: "S\{i}",
      area: 1L,
      width: 1,
      height: 1,
      carrier_area: 0L,
      carrier_width: 0,
      carrier_height: 0,
      carriers: [],
      slot: Some(i + 2),
      slots: [i + 2],
    })
  }
  // The small groups do not help the first seven. A placement exists
  // (9+7+4 and 8+5+5+2), but neither greedy pass finds it.
  assert_true(
    historical_scope_thresholds(groups, capacities, 56L) is Unresolved,
  )
}

///|
test "joint carrier sweep keeps dimensions and area on a single consumed child" {
  let parent : HistoricalFootprint = {
    id: "PA",
    area: 6800L,
    width: 80,
    height: 100,
    carrier_area: 4800L,
    carrier_width: 80,
    carrier_height: 100,
    carriers: [(4800L, 80, 60), (2000L, 20, 100)],
    slot: Some(0),
    slots: [0],
  }
  for
    (width, height, fits) in [
      (65, 70, false),
      (60, 80, false),
      (80, 60, true),
      (65, 60, true),
    ] {
    let area = (width * height).to_int64()
    let child : HistoricalFootprint = {
      id: "PB",
      area,
      width,
      height,
      carrier_area: 0L,
      carrier_width: 0,
      carrier_height: 0,
      carriers: [],
      slot: Some(0),
      slots: [0],
    }
    assert_eq(parent.can_carry(area, width, height), fits)
    assert_eq(
      historical_scope_thresholds([parent, child], [10000L, 20000L], 30000L)
      is Fits,
      fits,
    )
    assert_eq(
      historical_scope_thresholds([parent, child], [10000L], 10000L) is Fits,
      fits,
    )
  }
}

///|
test "weighted stock antichain agrees with exhaustive four-item subsets" {
  let shapes : Array[StockItem] = []
  for width in 1..<=3 {
    for height in 1..<=3 {
      shapes.push(StockItem::new_board("B", width, height, "OAK", 18))
    }
  }
  for a in shapes {
    for b in shapes {
      for c in shapes {
        for d in shapes {
          let rows = [a, b, c, d]
          let mut maximum = 0L
          for mask in 1..<16 {
            let mut area = 0L
            let mut exclusive = true
            for i, x in rows {
              if (mask & (1 << i)) == 0 {
                continue
              }
              area = area + x.width.to_int64() * x.height.to_int64()
              for j in 0..<i {
                if (mask & (1 << j)) == 0 {
                  continue
                }
                let y = rows[j]
                if (x.width <= y.width && x.height <= y.height) ||
                  (y.width <= x.width && y.height <= x.height) {
                  exclusive = false
                }
              }
            }
            if exclusive {
              maximum = maximum.max(area)
            }
          }
          assert_false(historical_antichain_exceeds(rows, maximum))
          assert_true(historical_antichain_exceeds(rows, maximum - 1L))
        }
      }
    }
  }
}

///|
test "sibling sweep agrees with enumerated non-overlapping integer placements" {
  let parent = StockItem::new_board("ROOT", 4, 4, "OAK", 18)
  for aw in 1..<=4 {
    for ah in 1..<=4 {
      for bw in 1..<=4 {
        for bh in 1..<=4 {
          let mut placed = false
          for ax in 0..<=(4 - aw) {
            for ay in 0..<=(4 - ah) {
              for bx in 0..<=(4 - bw) {
                for by in 0..<=(4 - bh) {
                  if ax + aw <= bx ||
                    bx + bw <= ax ||
                    ay + ah <= by ||
                    by + bh <= ay {
                    placed = true
                  }
                }
              }
            }
          }
          let a = StockItem::new_remnant("a", parent, "B", 1, aw, ah)
          let b = StockItem::new_remnant("b", parent, "B", 2, bw, bh)
          for rows in [[a, b], [b, a]] {
            assert_eq(
              sibling_axis_conflict(sibling_width_order(rows), parent) is None,
              placed,
            )
            assert_eq(
              StockProjection::new(rows).bounds(parent) is Some(_),
              placed,
            )
          }
        }
      }
    }
  }
  let thin = StockItem::new_remnant("thin", parent, "B", 1, 1, 4)
  let a = StockItem::new_remnant("a", parent, "B", 2, 3, 3)
  let b = StockItem::new_remnant("b", parent, "B", 3, 2, 2)
  assert_true(
    sibling_axis_conflict(sibling_width_order([thin, a, b]), parent) is Some(_),
  )
}

///|
test "projection never rejects three rectangles with a placement on a 4 by 4 grid" {
  let parent = StockItem::new_board("R", 4, 4, "OAK", 18)
  let shapes : Array[(StockItem, Array[Int32])] = []
  for w in 1..<=4 {
    for h in 1..<=4 {
      let cells = []
      for x in 0..<=(4 - w) {
        for y in 0..<=(4 - h) {
          let mut bits = 0
          for i in 0..<w {
            for j in 0..<h {
              bits = bits | (1 << (4 * (y + j) + x + i))
            }
          }
          cells.push(bits)
        }
      }
      shapes.push((StockItem::new_remnant("L", parent, "S", 1, w, h), cells))
    }
  }
  for (a, xs) in shapes {
    for (b, ys) in shapes {
      for (c, zs) in shapes {
        let placed = xs.any(fn(x) {
          ys.any(fn(y) { (x & y) == 0 && zs.any(fn(z) { ((x | y) & z) == 0 }) })
        })
        if placed {
          assert_true(StockProjection::new([a, b, c]).bounds(parent) is Some(_))
        }
      }
    }
  }
}

///|
test "reserving singleton slots still requires a complete assignment" {
  let groups : Array[(Int64, Array[Int32])] = [(36L, [0, 1]), (32L, [0])]
  for _ in 0..<19 {
    groups.push((1L, [0, 1]))
  }
  let capacity = [60L, 60L]
  assert_false(greedy_history_fits(groups, capacity))
  assert_false(greedy_history_fits(groups, capacity, spread=true))
  assert_true(check_joint_history_capacity(groups, capacity) is Fits)
  assert_eq(capacity, [60L, 60L])
  // No slot may be added, and an unplaceable group must not disappear.
  assert_false(constructive_history_fits(groups + [(1L, [])], capacity))
  assert_false(constructive_history_fits(groups + [(32L, [0])], capacity))
  assert_eq(groups[0].0, 36L)
  assert_eq(capacity, [60L, 60L])
}
