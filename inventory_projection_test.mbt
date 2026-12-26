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
