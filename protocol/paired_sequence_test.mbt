///|
/// Two strips can finish batch 1 in a single sheet. A later order can still
/// need precisely the two offcuts made by the original greedy layout.
fn two_order_case(
  axis : @panelsaw.PlanStrategy,
  reverse~ : Bool = false,
  lock_rotation~ : Bool = false,
  free_grain~ : Bool = false,
) -> @protocol.CrossBatchOrderDoc {
  let vertical = axis == VerticalFirst
  let along : @panelsaw.GrainDirection = if vertical {
    VerticalGrain
  } else {
    HorizontalGrain
  }
  let across : @panelsaw.GrainDirection = if vertical {
    HorizontalGrain
  } else {
    VerticalGrain
  }
  fn piece(
    id : String,
    w : Int32,
    h : Int32,
    rotate : Bool,
    grain : @panelsaw.GrainDirection,
  ) -> @panelsaw.OrderPart {
    let (width, height) = if vertical { (w, h) } else { (h, w) }
    {
      part: { id, width, height, allow_rotate: rotate, },
      material: "oak",
      thickness: 18,
      grain,
    }
  }
  fn stock(
    id : String,
    w : Int32,
    h : Int32,
    grain : @panelsaw.GrainDirection,
  ) -> @panelsaw.StockItem {
    let (width, height) = if vertical { (w, h) } else { (h, w) }
    @panelsaw.StockItem::new_board(id, width, height, "oak", 18, grain~)
  }
  fn step(
    id : String,
    parts : Array[@panelsaw.OrderPart],
  ) -> @protocol.CrossBatchInputItem {
    {
      added_new_boards: [],
      order: {
        batch_id: id,
        parts,
        rules: @panelsaw.CutRules::simple(3, 2),
        recovery: @panelsaw.RecoveryRules::strict(1, 1, 0L),
        remnant_trim: NoRetrim,
      },
    }
  }
  let first = []
  for i, h in [597, 497, 297, 197, 197, 197] {
    first.push(
      piece(
        "a\{i}",
        200,
        h,
        lock_rotation,
        if lock_rotation {
          along
        } else {
          NoGrain
        },
      ),
    )
  }
  let (w, h) = if lock_rotation { (197, 2200) } else { (2200, 197) }
  let sheets = [stock("sheet", 403, 997, along), stock("strip", w, h, across)]
  let small : @panelsaw.GrainDirection = if lock_rotation || free_grain {
    NoGrain
  } else {
    along
  }
  let second = [
    piece("x", 200, 97, false, small),
    piece("y", 200, 97, false, small),
    piece(
      "z",
      if lock_rotation {
        197
      } else {
        1997
      },
      if lock_rotation {
        1997
      } else {
        197
      },
      false,
      if free_grain {
        NoGrain
      } else {
        across
      },
    ),
  ]
  let (first, second, sheets) = if reverse {
    (first.rev(), second.rev(), sheets.rev())
  } else {
    (first, second, sheets)
  }
  {
    initial_inventory: { items: sheets, },
    batches: [step("first", first), step("second", second)],
  }
}

///|
test "choose a validated whole order when filling the first board strands later demand" {
  for axis in [@panelsaw.VerticalFirst, @panelsaw.HorizontalFirst] {
    for reverse in [false, true] {
      for lock_rotation in [false, true] {
        let doc = two_order_case(axis, reverse~, lock_rotation~)
        let before = doc.initial_inventory.clone()
        let cmp = @protocol.compare_cross_batch_strategies(doc, axis)
        assert_eq(cmp.rows.length(), 3)
        for row in cmp.rows {
          assert_true(row.is_valid)
          assert_false(row.aborted)
          assert_eq(row.delivered_part_count, 9)
          assert_eq(row.unplaced_part_count, 0)
          assert_eq(row.batches[0].delivered_part_count, 6)
          assert_eq(row.batches[0].consumed_new_board_count, 2)
          assert_eq(row.batches[1].delivered_part_count, 3)
          assert_eq(row.batches[1].consumed_new_board_count, 0)
          assert_eq(row.area_balance_error, 0L)
          assert_eq(row.external_input_material_area, 835191L)
        }
        assert_eq(doc.initial_inventory, before)
      }
    }
  }
}

