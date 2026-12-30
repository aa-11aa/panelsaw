///|
fn verify_projection(
  rows : Array[@panelsaw.StockItem],
  valid : Bool,
) -> Unit raise {
  let leaf = rows.filter(fn(r) { r.status == Available })[0]
  let order : @panelsaw.BatchOrder = {
    batch_id: "TEST",
    parts: [
      {
        part: {
          id: "Q",
          width: leaf.width,
          height: leaf.height,
          allow_rotate: false,
        },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(0, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(1, 1, 0L),
  }
  for items in [rows, rows.rev()] {
    let opening : @panelsaw.Inventory = { items, }
    let issues = @panelsaw.validate_inventory_integrity(opening)
    let (plan, closing) = @panelsaw.plan_batch_with_additions(
      opening,
      [],
      order,
      RemnantFirst,
      VerticalFirst,
    )
    assert_eq(plan.stats.delivered_part_count, if valid { 1 } else { 0 })
    assert_eq(issues.is_empty(), valid)
    assert_eq(
      @panelsaw.validate_batch_transition(opening, [], order, plan, closing).is_valid,
      valid,
    )
    if !valid {
      assert_eq(issues[0].code, ParentChildrenAreaExceeded)
      assert_eq(plan.status, InvalidInput)
      assert_eq(closing, opening)
    }
  }
}

///|
test "simultaneous available leaves cannot overlap across missing parent IDs" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  for w in [50, 51, 60] {
    let a = {
      ..@panelsaw.StockItem::new_remnant("A", root, "OLD", 1, w, 60),
      parent_stock_id: Some("MA"),
    }
    let b = { ..a, id: "B", parent_stock_id: Some("MB"), }
    // The two 50 x 61 parents can be cut side by side.
    verify_projection([root, a, b], w == 50)
  }
}

///|
test "siblings may fit pairwise but exceed the shared span in either orientation" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  for vertical in [true, false] {
    for span in [33, 34, 40] {
      let rows = [root]
      for i in 1..<=3 {
        let w = if vertical { 60 } else { span }
        let h = if vertical { span } else { 60 }
        let row = @panelsaw.StockItem::new_remnant(
          "L\{i}",
          root,
          "CUT",
          i,
          w,
          h,
        )
        rows.push({ ..row, status: if i == 1 { Available } else { Consumed }, })
      }
      verify_projection(rows, span == 33)
    }
  }
}

///|
test "five equal squares do not fit in two lanes of two even with spare area" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  for side in [33, 34, 40] {
    let items = [root]
    for i in 1..<=5 {
      items.push(
        @panelsaw.StockItem::new_remnant("L\{i}", root, "OLD", i, side, side),
      )
      if i >= 4 {
        verify_projection(items, side == 33 || i == 4)
      }
    }
  }
}

///|
test "a missing intermediate board requires two strict cuts, even at one millimetre" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  for width in [98, 99] {
    let leaf = @panelsaw.StockItem::new_remnant("L", root, "CUT", 1, width, 100)
    verify_projection([root, leaf], true)
    verify_projection(
      [root, { ..leaf, parent_stock_id: Some("M"), }],
      width == 98,
    )
  }
}

///|
test "a legal split of large leaves is not blocked by sixteen smaller groups" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 56, 1000, "OAK", 18),
    status: Consumed,
  }
  let rows = [root]
  for i in 0..<18 {
    let width = if i < 2 { 12 } else { 2 }
    let stock = @panelsaw.StockItem::new_remnant(
      "C\{i}",
      root,
      "CUT",
      i + 1,
      width,
      1000,
    )
    rows.push({ ..stock, status: Consumed, })
  }
  // Two 12-wide slots take (6,3,3) and (5,4,3). Each narrow slot supplies one leaf.
  for i in 0..<22 {
    let width = if i < 6 { [6, 5, 4, 3, 3, 3][i] } else { 1 }
    let leaf = @panelsaw.StockItem::new_remnant(
      "L\{i}",
      root,
      "OLD",
      1,
      width,
      if i < 6 {
        999
      } else {
        900
      },
    )
    rows.push({ ..leaf, parent_stock_id: Some("M\{i}"), })
  }
  verify_projection(rows, true)
}

