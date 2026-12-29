///|
fn input_step(
  id : String,
  width : Int32,
  boards : Array[@panelsaw.StockItem],
) -> @protocol.CrossBatchInputItem {
  {
    added_new_boards: boards,
    order: {
      batch_id: id,
      parts: [
        {
          part: { id, width, height: 500, allow_rotate: false, },
          material: "OAK",
          thickness: 18,
          grain: NoGrain,
        },
      ],
      rules: @panelsaw.CutRules::simple(3, 2),
      remnant_trim: NoRetrim,
      recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
    },
  }
}

///|
test "large cumulative utilization is still defined when basis-point scaling crosses the area limit" {
  let batches : Array[@protocol.CrossBatchInputItem] = []
  for i in 0..<53 {
    let boards : Array[@panelsaw.StockItem] = []
    let parts : Array[@panelsaw.OrderPart] = []
    for j in 0..<17 {
      boards.push(
        @panelsaw.StockItem::new_board(
          "B\{i}-\{j}",
          1_000_000,
          1_000_000,
          "OAK",
          18,
        ),
      )
      let width = if i == 52 && j == 16 { 999_999 } else { 1_000_000 }
      parts.push({
        part: { id: "P\{j}", width, height: 1_000_000, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      })
    }
    let b = input_step("T\{i}", 1, boards)
    batches.push({
      ..b,
      order: { ..b.order, parts, rules: @panelsaw.CutRules::simple(0, 2), },
    })
  }
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: @panelsaw.Inventory::new(),
    batches,
  }
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.rows.length(), 3)
  for row in cmp.rows {
    assert_true(row.is_valid)
    assert_eq(row.delivered_part_count, 901)
    assert_eq(row.external_input_material_area, 901_000_000_000_000L)
    assert_eq(row.delivered_parts_area, 900_999_999_000_000L)
    assert_eq(row.cross_batch_utilization_bps, Some(9999L))
  }
}

///|
test "duplicate batch identifier is rejected before comparison or JSON execution" {
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: @panelsaw.Inventory::new(),
    batches: [input_step("DUP", 600, []), input_step("DUP", 300, [])],
  }
  let decoded = @protocol.decode_cross_batch_order(
    @protocol.stringify_json(@protocol.encode_cross_batch_order(doc)),
  )
  assert_true(decoded is Err(_))
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_true(cmp.best_strategy_id is None)
  assert_true(cmp.rows.is_empty())
  let empty = { ..doc, batches: [], }
  assert_true(
    @protocol.decode_cross_batch_order(
      @protocol.stringify_json(@protocol.encode_cross_batch_order(empty)),
    )
    is Ok(_),
  )
}

///|
test "future explicitly named board does not collide with generated remnant" {
  let raw = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let future = @panelsaw.StockItem::new_board("X-R-B1-N2", 1000, 500, "OAK", 18)
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: { items: [raw], },
    batches: [input_step("X", 600, []), input_step("Y", 300, [future])],
  }
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  for row in cmp.rows {
    assert_true(row.is_valid)
    assert_false(row.aborted)
    assert_eq(row.delivered_part_count, 2)
  }
}

///|
test "rejected duplicate cannot change external area of earlier additions" {
  for used in [true, false] {
    for duplicate in [true, false] {
      let opening = @panelsaw.Inventory::new()
      if !used {
        opening.items.push(
          @panelsaw.StockItem::new_board("B", 600, 500, "OAK", 18),
        )
      }
      let x = @panelsaw.StockItem::new_board(
        "X",
        if used {
          600
        } else {
          400
        },
        500,
        "OAK",
        18,
      )
      let y = @panelsaw.StockItem::new_board(
        if duplicate {
          "X"
        } else {
          "Y"
        },
        900,
        500,
        "OAK",
        18,
      )
      let doc : @protocol.CrossBatchOrderDoc = {
        initial_inventory: opening,
        batches: [input_step("A", 600, [x]), input_step("B", 900, [y])],
      }
      let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
      assert_eq(cmp.rows.length(), 3)
      for row in cmp.rows {
        assert_eq(row.is_valid, !duplicate)
        assert_eq(row.aborted, duplicate)
        assert_eq(row.delivered_part_count, if duplicate { 1 } else { 2 })
        assert_eq(
          row.external_input_material_area,
          if duplicate {
            300000L
          } else {
            750000L
          },
        )
        assert_eq(row.cross_batch_utilization_bps, Some(10000L))
      }
    }
  }
}

///|
test "skipped additions cannot reprice stock used before the failure" {
  let board = @panelsaw.StockItem::new_board("B", 1000, 500, "OAK", 18)
  for id in ["B", "NEXT"] {
    let future = @panelsaw.StockItem::new_board(id, 2000, 500, "OAK", 18)
    let doc : @protocol.CrossBatchOrderDoc = {
      initial_inventory: { items: [board], },
      batches: [
        input_step("A", 600, []),
        input_step("B", 5000, []),
        input_step("SKIP", 300, [future]),
      ],
    }
    let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
    assert_true(cmp.best_strategy_id is None)
    for row in cmp.rows {
      assert_eq(row.failed_batch_id, Some("B"))
      assert_eq(row.skipped_batch_ids, ["SKIP"])
      assert_eq(row.external_input_material_area, 500000L)
      assert_eq(row.cross_batch_utilization_bps, Some(6000L))
    }
  }
}