///|
test "keep the full pair for a single batch and on a full-sequence business tie" {
  let doc = two_order_case(VerticalFirst, free_grain=true)
  let one = { ..doc, batches: [doc.batches[0]], }
  for input in [one, doc] {
    let cmp = @protocol.compare_cross_batch_strategies(input, VerticalFirst)
    assert_eq(cmp.rows.length(), 3)
    for row in cmp.rows {
      assert_true(row.is_valid)
      assert_eq(row.unplaced_part_count, 0)
      assert_eq(row.batches[0].consumed_new_board_count, 1)
      assert_eq(row.batches[0].total_cuts, 5)
      assert_eq(row.batches[0].kerf_loss, 5391L)
    }
  }
}

///|
test "a later order needing only the two offcuts can recover from NoPlanFound" {
  let doc = two_order_case(VerticalFirst)
  let last = doc.batches[1]
  ignore(last.order.parts.pop())
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.rows.length(), 3)
  for row in cmp.rows {
    assert_true(row.is_valid)
    assert_false(row.aborted)
    assert_eq(row.delivered_part_count, 8)
    assert_eq(row.batches[1].status, Complete)
  }
}

///|
test "two shortages still preserve the better validated prefix without claiming a complete ledger" {
  let doc = two_order_case(VerticalFirst)
  let last = doc.batches[1]
  let unavailable : @panelsaw.OrderPart = {
    ..last.order.parts[0],
    material: "pine",
  }
  doc.batches.push({
    ..last,
    order: { ..last.order, batch_id: "missing-stock", parts: [unavailable], },
  })
  doc.batches.push({ ..last, order: { ..last.order, batch_id: "later", }, })
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.best_strategy_id, None)
  assert_eq(cmp.rows.length(), 3)
  for row in cmp.rows {
    assert_true(row.aborted)
    assert_false(row.is_valid)
    assert_eq(row.delivered_part_count, 9)
    assert_eq(row.batches[1].status, Complete)
    assert_eq(row.batches[2].status, NoPlanFound)
    assert_eq(row.failed_batch_id, Some("missing-stock"))
    assert_eq(row.skipped_batch_ids, ["later"])
    assert_eq(row.executed_batch_count, 3)
  }
}

///|
test "when neither layout succeeds surface the invalid addition reached after recovering from a shortage" {
  let doc = two_order_case(VerticalFirst)
  let last = doc.batches[1]
  ignore(last.order.parts.pop())
  doc.batches.push({
    added_new_boards: [doc.initial_inventory.items[0]],
    order: { ..last.order, batch_id: "duplicate", },
  })
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.best_strategy_id, None)
  assert_eq(cmp.rows.length(), 3)
  for row in cmp.rows {
    assert_true(row.aborted)
    assert_false(row.is_valid)
    assert_eq(row.failed_batch_id, Some("duplicate"))
    assert_eq(row.batches[2].status, InvalidInput)
  }
}

///|
test "BestFit keeps the existing offcut when either board can complete a single batch" {
  let order = two_order_case(VerticalFirst)
  let original = @panelsaw.StockItem::new_board(
    "R",
    400,
    2100,
    "oak",
    18,
    grain=VerticalGrain,
  )
  let parent = { ..original, status: Consumed, }
  let rem = @panelsaw.StockItem::new_remnant(
    "left", parent, "prior", 2, 200, 2100,
  )
  let opening : @panelsaw.Inventory = {
    items: [order.initial_inventory.items[0], parent, rem],
  }
  let saved = opening.clone()
  let step = order.batches[0]
  let (plan, closing) = @panelsaw.plan_batch(
    opening,
    step.order,
    BestFit,
    VerticalFirst,
  )
  assert_eq(plan.stats.delivered_part_count, 6)
  assert_eq(plan.stats.consumed_new_board_area, 0L)
  assert_eq(plan.assignments[0].stock_id, "left")
  assert_true(
    @panelsaw.validate_batch_transition(opening, [], step.order, plan, closing).is_valid,
  )
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: opening,
    batches: [step],
  }
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.rows.length(), 3)
  for row in cmp.rows {
    assert_true(row.is_valid)
    assert_eq(row.delivered_part_count, 6)
    if row.stock_strategy == BestFit {
      assert_eq(row.consumed_new_board_area, 0L)
      assert_eq(row.external_input_material_area, 420000L)
    }
  }
  assert_eq(opening, saved)
}