///|
test "constructed cut histories remain valid after removing intermediate records" {
  // All coordinates come from a partition of 8 x 7. Independently drop
  // each of the three consumed records without changing any child link.
  let root = {
    ..@panelsaw.StockItem::new_board("R", 8, 7, "OAK", 18),
    status: Consumed,
  }
  fn cut(
    parent : @panelsaw.StockItem,
    id : String,
    node : Int32,
    w : Int32,
    h : Int32,
  ) -> @panelsaw.StockItem {
    @panelsaw.StockItem::new_remnant(id, parent, "B-" + parent.id, node, w, h)
  }
  for w in 2..<=6 {
    let a = { ..cut(root, "A", 1, w, 7), status: Consumed, }
    let b = { ..cut(root, "B", 2, 8 - w, 7), status: Consumed, }
    for y in 1..<=6 {
      let c = { ..cut(a, "C", 1, w, y), status: Consumed, }
      for z in 1..<=6 {
        for mask in 0..<8 {
          let rows = [
            root,
            cut(a, "D", 2, w, 7 - y),
            cut(b, "E", 1, 8 - w, z),
            cut(b, "F", 2, 8 - w, 7 - z),
            cut(c, "G", 1, 1, y),
            cut(c, "H", 2, w - 1, y),
          ]
          for i, parent in [a, b, c] {
            if (mask & (1 << i)) != 0 {
              rows.push(parent)
            }
          }
          for items in [rows, rows.rev()] {
            let issues = @panelsaw.validate_inventory_integrity({ items, })
            assert_true(
              issues.is_empty(),
              msg="w=\{w} y=\{y} z=\{z} mask=\{mask}",
            )
          }
        }
      }
    }
  }
}

///|
test "distinct missing parents need space for separation or nesting" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  fn leaf(
    id : String,
    parent : String,
    width : Int32,
    height : Int32,
    node : Int32,
  ) -> @panelsaw.StockItem {
    let item = @panelsaw.StockItem::new_remnant(
      id,
      root,
      "FROM-" + parent,
      node,
      width,
      height,
    )
    { ..item, parent_stock_id: Some(parent), }
  }
  fn check(rows : Array[@panelsaw.StockItem], valid : Bool) -> Unit raise {
    verify_projection(rows, valid)
    verify_projection(
      rows.map(r => { ..r, width: r.height, height: r.width, }),
      valid,
    )
  }
  let x = leaf("X", "PA", 50, 100, 1)
  let y = leaf("Y", "PB", 50, 100, 1)
  for width in [48, 49, 50] {
    check([root, x, { ..y, width, }], width == 48)
  }
  // The short second leaf can grow in height. It still needs space
  // beside the full-height leaf's wider parent or inside a strict parent.
  check([root, x, { ..y, height: 99, }], false)
  check([root, x, { ..y, width: 49, height: 99, }], true)
  check([root, { ..x, height: 99, }, { ..y, height: 99, }], true)
  check([root, leaf("X", "R", 50, 100, 1), leaf("Y", "R", 50, 100, 2)], true)
  // Extra leaves, even siblings, cannot remove a strict span conflict.
  let small = { ..root, width: 4, height: 4, }
  let short = leaf("A", "PA", 1, 2, 1)
  let wide = leaf("B", "PB", 4, 2, 2)
  check([small, short, wide], false)
  for parent in ["PC", "PB"] {
    let extra = leaf("Z", parent, 1, 1, 3)
    check([root, x, { ..y, height: 99, }, extra], false)
    check([small, short, wide, extra], false)
    // A 49 x 100 parent can contain 49 x 99 and a 2 x 1 inner parent.
    check([root, x, { ..y, width: 49, height: 99, }, extra], true)
  }
  // Neither leaf spans this host. Their disjoint parents need 3 x 1
  // and 3 x 2, while nesting would require a non-strict 3 x 3 parent.
  // A known direct 1 x 1 leaves only 8 units of residual area.
  let tiny = { ..root, width: 3, height: 3, }
  let pair = [tiny, leaf("A", "PA", 2, 1, 1), leaf("B", "PB", 2, 2, 2)]
  let trio = pair.copy()
  trio.push(leaf("Z", "PC", 1, 1, 3))
  for rows in [pair, trio] {
    check(rows, true)
    rows.push(leaf("K", "R", 1, 1, 4))
    check(rows, false)
  }
  // Reserve 20 for a known direct child. PA can be 80 and contain
  // X=40 and PB=40. Only the inner parent needs spare width here.
  let direct = leaf("K", "R", 20, 100, 1)
  let a = { ..x, width: 40, }
  let b = { ..y, width: 39, }
  check([root, direct, a, b], true)
  check([root, direct, a, { ..b, width: 40, }], false)
  check([root, direct, a, leaf("Z", "PA", 40, 100, 2)], true)
  // Both missing parents must lie inside the consumed 80-wide slot.
  let slot = { ..direct, width: 80, status: Consumed, }
  check([root, slot, a, b], false)
  check([root, slot, { ..a, width: 39, }, b], true)
}

