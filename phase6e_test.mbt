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
  for width in [200, 220] {
    let x = {
      ..@panelsaw.StockItem::new_remnant("X", root, "C", 1, width, 1000),
      parent_stock_id: Some("M1"),
    }
    let y = {
      ..@panelsaw.StockItem::new_remnant("Y", root, "D", 1, width, 1000),
      parent_stock_id: Some("M2"),
    }
    let items = [root, parent, leaf, x, y]
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items, }).is_empty(),
      width == 200,
    )
    assert_eq(
      @panelsaw.validate_inventory_integrity({ items: items.rev(), }).is_empty(),
      width == 200,
    )
    assert_true(
      @panelsaw.validate_inventory_integrity({
        items: [root, parent, leaf, { ..x, status: Consumed, }, y],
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