///|
test "opening remnant is external once, its reissued child is internal" {
  let root = @panelsaw.StockItem::new_board("root", 1200, 500, "OAK", 18)
  let rem = @panelsaw.StockItem::new_remnant("R", root, "past", 2, 1000, 500)
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: { items: [rem], },
    batches: [input_step("A", 600, []), input_step("B", 300, [])],
  }
  for row in @protocol.compare_cross_batch_strategies(doc, VerticalFirst).rows {
    assert_true(row.is_valid)
    assert_eq(row.consumed_remnant_count, 2)
    assert_eq(row.processed_material_area, 698500L)
    assert_eq(row.external_input_material_area, 500000L)
    assert_eq(row.cross_batch_utilization_bps, Some(9000L))
  }
}

///|
test "a zero-cut ledger is bound to the full external order" {
  // With no remainder or kerf, these metadata changes leave the area equal.
  let board = @panelsaw.StockItem::new_board("raw", 600, 500, "OAK", 18)
  let initial : @panelsaw.Inventory = { items: [board], }
  let step = input_step("cut", 600, [])
  let (plan, closing) = @panelsaw.plan_batch(
    initial.clone(),
    step.order,
    RemnantFirst,
    VerticalFirst,
  )
  let ledger : Array[@panelsaw.BatchRecord] = [
    {
      added_new_boards: [],
      order: step.order,
      plan,
      closing_inventory: closing,
    },
  ]
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: initial,
    batches: [step],
  }
  let ok = @protocol.validate_ledger_against_order(doc, initial, ledger)
  assert_true(ok.is_valid)
  assert_eq(ok.area_balance_error, 0L)
  assert_true(ok.recomputed_stats is Some(_))
  let part = step.order.parts[0]
  let rotated : @panelsaw.OrderPart = {
    ..part,
    part: { ..part.part, allow_rotate: true, },
  }
  let auxiliary = @panelsaw.StockItem::new_board("extra", 100, 100, "OAK", 18)
  let alternatives : Array[
    (@protocol.CrossBatchOrderDoc, @panelsaw.BatchValidationCode),
  ] = [
    (
      { ..doc, initial_inventory: @panelsaw.Inventory::new(), },
      StockStateMismatch,
    ),
    (
      { ..doc, batches: [{ ..step, added_new_boards: [auxiliary], }], },
      StockStateMismatch,
    ),
    (
      {
        ..doc,
        batches: [{ ..step, order: { ..step.order, parts: [rotated], }, }],
      },
      InvalidBatchInput,
    ),
    (
      {
        ..doc,
        batches: [
          {
            ..step,
            order: { ..step.order, remnant_trim: ExplicitRetrim(1, 0, 0, 0), },
          },
        ],
      },
      EffectiveRulesMismatch,
    ),
    (
      {
        ..doc,
        batches: [
          {
            ..step,
            order: {
              ..step.order,
              recovery: @panelsaw.RecoveryRules::strict(101, 100, 0L),
            },
          },
        ],
      },
      InvalidRecoveryRules,
    ),
  ]
  for (other, code) in alternatives {
    let rejected = @protocol.validate_ledger_against_order(
      other, initial, ledger,
    )
    assert_false(rejected.is_valid)
    assert_eq(rejected.issues[0].code, code)
    assert_true(rejected.recomputed_stats is None)
  }
  let again = @protocol.validate_ledger_against_order(doc, initial, ledger)
  assert_eq(again, ok)
}

///|
test "stock metadata diagnostics identify the field on the correct side" {
  let original = @panelsaw.StockItem::new_board(
    "raw",
    600,
    500,
    "OAK",
    18,
    source_batch_id="INITIAL",
  )
  let replacement = { ..original, source_batch_id: "期初-南", }
  for added in [false, true] {
    let initial : @panelsaw.Inventory = {
      items: if added {
        []
      } else {
        [original]
      },
    }
    let step = input_step("test", 600, if added { [original] } else { [] })
    let (plan, closing) = @panelsaw.plan_batch_with_additions(
      initial.clone(),
      step.added_new_boards,
      step.order,
      RemnantFirst,
      VerticalFirst,
    )
    let ledger : Array[@panelsaw.BatchRecord] = [
      {
        added_new_boards: step.added_new_boards,
        order: step.order,
        plan,
        closing_inventory: closing,
      },
    ]
    let baseline : @protocol.CrossBatchOrderDoc = {
      initial_inventory: initial,
      batches: [step],
    }
    let control = @protocol.validate_ledger_against_order(
      baseline, initial, ledger,
    )
    assert_true(control.is_valid)
    let changed = if added {
      { ..baseline, batches: [{ ..step, added_new_boards: [replacement], }], }
    } else {
      { ..baseline, initial_inventory: { items: [replacement], }, }
    }
    let result = @protocol.validate_ledger_against_order(
      changed, initial, ledger,
    )
    assert_false(result.is_valid)
    let issue = result.issues[0]
    let name = if added { "added_new_boards" } else { "initial_inventory" }
    assert_eq(issue.code, StockStateMismatch)
    assert_eq(issue.stock_id, Some("raw"))
    assert_eq(issue.expected, "\{name}[0].source_batch_id = \"期初-南\"")
    assert_eq(issue.actual, "\{name}[0].source_batch_id = \"INITIAL\"")
  }
}