///|
test "full-span missing ancestors share slack across generations" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, 100, "OAK", 18),
    status: Consumed,
  }
  fn make(
    parent : @panelsaw.StockItem,
    id : String,
    node : Int32,
    w : Int32,
  ) -> @panelsaw.StockItem {
    @panelsaw.StockItem::new_remnant(
      id,
      parent,
      "CUT-" + parent.id,
      node,
      w,
      100,
    )
  }
  let pa = { ..make(root, "PA", 1, 99), status: Consumed, }
  let pb = { ..make(pa, "PB", 2, 69), status: Consumed, }
  let pc = { ..make(pb, "PC", 2, 39), status: Consumed, }
  let x = make(pa, "X", 1, 30)
  let y = make(pb, "Y", 1, 30)
  let z = make(pc, "Z", 1, 38)
  for swap in [false, true] {
    fn check(items : Array[@panelsaw.StockItem], valid : Bool) -> Unit raise {
      let rows = if swap {
        items.map(r => { ..r, width: r.height, height: r.width, })
      } else {
        items
      }
      verify_projection(rows, valid)
    }
    // R -> 99 -> 69 -> 39 leaves only two spare millimetres.
    for mask in 0..<8 {
      let items = [root, x, y, z]
      for i, parent in [pa, pb, pc] {
        if (mask & (1 << i)) != 0 {
          items.push(parent)
        }
      }
      check(items, true)
    }
    check([root, x, y, { ..z, width: 39, }], false)
    // PB can be filled by two leaves inside PA, so one spare unit suffices.
    let other = make(pb, "F", 3, 39)
    check([root, x, y, other], true)
    check([root, x, y, { ..other, width: 40, }], false)
    // Two disjoint 50-wide missing parents can both be filled exactly.
    check([root, x, make(pa, "L", 3, 20), y, make(pb, "M", 3, 20)], true)
  }
}

///|
fn verify_slot_axes(
  rows : Array[@panelsaw.StockItem],
  valid : Bool,
) -> Unit raise {
  verify_projection(rows, valid)
  verify_projection(
    rows.map(r => { ..r, width: r.height, height: r.width, }),
    valid,
  )
}

///|
fn check_slot_groups(
  heights : Array[Int32],
  widths : Array[Int32],
  valid : Bool,
  siblings~ : Bool = false,
  occupied~ : Bool = false,
) -> Unit raise {
  let mut total = 0
  for h in heights {
    total += h
  }
  let root = {
    ..@panelsaw.StockItem::new_board("R", 100, total, "OAK", 18),
    status: Consumed,
  }
  let rows = [root]
  for i, h in heights {
    let slot = @panelsaw.StockItem::new_remnant(
      "E\{i}",
      root,
      "ROOT",
      i + 1,
      100,
      h,
    )
    rows.push({ ..slot, status: Consumed, })
    if occupied {
      let k = @panelsaw.StockItem::new_remnant(
        "K\{i}",
        slot,
        "EDGE",
        1,
        20,
        100,
      )
      rows.push({ ..k, status: Scrapped, })
    }
  }
  for i, w in widths {
    let group = if siblings { i / 2 } else { i }
    let leaf = @panelsaw.StockItem::new_remnant(
      "L\{i}",
      root,
      "CUT\{group}",
      i + 1,
      w,
      100,
    )
    rows.push({ ..leaf, parent_stock_id: Some("M\{group}"), })
  }
  verify_slot_axes(rows, valid)
}

