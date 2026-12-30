///|
test "missing history uses remaining connected ancestor capacity" {
  let root = {
    ..@panelsaw.StockItem::new_board("B1", 1000, 1000, "OAK", 18),
    status: Consumed,
  }
  let r1 = {
    ..@panelsaw.StockItem::new_remnant("R1", root, "A", 1, 900, 1000),
    status: Consumed,
  }
  let r2 = @panelsaw.StockItem::new_remnant("R2", r1, "B", 1, 820, 1000)
  for width in [950, 1000, 170, 90, 800] {
    let r3 = {
      ..@panelsaw.StockItem::new_remnant("R3", root, "C", 1, width, 1000),
      parent_stock_id: Some("MISSING"),
    }
    let items = if width == 170 || width == 90 {
      [root, r1, r2, r3]
    } else {
      [root, r1, r3]
    }
    let expected = width == 90 || width == 800
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
      expected,
    )
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items: items.rev(), }).is_empty(),
      expected,
    )
  }
}

///|
test "missing sibling groups require shared space but detached generations can overlap" {
  let root = {
    ..@panelsaw.StockItem::new_board("B", 1000, 1000, "OAK", 18),
    status: Consumed,
  }
  let r1 = {
    ..@panelsaw.StockItem::new_remnant("R1", root, "A", 1, 900, 1000),
    status: Consumed,
  }
  let x = {
    ..@panelsaw.StockItem::new_remnant("X", root, "B", 1, 470, 1000),
    parent_stock_id: Some("M"),
  }
  let y = {
    ..@panelsaw.StockItem::new_remnant("Y", root, "B", 2, 450, 1000),
    parent_stock_id: Some("M"),
  }
  let invalid : @panelsaw.Inventory = { items: [root, r1, x, y], }
  assert_false(@panelsaw.validate_inventory_integrity(invalid).is_empty())
  let ancestor = { ..x, width: 850, status: Consumed, }
  let descendant = { ..y, width: 750, parent_stock_id: Some("M2"), }
  assert_true(
    @panelsaw.validate_inventory_integrity({
      items: [root, ancestor, descendant],
    }).is_empty(),
  )
}

///|
test "stock kind determines trimmed state" {
  let raw = @panelsaw.StockItem::new_board("B", 1000, 500, "OAK", 18)
  let rem = @panelsaw.StockItem::new_remnant("R", raw, "PRIOR", 1, 400, 500)
  assert_true(@panelsaw.validate_stock_item(raw).is_empty())
  assert_true(@panelsaw.validate_stock_item(rem).is_empty())
  assert_false(
    @panelsaw.validate_stock_item({ ..raw, is_trimmed: true, }).is_empty(),
  )
  assert_false(
    @panelsaw.validate_stock_item({ ..rem, is_trimmed: false, }).is_empty(),
  )
}

///|
test "multiple disconnected groups forced into one ancestor share its residual capacity" {
  let root = {
    ..@panelsaw.StockItem::new_board("B", 1000, 1000, "OAK", 18),
    status: Consumed,
  }
  let parent = {
    ..@panelsaw.StockItem::new_remnant("R", root, "A", 1, 800, 1000),
    status: Consumed,
  }
  let leaf = @panelsaw.StockItem::new_remnant("L", parent, "B", 1, 500, 1000)
  // With a full-height leaf the absent parent needs additional width.
  // Reducing the height by one lets its parent fill the 200-wide strip.
  for
    (width, height, valid) in [
      (200, 1000, false),
      (200, 999, true),
      (220, 999, false),
    ] {
    let x = {
      ..@panelsaw.StockItem::new_remnant("X", root, "C", 1, width, height),
      parent_stock_id: Some("M1"),
    }
    let y = {
      ..@panelsaw.StockItem::new_remnant("Y", root, "D", 1, width, height),
      parent_stock_id: Some("M2"),
    }
    let items = [root, parent, leaf, x, y]
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
      valid,
    )
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items: items.rev(), }).is_empty(),
      valid,
    )
    assert_true(
      @panelsaw.validate_inventory_integrity({
        items: [
          root,
          parent,
          leaf,
          { ..x, width: width + 2, status: Consumed, },
          y,
        ],
      }).is_empty(),
    )
  }
}