///|
test "full-span groups compete for slack in any eligible slot" {
  let two = [100, 100]
  check_slot_groups(two, [50, 50, 50, 50], false)
  check_slot_groups(two, [50, 50, 49, 49], false)
  check_slot_groups(two, [49, 49, 49, 49], true)
  check_slot_groups(two, [51, 51, 47, 47], true)
  check_slot_groups(two, [50, 50, 48, 48], true)
  check_slot_groups([100, 100, 100], [50, 50, 50, 49, 49, 49], false)
  check_slot_groups([100, 100, 100], [50, 50, 50, 48, 48, 48], true)
  // Each slot admits two filled 50-wide parents or a 99 -> 69 -> 39 chain.
  check_slot_groups(two, [25, 25, 25, 25, 25, 25, 25, 25], true, siblings=true)
  check_slot_groups(two, [30, 30, 38, 30, 30, 38], true)
  // Two 50 x 100 leaves can grow vertically in the taller slot.
  check_slot_groups([100, 101], [50, 50, 49, 49], true)
  // A known direct strip already pays for the outer strict decrease.
  check_slot_groups(two, [40, 40, 40, 40], false, occupied=true)
  check_slot_groups(two, [40, 40, 39, 39], true, occupied=true)
}

///|
fn check_detached_carrier(
  w : Int32,
  c : Int32,
  x : Int32,
  y : Int32,
  valid : Bool,
  edge~ : Bool = false,
) -> Unit raise {
  let root = {
    ..@panelsaw.StockItem::new_board("R", w, 37, "OAK", 18),
    status: Consumed,
  }
  let carrier = {
    ..@panelsaw.StockItem::new_remnant("C", root, "A", 1, c, 37),
    status: Consumed,
    parent_stock_id: Some("Mid"),
  }
  let rows = [
    root,
    carrier,
    @panelsaw.StockItem::new_remnant("X", carrier, "B", 1, x, 37),
    {
      ..@panelsaw.StockItem::new_remnant("Y", root, "D", 1, y, 37),
      parent_stock_id: Some("M1"),
    },
  ]
  if edge {
    rows.push({
      ..@panelsaw.StockItem::new_remnant("K", root, "EDGE", 1, 1, 37),
      status: Scrapped,
    })
  }
  verify_slot_axes(rows, valid)
}

///|
test "a consumed full-span item is counted only if it cannot carry another group" {
  check_detached_carrier(100, 50, 49, 49, false)
  check_detached_carrier(100, 50, 49, 48, true)
  check_detached_carrier(101, 50, 49, 49, true, edge=true)
  check_detached_carrier(100, 70, 69, 29, false)
  check_detached_carrier(100, 70, 69, 28, true)
  // C can carry X and a 49-wide inner parent for Y.
  check_detached_carrier(52, 50, 1, 48, true)
}

///|
fn check_area_margins(
  w : Int32,
  h : Int32,
  parts : Array[(Int32, Int32)],
  valid : Bool,
  shared~ : Bool = false,
  edge~ : Bool = false,
) -> Unit raise {
  let root = {
    ..@panelsaw.StockItem::new_board("R", w, h, "OAK", 18),
    status: Consumed,
  }
  let rows = [root]
  for i, size in parts {
    let group = if shared { i / 2 } else { i }
    let leaf = @panelsaw.StockItem::new_remnant(
      "L\{i}",
      root,
      "CUT\{group}",
      i + 1,
      size.0,
      size.1,
    )
    rows.push({ ..leaf, parent_stock_id: Some("M\{group}"), })
  }
  if edge {
    rows.push({
      ..@panelsaw.StockItem::new_remnant("K", root, "EDGE", 1, 3, 1),
      status: Scrapped,
    })
  }
  verify_slot_axes(rows, valid)
}

///|
test "two smallest missing-parent area margins are shared across generations" {
  let cells = Array::make(4, (1, 1))
  check_area_margins(2, 2, cells, false)
  check_area_margins(2, 2, cells, true, shared=true)
  check_area_margins(2, 2, Array::make(3, (1, 1)), false)
  check_area_margins(2, 2, Array::make(3, (1, 1)), true, shared=true)
  check_area_margins(2, 2, Array::make(2, (1, 1)), true)
  check_area_margins(3, 2, Array::make(2, (1, 1)), true, edge=true)
  check_area_margins(5, 5, [(2, 3), (2, 3), (3, 2), (3, 2)], false)
  let panels = Array::make(4, (500, 250))
  check_area_margins(1000, 500, panels, false)
  check_area_margins(1000, 500, panels, true, shared=true)
  // Two 1001 x 250 parents, each with a 501 x 250 inner parent.
  check_area_margins(1001, 500, panels, true)
}

///|
test "a missing inner parent needs one more unit than its full-span leaf" {
  for copies in [1, 2] {
    let root = {
      ..@panelsaw.StockItem::new_board("R", 100, 29 * copies, "OAK", 18),
      status: Consumed,
    }
    fn row(
      id : String,
      pid : String,
      n : Int32,
      w : Int32,
      h : Int32,
    ) -> @panelsaw.StockItem {
      let r = @panelsaw.StockItem::new_remnant(id, root, "CUT-" + pid, n, w, h)
      { ..r, parent_stock_id: Some(pid), }
    }
    for x in [20, 23, 24] {
      let rows = [root]
      for i in 1..<=copies {
        if copies == 2 {
          rows.push({ ..row("E\{i}", "R", i, 100, 29), status: Consumed, })
        }
        rows.push({ ..row("D\{i}", "H\{i}", 1, 65, 29), status: Consumed, })
        rows.push(row("X\{i}", "D\{i}", 1, x, 29))
        rows.push(row("Y\{i}", "M\{i}", 1, 41, 29))
      }
      // D and Y cannot be side by side. M must be at least 42 wide.
      verify_slot_axes(rows, x <= 23)
      if copies == 1 {
        for height in [1, 29] {
          let more = rows.copy()
          more.push(row("Z", "P", 1, 1, height))
          verify_slot_axes(more, x <= 23)
        }
      }
    }
    if copies == 1 {
      // D and its 34-wide sibling can fill H. Ignore that sibling but
      // keep a tied 34-wide leaf from a different parent.
      let d = { ..row("D", "H", 1, 65, 29), status: Consumed, }
      let y = row("Y", "H", 2, 34, 29)
      let u = row("U", "M", 1, 1, 29)
      verify_slot_axes([root, d, y, u, row("X", "D", 1, 63, 29)], true)
      for x in [30, 31] {
        verify_slot_axes(
          [root, d, y, u, row("Z", "M", 2, 34, 29), row("X", "D", 1, x, 29)],
          x == 30,
        )
      }
    }
  }
}