///|
test "sequence validator rejects duplicated empty batch without consuming stock" {
  let opening = @panelsaw.Inventory::new()
  let order : @panelsaw.BatchOrder = {
    batch_id: "EMPTY",
    parts: [],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan, closing) = @panelsaw.plan_batch_with_additions(
    opening,
    [],
    order,
    RemnantFirst,
    VerticalFirst,
  )
  let rec : @panelsaw.BatchRecord = {
    added_new_boards: [],
    order,
    plan,
    closing_inventory: closing,
  }
  assert_true(@panelsaw.validate_multi_batch_sequence(opening, []).is_valid)
  assert_false(@panelsaw.validate_multi_batch_sequence(opening, [rec]).is_valid)
  let duplicate = @panelsaw.validate_multi_batch_sequence(opening, [rec, rec])
  assert_false(duplicate.is_valid)
  assert_eq(duplicate.issues[0].code, InvalidBatchInput)
  assert_eq(duplicate.issues[0].expected, "unique batch_id within one sequence")
  assert_eq(duplicate.issues[0].batch_id, Some("EMPTY"))
}

///|
test "joint detached leaves require capacity assignment" {
  let root = {
    ..@panelsaw.StockItem::new_board("B", 1000, 1000, "OAK", 18),
    status: Consumed,
  }
  let x = {
    ..@panelsaw.StockItem::new_remnant("X", root, "A", 1, 500, 1000),
    status: Consumed,
  }
  let y = {
    ..@panelsaw.StockItem::new_remnant("Y", root, "A", 2, 500, 1000),
    status: Consumed,
  }
  let cases : Array[Array[Int32]] = []
  for a in [200, 249, 250, 300, 400] {
    for b in [200, 249, 250, 300, 400] {
      for c in [200, 249, 250, 300, 400] {
        cases.push([a, b, c])
      }
    }
  }
  for widths in cases {
    let items = [root, x, y]
    for idx, width in widths {
      let leaf = @panelsaw.StockItem::new_remnant(
        "L\{idx}",
        root,
        "B",
        1,
        width,
        1000,
      )
      items.push({ ..leaf, parent_stock_id: Some("M\{idx}"), })
    }
    // Three full-height leaves in two bins force a pair in one bin.
    // Separate missing parents each need one extra unit. Nesting still
    // needs one outside the outer parent plus one inside the inner one.
    // A fitting pair has a witness with two separate minimal parents.
    let expected = widths[0] + widths[1] + 2 <= 500 ||
      widths[0] + widths[2] + 2 <= 500 ||
      widths[1] + widths[2] + 2 <= 500
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
      expected,
    )
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items: items.rev(), }).is_empty(),
      expected,
    )
  }
}