///|
test "reserve a required slot before assigning a larger flexible leaf" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 16, 10, "OAK", 18),
    status: Consumed,
  }
  fn row(
    id : String,
    pid : String,
    n : Int32,
    w : Int32,
    h : Int32,
  ) -> @panelsaw.StockItem {
    let r = @panelsaw.StockItem::new_remnant(id, root, "CUT-" + pid, n, w, h)
    { ..r, parent_stock_id: Some(pid), }
  }
  // Two equal-area slots. The 6 x 6 leaf fits either, but 8 x 4
  // requires E0. Ties in both original passes send 6 x 6 to E0.
  let rows = [
    root,
    { ..row("E0", "R", 1, 10, 6), status: Consumed, },
    { ..row("E1", "R", 2, 6, 10), status: Consumed, },
    { ..row("K", "R", 3, 10, 4), status: Scrapped, },
    row("A", "PA", 1, 8, 4),
    row("B", "PB", 1, 6, 6),
  ]
  // PA is 10 x 5. Five 2 x 1 parents fit beside A and five below PA.
  // PB is 6 x 7, leaving a 6 x 3 strip for nine more 2 x 1 parents.
  for i in 0..<19 {
    rows.push(row("L\{i}", "M\{i}", 1, 1, 1))
  }
  verify_slot_axes(rows, true)
  // Despite enough total area, two forced 8 x 4 leaves exceed E0.
  rows.push(row("C", "PC", 1, 8, 4))
  verify_slot_axes(rows, false)
}

///|
test "missing parents leave distinct area margins in both occupied slots" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 2, 4, "OAK", 18),
    status: Consumed,
  }
  for
    (n, pairs, valid) in [
      (4, 0, true),
      (5, 0, false),
      (6, 0, false),
      (5, 1, true),
      (6, 1, false),
      (6, 2, true),
      (8, 4, true),
    ] {
    let rows = [root]
    for i in 0..<2 {
      let slot = @panelsaw.StockItem::new_remnant(
        "E\{i}",
        root,
        "OLD",
        i + 1,
        2,
        2,
      )
      rows.push({ ..slot, status: Consumed, })
    }
    for i in 0..<n {
      let p = if i < 2 * pairs { i / 2 } else { i }
      let leaf = @panelsaw.StockItem::new_remnant(
        "L\{i}",
        root,
        "P\{p}",
        i + 1,
        1,
        1,
      )
      rows.push({ ..leaf, parent_stock_id: Some("M\{p}"), })
    }
    // Each 2 x 2 slot has two rows. A 1 x 1 child either shares a
    // 2 x 1 parent with a sibling or uses a row on its own.
    verify_slot_axes(rows, valid)
  }
}

///|
test "a small extra leaf cannot pay for other groups' missing parents" {
  let root = {
    ..@panelsaw.StockItem::new_board("R", 6, 12, "OAK", 18),
    status: Consumed,
  }
  let rows = [root]
  for i in 0..<2 {
    let slot = @panelsaw.StockItem::new_remnant(
      "E\{i}",
      root,
      "CUT",
      i + 1,
      6,
      6,
    )
    rows.push({ ..slot, status: Consumed, })
  }
  fn leaf(n : Int32, w : Int32, h : Int32) -> @panelsaw.StockItem {
    let item = @panelsaw.StockItem::new_remnant("L\{n}", root, "OLD", 1, w, h)
    { ..item, parent_stock_id: Some("M\{n}"), }
  }
  for i in 0..<3 {
    rows.push(leaf(i, 3, 5))
  }
  // Four 3 x 6 parents fit. One spare 3 x 1 strip can hold a
  // 2 x 1 parent for the extra leaf. A 4 x 4 fourth leaf would
  // require at least 61 + 3 + 3 + 3 + 4 units in just 72.
  for (w, h, valid) in [(3, 5, true), (4, 4, false)] {
    let batch = rows.copy()
    batch.push(leaf(3, w, h))
    verify_slot_axes(batch, valid)
    batch.push(leaf(4, 1, 1))
    verify_slot_axes(batch, valid)
  }
}

///|
test "one missing parent can cover siblings at the half-span boundary" {
  for (w, h) in [(1, 2), (7, 5), (500, 250)] {
    let pair = [(w, h), (w, h)]
    check_area_margins(2 * w, 2 * h, pair, true)
    check_area_margins(2 * w, 2 * h, pair + [(w, h)], false)
    check_area_margins(2 * w, 2 * h, pair + [(w, h)], true, shared=true)
    // Each row can contain a leaf and an inner parent one unit wider.
    check_area_margins(2 * w + 1, 2 * h, pair + pair, true)
  }
  check_area_margins(14, 10, [(7, 5), (7, 5), (6, 5)], true)
}