///|
test "recovered ID cannot rebind a missing historical parent" {
  let raw = @panelsaw.StockItem::new_board("B", 1000, 500, "OAK", 18)
  let historical = {
    ..@panelsaw.StockItem::new_remnant("H", raw, "PRE", 1, 100, 100),
    origin_board_id: "OLD",
    parent_stock_id: Some("X-R-B-N2"),
    status: Consumed,
  }
  let opening : @panelsaw.Inventory = { items: [raw, historical], }
  let order : @panelsaw.BatchOrder = {
    batch_id: "X",
    parts: [
      {
        part: { id: "P", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan, closing) = @panelsaw.plan_batch_with_additions(
    opening,
    [],
    order,
    NewStockFirst,
    VerticalFirst,
  )
  assert_true(
    @panelsaw.validate_batch_transition(opening, [], order, plan, closing).is_valid,
  )
  let assignment = plan.assignments[0]
  let rem = assignment.recovered_remnants[0]
  let malicious = {
    ..plan,
    assignments: [
      { ..assignment, recovered_remnants: [{ ..rem, id: "X-R-B-N2", }], },
    ],
  }
  let result = @panelsaw.validate_batch_transition(
    opening,
    [],
    order,
    malicious,
    closing,
  )
  assert_false(result.is_valid)
  assert_eq(result.issues[0].code, DuplicateStockId)
}

///|
test "unresolved joint history is diagnosed and cannot deliver" {
  let root = {
    ..@panelsaw.StockItem::new_board("ROOT", 56, 1000, "OAK", 18),
    status: Consumed,
  }
  let items = [root]
  for index in 0..<18 {
    let width = if index < 2 { 20 } else { 1 }
    let child = @panelsaw.StockItem::new_remnant(
      "C\{index}",
      root,
      "ROOT-CUT",
      index + 1,
      width,
      1000,
    )
    items.push({ ..child, status: Consumed, })
  }
  let widths = [9, 8, 7, 5, 5, 4, 2]
  for _ in 0..<16 {
    widths.push(1)
  }
  for index, width in widths {
    let leaf = @panelsaw.StockItem::new_remnant(
      "L\{index}",
      root,
      "MISSING-CUT",
      1,
      width,
      if width == 1 {
        900
      } else {
        999
      },
    )
    items.push({ ..leaf, parent_stock_id: Some("M\{index}"), })
  }
  let order : @panelsaw.BatchOrder = {
    batch_id: "REQUEST",
    parts: [
      {
        part: { id: "PART", width: 1, height: 1000, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(0, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(1, 1, 0L),
  }
  for rows in [items, items.rev()] {
    let opening : @panelsaw.Inventory = { items: rows, }
    let issues = @panelsaw.validate_inventory_integrity(opening)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].code, HistoryCapacityUnresolved)
    let (plan, closing) = @panelsaw.plan_batch_with_additions(
      opening,
      [],
      order,
      RemnantFirst,
      VerticalFirst,
    )
    assert_eq(plan.status, InvalidInput)
    assert_eq(plan.stats.delivered_part_count, 0)
    assert_eq(closing, opening)
  }
}

///|
test "historical footprints add only provably disjoint stock" {
  let root = {
    ..@panelsaw.StockItem::new_board("ROOT", 100, 100, "OAK", 18),
    status: Consumed,
  }
  let cases : Array[(Int32, Int32, Int32, @panelsaw.StockStatus, Bool)] = [
    (40, 70, 100, Available, false),
    // A cannot contain the wider live B. Parents 41 and 59 fit exactly.
    (40, 60, 100, Available, false),
    (40, 59, 100, Available, false),
    (40, 58, 100, Available, true),
    (80, 70, 100, Available, true),
    (60, 100, 60, Consumed, false),
  ]
  for (width, other_width, other_height, status, expected) in cases {
    let a = {
      ..@panelsaw.StockItem::new_remnant("A", root, "A", 1, width, 100),
      status: Consumed,
      parent_stock_id: Some("MA"),
    }
    let b = {
      ..@panelsaw.StockItem::new_remnant(
        "B", root, "B", 1, other_width, other_height,
      ),
      status,
      parent_stock_id: Some("MB"),
    }
    for items in [[root, a, b], [b, a, root]] {
      let issues = @panelsaw.validate_inventory_integrity({ items, })
      assert_eq(issues.is_empty(), expected)
      if !expected {
        assert_eq(issues[0].code, ParentChildrenAreaExceeded)
      }
    }
  }
  // Root area can hold all three footprints. Only one connected slot can
  // contain the detached pair, whose areas cannot overlap.
  let wide = { ..root, width: 200, }
  let left = {
    ..@panelsaw.StockItem::new_remnant("LEFT", wide, "CUT", 1, 100, 100),
    status: Consumed,
  }
  let right = {
    ..@panelsaw.StockItem::new_remnant("RIGHT", wide, "CUT", 2, 100, 100),
    status: Consumed,
  }
  let known = @panelsaw.StockItem::new_remnant(
    "KNOWN", right, "NEXT", 1, 50, 100,
  )
  let a = {
    ..@panelsaw.StockItem::new_remnant("A", wide, "A", 1, 60, 100),
    status: Consumed,
    parent_stock_id: Some("MA"),
  }
  let b = {
    ..@panelsaw.StockItem::new_remnant("B", wide, "B", 1, 70, 100),
    parent_stock_id: Some("MB"),
  }
  let items = [wide, left, right, known, a, b]
  assert_eq(
    @panelsaw.validate_inventory_integrity({ items, })[0].code,
    ParentChildrenAreaExceeded,
  )
}

///|
fn add_disjoint_history_groups(
  items : Array[@panelsaw.StockItem],
  root : @panelsaw.StockItem,
  count : Int32,
  carrier_width : Int32,
  leaf_width : Int32,
) -> Unit {
  for i in 0..<count {
    let parent = Some("MISSING-\{i}")
    let carrier = @panelsaw.StockItem::new_remnant(
      "CARRIER-\{i}",
      root,
      "HIST",
      1,
      carrier_width,
      100,
    )
    let leaf = @panelsaw.StockItem::new_remnant(
      "LEAF-\{i}",
      root,
      "HIST",
      2,
      leaf_width,
      100,
    )
    items.push({ ..carrier, status: Consumed, parent_stock_id: parent, })
    items.push({ ..leaf, parent_stock_id: parent, })
  }
}

///|
test "disjoint group lower bound covers differential and large inventories" {
  // Each carrier is narrower than any other group's leaf. The independent
  // oracle is the sum of the full heights' widths, including consumed parts.
  for count in [2, 3, 4, 7, 128, 129, 257] {
    for leaf_width in [2, 3, 5] {
      let total = count * (1 + leaf_width)
      for width in [total - 1, total, total + 1] {
        let root = {
          ..@panelsaw.StockItem::new_board("ROOT", width, 100, "OAK", 18),
          status: Consumed,
        }
        let items = [root]
        add_disjoint_history_groups(items, root, count, 1, leaf_width)
        for rows in [items, items.rev()] {
          assert_eq(
            @panelsaw.validate_inventory_integrity({ items: rows, }).is_empty(),
            width >= total,
          )
        }
      }
    }
  }
  // This leaf is attached to the root, so it is outside every selected
  // missing-parent group. Each group's own available leaf is counted once.
  for width in [100, 105] {
    let root = {
      ..@panelsaw.StockItem::new_board("ROOT", width, 100, "OAK", 18),
      status: Consumed,
    }
    let outside = @panelsaw.StockItem::new_remnant(
      "OUTSIDE", root, "CUT", 1, 25, 100,
    )
    let items = [root, outside]
    add_disjoint_history_groups(items, root, 2, 10, 30)
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
      width == 105,
    )
  }
}

///|
test "mutually exclusive groups accumulate inside their shared residual slot" {
  for left_width in [100, 120, 130] {
    let root = {
      ..@panelsaw.StockItem::new_board("ROOT", left_width + 100, 100, "OAK", 18),
      status: Consumed,
    }
    let left = {
      ..@panelsaw.StockItem::new_remnant(
        "LEFT", root, "ROOT-CUT", 1, left_width, 100,
      ),
      status: Consumed,
    }
    let right = {
      ..@panelsaw.StockItem::new_remnant("RIGHT", root, "ROOT-CUT", 2, 100, 100),
      status: Consumed,
    }
    let known = @panelsaw.StockItem::new_remnant(
      "KNOWN", right, "RIGHT-CUT", 1, 70, 100,
    )
    let items = [root, left, right, known]
    add_disjoint_history_groups(items, root, 3, 10, 30)
    for rows in [items, items.rev()] {
      assert_eq(
        @panelsaw.validate_inventory_integrity({ items: rows, }).is_empty(),
        left_width >= 120,
      )
    }
  }
}

///|
test "unrelated historical records do not mask a mutually exclusive set" {
  for width in [100, 130] {
    let root = {
      ..@panelsaw.StockItem::new_board("ROOT", width, 100, "OAK", 18),
      status: Consumed,
    }
    for extras in [[50], [5], [50, 5]] {
      let items = [root]
      add_disjoint_history_groups(items, root, 3, 10, 30)
      for i, extra in extras {
        let historical = @panelsaw.StockItem::new_remnant(
          "EXTRA-\{i}",
          root,
          "OTHER",
          1,
          extra,
          100,
        )
        items.push({
          ..historical,
          status: Consumed,
          parent_stock_id: Some("EXTRA-PARENT-\{i}"),
        })
      }
      for rows in [items, items.rev()] {
        let issues = @panelsaw.validate_inventory_integrity({ items: rows, })
        assert_eq(issues.is_empty(), width == 130)
        if width == 100 {
          assert_eq(issues[0].code, ParentChildrenAreaExceeded)
        }
      }
    }
  }
}

///|
test "threshold slot count is independent of unrelated historical group count" {
  for (slot_count, live_groups, unrelated) in [(2, 3, 18), (20, 21, 0)] {
    let root = {
      ..@panelsaw.StockItem::new_board("ROOT", 500 * slot_count, 100, "OAK", 18),
      status: Consumed,
    }
    for carrier_width in [50, 100] {
      let items = [root]
      for i in 0..<slot_count {
        let slot = @panelsaw.StockItem::new_remnant(
          "SLOT-\{i}",
          root,
          "CUT",
          i + 1,
          500,
          100,
        )
        items.push({ ..slot, status: Consumed, })
      }
      add_disjoint_history_groups(items, root, live_groups, carrier_width, 200)
      for i in 0..<unrelated {
        let extra = @panelsaw.StockItem::new_remnant(
          "EXTRA-\{i}",
          root,
          "OTHER",
          1,
          1,
          100,
        )
        items.push({
          ..extra,
          status: Consumed,
          parent_stock_id: Some("EXTRA-PARENT-\{i}"),
        })
      }
      for order in [items, items.rev()] {
        let issues = @panelsaw.validate_inventory_integrity({ items: order, })
        // Every 500-wide slot fits two 250 groups, but only one 300 group.
        assert_eq(issues.is_empty(), carrier_width == 50)
        if carrier_width == 100 {
          assert_eq(issues[0].code, ParentChildrenAreaExceeded)
        }
      }
    }
  }
}

///|
test "missing-parent carriers match one physical child in both orders" {
  // A 4x3 and a 1x5 require a 5x5 parent, so the old 5x5 origin
  // cannot contain that missing generation. Give it a 5x6 control.
  for swap in [false, true] {
    let root = {
      ..@panelsaw.StockItem::new_board("ROOT", 5, 5, "OAK", 18),
      status: Consumed,
    }
    let historical = fn(id : String, nid : Int32, w : Int32, h : Int32) {
      let r = @panelsaw.StockItem::new_remnant(
        id,
        root,
        "A",
        nid,
        if swap {
          h
        } else {
          w
        },
        if swap {
          w
        } else {
          h
        },
      )
      { ..r, parent_stock_id: Some("PA"), status: Consumed, }
    }
    let a = historical("A", 1, 4, 3)
    let b = historical("B", 2, 1, 5)
    for w in 1..<=5 {
      for h in 1..<=5 {
        let leaf = {
          ..historical("L", 1, w, h),
          parent_stock_id: Some("PB"),
          status: Available,
        }
        let larger = if swap {
          { ..root, width: 6, }
        } else {
          { ..root, height: 6, }
        }
        // Mandatory rejection if neither carrier fits and the loose residual
        // area is exceeded. Require acceptance only with a concrete history:
        // PB is cut from a carrier, or the 5 x 1 strip outside PA.
        let in_a = w <= 4 && h <= 3
        let in_b = w == 1 && h <= 5
        let impossible = !in_a && !in_b && w * h > 13
        let constructed = (in_a && w + h <= 5) ||
          (in_b && h <= 3) ||
          (h == 1 && w < 5)
        for items in [[root, a, b, leaf], [leaf, b, a, root]] {
          assert_false(
            @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
          )
        }
        for items in [[larger, a, b, leaf], [leaf, b, a, larger]] {
          if impossible || constructed {
            assert_eq(
              @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
              constructed,
            )
          }
        }
      }
    }
  }
}

///|
test "residual slots exclude footprints blocked on both stock axes" {
  for
    (known_height, width, height, valid) in [
      (200, 130, 90, false),
      (200, 80, 90, true),
      (200, 110, 90, true),
      (100, 130, 100, true),
      (100, 130, 101, false),
    ] {
    let root = {
      ..@panelsaw.StockItem::new_board("R", 200, 200, "OAK", 18),
      status: Consumed,
    }
    let known = {
      ..@panelsaw.StockItem::new_remnant("C", root, "CUT", 1, 120, known_height),
      status: Consumed,
    }
    let items = [root, known]
    for i in 0..<2 {
      let used = @panelsaw.StockItem::new_remnant(
        "U\{i}",
        root,
        "A",
        i + 1,
        120,
        known_height / 2,
      )
      items.push({ ..used, status: Consumed, parent_stock_id: Some("C"), })
    }
    let live = @panelsaw.StockItem::new_remnant(
      "L", root, "B", 1, width, height,
    )
    items.push({ ..live, parent_stock_id: Some("PB"), })
    for order in [items, items.rev()] {
      assert_eq(
        @panelsaw.validate_inventory_integrity({ items: order, }).is_empty(),
        valid,
      )
    }
  }
}

///|
test "disjoint leaf dimensions survive unrelated consumed sibling" {
  let root = {
    ..@panelsaw.StockItem::new_board("B", 50, 40, "OAK", 18),
    status: Consumed,
  }
  let items = [root]
  for i, pair in [(28, 20), (24, 24), (26, 23), (21, 28), (45, 27)] {
    let item = @panelsaw.StockItem::new_remnant(
      "W\{i}",
      root,
      "H",
      i + 1,
      pair.0,
      pair.1,
    )
    items.push({
      ..item,
      status: if i == 1 {
        Available
      } else {
        Consumed
      },
      parent_stock_id: Some(
        if i < 2 {
          "M0"
        } else if i == 2 {
          "M2"
        } else {
          "M1"
        },
      ),
    })
  }
  for rows in [items, items.rev()] {
    assert_false(
      @panelsaw.validate_inventory_integrity({ items: rows, }).is_empty(),
    )
  }
  for width in [50, 150] {
    let wider = { ..root, width: width + 50, }
    let left = {
      ..@panelsaw.StockItem::new_remnant("LEFT", wider, "CUT", 1, width, 40),
      status: Consumed,
    }
    let right = {
      ..@panelsaw.StockItem::new_remnant("RIGHT", wider, "CUT", 2, 50, 40),
      status: Consumed,
    }
    let used = {
      ..@panelsaw.StockItem::new_remnant("USED", right, "NEXT", 1, 40, 40),
      status: Available,
    }
    let rows = [wider, left, right, used]
    for i, row in items {
      if i > 0 {
        rows.push(row)
      }
    }
    for order in [rows, rows.rev()] {
      assert_eq(
        @panelsaw.validate_inventory_integrity({ items: order, }).is_empty(),
        width == 150,
      )
    }
  }
}

///|
test "missing sibling axis bound is applied to each candidate and both input orders" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 200, 200, "OAK", 18),
    status: Consumed,
  }
  let connected = {
    ..@panelsaw.StockItem::new_remnant("C", root, "FIRST", 1, 120, 200),
    status: Consumed,
  }
  for height in [99, 100, 101] {
    let a = {
      ..@panelsaw.StockItem::new_remnant("A", root, "S", 1, 80, height),
      parent_stock_id: Some("M"),
    }
    let b = {
      ..@panelsaw.StockItem::new_remnant("B", root, "S", 2, 80, height),
      parent_stock_id: Some("M"),
      status: Consumed,
    }
    for rows in [[root, connected, a, b], [b, a, connected, root]] {
      assert_eq(
        @panelsaw.validate_inventory_integrity({ items: rows, }).is_empty(),
        height <= 100,
      )
    }
    // Direct children of C may exactly span its height, too.
    let direct = [
      { ..a, parent_stock_id: Some("C"), },
      { ..b, parent_stock_id: Some("C"), },
      root,
      connected,
    ]
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items: direct, }).is_empty(),
      height <= 100,
    )
  }
}