///|
fn verify_missing_slots(
  w : Int32,
  h : Int32,
  known : Array[(String, String, Int32, Int32, Bool)],
  sizes : Array[(Int32, Int32)],
  valid : Bool,
) -> Unit raise {
  let root = {
    ..@panelsaw.StockItem::new_board("R", w, h, "OAK", 18),
    status: Consumed,
  }
  let rows = [root]
  for i, (id, pid, width, height, consumed) in known {
    let r = @panelsaw.StockItem::new_remnant(
      id,
      root,
      "B-" + pid,
      i + 1,
      width,
      height,
    )
    rows.push({
      ..r,
      parent_stock_id: Some(pid),
      status: if consumed {
        Consumed
      } else {
        Available
      },
    })
  }
  for i, (width, height) in sizes {
    let r = @panelsaw.StockItem::new_remnant(
      "X\{i}",
      root,
      "B-P\{i}",
      1,
      width,
      height,
    )
    rows.push({ ..r, parent_stock_id: Some("P\{i}"), })
  }
  verify_slot_axes(rows, valid)
}

///|
test "only eligible slots separate large leaves even with extra stock" {
  let pair = [(2, 2), (2, 2)]
  let triple = pair + [(2, 2)]
  let slots = [("A", "R", 3, 3, true), ("B", "R", 3, 3, true)]
  let side = [("S", "R", 1, 10, true), ("G", "R", 3, 4, false)]
  // The extra 1 x 3 fits the side strip, but none of the 2 x 2 do.
  for extra in [[], [(1, 3)]] {
    verify_missing_slots(4, 10, slots + side, pair + extra, true)
    verify_missing_slots(4, 10, slots + side, triple + extra, false)
  }
  // Each slot has room for one 2 x 3 parent next to its 1 x 1.
  let known = slots.copy()
  for id in ["A", "B"] {
    known.push(("K-" + id, id, 1, 1, false))
    verify_missing_slots(6, 3, known, pair, true)
    verify_missing_slots(6, 3, known, triple, false)
  }
  // With widths 3, 4 and 1, only the middle slot can take a pair.
  let mixed = [
    ("A", "R", 3, 5, true),
    ("B", "R", 4, 5, true),
    ("C", "R", 1, 5, true),
  ]
  verify_missing_slots(8, 5, mixed, Array::make(3, (2, 3)), true)
  verify_missing_slots(8, 5, mixed, Array::make(4, (2, 3)), false)
  let equal = [("A", "R", 4, 5, true), ("B", "R", 4, 5, true)]
  verify_missing_slots(8, 5, equal, Array::make(4, (2, 3)), true)
  // In a wider second slot two 2 x 4 parents can sit side by side.
  for width in [3, 4] {
    let hosts = [("A", "R", 3, 5, true), ("B", "R", width, 5, true)]
    let two = [(2, 3), (2, 3)]
    verify_missing_slots(3 + width, 5, hosts, two, true)
    verify_missing_slots(3 + width, 5, hosts, two + [(2, 3)], width == 4)
  }
}

///|
test "both full and residual area bounds apply in eligible slots" {
  // In two 6 x 6 slots the five leaves require area 65 plus at
  // least 2 + 2 + 3 + 3. A narrow third slot cannot help at t=3.
  let hosts = [("A", "R", 6, 6, true), ("B", "R", 6, 6, true)]
  let side = hosts + [("S", "R", 1, 12, true)]
  let three = [(3, 5), (3, 5), (3, 5)]
  let five = three + [(2, 5), (2, 5)]
  for extra in [[], [(1, 1)]] {
    verify_missing_slots(7, 12, side, three + extra, true)
    verify_missing_slots(7, 12, side, five + extra, false)
  }
  let direct = hosts +
    [("S", "R", 1, 12, false), ("K", "A", 1, 1, false), ("L", "B", 1, 1, false)]
  verify_missing_slots(7, 12, direct, [(3, 5), (3, 5)], true)
  verify_missing_slots(7, 12, direct, five, false)
}