///|
test "recovered stock is a strict descendant while a connected slot may be filled" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  let child = @panelsaw.StockItem::new_remnant("A", root, "CUT", 1, 100, 50)
  let twin = @panelsaw.StockItem::new_remnant("B", root, "CUT", 2, 100, 50)
  let consumed = { ..child, status: Consumed, }
  let equal_child = @panelsaw.StockItem::new_remnant(
    "G", consumed, "NEXT", 1, 100, 50,
  )
  let smaller = { ..equal_child, height: 49, }
  let detached = {
    ..twin,
    parent_stock_id: Some("M"),
    source_batch_id: "PAST",
  }
  let whole = { ..detached, width: 100, height: 100, }
  for
    (items, valid) in [
      ([root, child, twin], true),
      ([root, child, detached], false),
      ([root, child, { ..detached, height: 49, }], true),
      (
        [
          root,
          child,
          { ..detached, height: 25, },
          { ..detached, id: "D", source_node_id: Some(3), height: 25, },
        ],
        true,
      ),
      ([root, consumed, equal_child], false),
      ([root, consumed, smaller], true),
      ([root, whole], false),
      (
        [
          root,
          { ..child, parent_stock_id: Some("M"), source_batch_id: "PAST", },
          detached,
        ],
        false,
      ),
    ] {
    for rows in [items, items.rev()] {
      assert_eq(
        @panelsaw.validate_inventory_integrity({ items: rows, }).is_empty(),
        valid,
      )
    }
  }
}
