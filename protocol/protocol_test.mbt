///|
test "protocol: exact Int64 decimal string round-trip across JS unsafe boundaries" {
  let values : Array[Int64] = [
    0L,
    1L,
    500000L,
    9007199254740991L,
    9007199254740992L,
    9007199254740993L,
    @panelsaw.MAX_SAFE_AREA,
  ]
  for v in values {
    let encoded = @protocol.stringify_json(@protocol.encode_i64_string(v))
    let parsed = @protocol.parse_json_strict(encoded).unwrap()
    let decoded = @protocol.decode_i64_exact(parsed, "$.val").unwrap()
    assert_eq(decoded, v)
  }

  // Raw JSON number > 2^53 - 1 must be rejected as UnsafeJsonNumberPrecision
  let unsafe_num = @protocol.parse_json_strict("9007199254740993").unwrap()
  match @protocol.decode_i64_exact(unsafe_num, "$.area") {
    Err(e) => assert_eq(e.code, UnsafeJsonNumberPrecision)
    Ok(_) => assert_true(false)
  }

  // Float number rejected as NonIntegerNumber
  let frac_num = @protocol.parse_json_strict("100.5").unwrap()
  match @protocol.decode_i32(frac_num, "$.width") {
    Err(e) => assert_eq(e.code, NonIntegerNumber)
    Ok(_) => assert_true(false)
  }

  // Int64 overflow rejected as IntegerOverflow
  let huge = @protocol.parse_json_strict("\"99999999999999999999\"").unwrap()
  match @protocol.decode_i64_exact(huge, "$.area") {
    Err(e) => assert_eq(e.code, IntegerOverflow)
    Ok(_) => assert_true(false)
  }
}

///|
test "protocol: single-board order and plan round-trip with Unicode and special chars" {
  let doc : @protocol.SingleBoardOrderDoc = {
    board: { width: 1000, height: 600, },
    rules: @panelsaw.CutRules::simple(3, 3),
    parts: [
      {
        id: " 门板-A1/特选 ",
        width: 600,
        height: 300,
        allow_rotate: false,
      },
      { id: "P2", width: 400, height: 290, allow_rotate: false, },
      { id: "P3", width: 390, height: 590, allow_rotate: false, },
    ],
  }
  let order_json = @protocol.stringify_json(
    @protocol.encode_single_board_order(doc),
  )
  let decoded_order = @protocol.decode_single_board_order(order_json).unwrap()
  assert_eq(decoded_order, doc)

  let (plan, val) = @panelsaw.plan_and_validate(
    doc.board,
    doc.rules,
    doc.parts,
    VerticalFirst,
  )
  assert_true(val.is_valid)
  let plan_json = @protocol.stringify_json(
    @protocol.encode_single_board_plan(plan, validation=Some(val)),
  )
  let decoded_plan = @protocol.decode_single_board_plan(plan_json).unwrap()
  assert_eq(decoded_plan, plan)
  // Re-validate decoded plan independently
  let reval = @panelsaw.validate_plan_against(
    doc.board,
    doc.rules,
    doc.parts,
    decoded_plan,
  )
  assert_true(reval.is_valid)
  assert_eq(reval.area_balance_error, 0L)

  let bad_board : @panelsaw.Board = { ..doc.board, width: 0, }
  let (invalid_plan, invalid_validation) = @panelsaw.plan_and_validate(
    bad_board,
    doc.rules,
    doc.parts,
    VerticalFirst,
  )
  assert_false(invalid_plan.input_issues.is_empty())
  let projected = @protocol.decode_single_board_plan(
    @protocol.stringify_json(
      @protocol.encode_single_board_plan(
        invalid_plan,
        validation=Some(invalid_validation),
      ),
    ),
  ).unwrap()
  assert_true(projected.input_issues.is_empty())
}

///|
test "protocol: multi-board order, plan, and cross-batch ledger round-trip" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "橡木 实木", 18),
    )
    is Ok(_),
  )
  let order_a : @panelsaw.BatchOrder = {
    batch_id: "ORDER-A",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "橡木 实木",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let mb_doc : @protocol.MultiBoardOrderDoc = {
    opening_inventory: inv,
    added_new_boards: [],
    order: order_a,
  }
  let mb_json = @protocol.stringify_json(
    @protocol.encode_multi_board_order(mb_doc),
  )
  let mb_dec = @protocol.decode_multi_board_order(mb_json).unwrap()
  assert_eq(mb_dec, mb_doc)

  let (plan_a, close_a) = @panelsaw.plan_batch(
    inv,
    order_a,
    RemnantFirst,
    VerticalFirst,
  )
  let val_a = @panelsaw.validate_batch_transition(
    inv,
    [],
    order_a,
    plan_a,
    close_a,
  )
  assert_true(val_a.is_valid)
  let mp_json = @protocol.stringify_json(
    @protocol.encode_multi_board_plan(plan_a, close_a, validation=Some(val_a)),
  )
  let (dec_plan, dec_close) = @protocol.decode_multi_board_plan(mp_json).unwrap()
  assert_eq(dec_plan, plan_a)
  assert_eq(dec_close, close_a)

  let raw = inv.items[0]
  let rem = @panelsaw.StockItem::new_remnant(
    "OLD-REM", raw, "PAST", 2, 300, 500,
  )
  let invalid_opening : @panelsaw.Inventory = { items: [raw, rem], }
  let (invalid, closing) = @panelsaw.plan_batch(
    invalid_opening,
    order_a,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(invalid.input_issues[0].code, ParentStillAvailable)
  let (projected, projected_closing) = @protocol.decode_multi_board_plan(
    @protocol.stringify_json(
      @protocol.encode_multi_board_plan(invalid, closing),
    ),
  ).unwrap()
  assert_true(projected.input_issues.is_empty())
  let revalidated = @panelsaw.validate_batch_transition(
    invalid_opening,
    [],
    order_a,
    projected,
    projected_closing,
  )
  assert_eq(revalidated.issues[0].code, ParentStillAvailable)
  let external = @panelsaw.validate_batch_transition(
    inv,
    [],
    order_a,
    invalid,
    closing,
  )
  assert_eq(external.issues[0].code, InvalidBatchPlanStatus)

  // Cross-batch ledger round-trip
  let ledger_json = @protocol.stringify_json(
    @protocol.encode_cross_batch_ledger(
      inv,
      [
        {
          added_new_boards: [],
          order: order_a,
          plan: plan_a,
          closing_inventory: close_a,
        },
      ],
      val_a,
    ),
  )
  let (dec_init, dec_batches) = @protocol.decode_cross_batch_ledger(ledger_json).unwrap()
  assert_eq(dec_init, inv)
  assert_eq(dec_batches.length(), 1)
  assert_true(
    @panelsaw.validate_multi_batch_sequence(dec_init, dec_batches).is_valid,
  )
}

///|
test "protocol: strict error diagnostics (duplicate key, unknown field, version, kind, enum, depth)" {
  // Duplicate key
  let dup_src = "{\"schema_version\":1,\"kind\":\"single_board_order\",\"kind\":\"single_board_order\"}"
  match @protocol.parse_json_strict(dup_src) {
    Err(e) => {
      assert_eq(e.code, DuplicateJsonKey)
      assert_eq(e.path, "$.kind")
    }
    Ok(_) => assert_true(false)
  }

  // Unsupported schema_version
  let bad_ver = "{\"schema_version\":2,\"kind\":\"single_board_order\",\"board\":{\"width\":1000,\"height\":500},\"rules\":{\"kerf\":3,\"max_stages\":2},\"parts\":[]}"
  match @protocol.decode_single_board_order(bad_ver) {
    Err(e) => assert_eq(e.code, UnsupportedSchemaVersion)
    Ok(_) => assert_true(false)
  }

  // Unknown field (typo "kerff")
  let bad_field = "{\"schema_version\":1,\"kind\":\"single_board_order\",\"board\":{\"width\":1000,\"height\":500},\"rules\":{\"kerff\":3,\"max_stages\":2},\"parts\":[]}"
  match @protocol.decode_single_board_order(bad_field) {
    Err(e) => {
      assert_eq(e.code, UnknownField)
      assert_eq(e.path, "$.rules.kerff")
    }
    Ok(_) => assert_true(false)
  }

  // Wrong document kind
  let wrong_kind = "{\"schema_version\":1,\"kind\":\"multi_board_order\",\"board\":{\"width\":1000,\"height\":500},\"rules\":{\"kerf\":3,\"max_stages\":2},\"parts\":[]}"
  match @protocol.decode_single_board_order(wrong_kind) {
    Err(e) => assert_eq(e.code, InvalidDocumentKind)
    Ok(_) => assert_true(false)
  }

  // Invalid enum value
  let bad_enum = "{\"schema_version\":1,\"kind\":\"multi_board_order\",\"opening_inventory\":[{\"id\":\"B1\",\"kind\":\"invalid_kind\",\"width\":1000,\"height\":500,\"material\":\"OAK\",\"thickness\":18}],\"order\":{\"batch_id\":\"B1\",\"parts\":[],\"rules\":{\"kerf\":3,\"max_stages\":2},\"recovery\":{}}}"
  match @protocol.decode_multi_board_order(bad_enum) {
    Err(e) => assert_eq(e.code, InvalidEnumValue)
    Ok(_) => assert_true(false)
  }

  // Nesting depth > MAX_JSON_DEPTH (64)
  let buf = StringBuilder()
  for _i = 0; _i < 70; _i = _i + 1 {
    buf.write_char('[')
  }
  for _i = 0; _i < 70; _i = _i + 1 {
    buf.write_char(']')
  }
  match @protocol.parse_json_strict(buf.to_string()) {
    Err(e) => assert_eq(e.code, NestingTooDeep)
    Ok(_) => assert_true(false)
  }
}

///|
test "validate_ledger_against_order rejects external width, kerf, inventory, batch-count, and batch-order tampering" {
  let init_inv = @panelsaw.Inventory::new()
  assert_true(
    init_inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let r_k3 = @panelsaw.CutRules::simple(3, 2)
  let rec = @panelsaw.RecoveryRules::strict(100, 100, 0L)
  let ord_a : @panelsaw.BatchOrder = {
    batch_id: "ORD-A",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: r_k3,
    remnant_trim: NoRetrim,
    recovery: rec,
  }
  let ord_b : @panelsaw.BatchOrder = {
    batch_id: "ORD-B",
    parts: [
      {
        part: { id: "B1P", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: r_k3,
    remnant_trim: NoRetrim,
    recovery: rec,
  }
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: init_inv,
    batches: [
      { added_new_boards: [], order: ord_a, },
      { added_new_boards: [], order: ord_b, },
    ],
  }
  // Build genuine ledger
  let working = init_inv.clone()
  let (pa, ca) = @panelsaw.plan_batch(
    working,
    ord_a,
    RemnantFirst,
    VerticalFirst,
  )
  assert_true(working.commit_batch([], ord_a, pa, ca).is_valid)
  let (pb, cb) = @panelsaw.plan_batch(
    working,
    ord_b,
    RemnantFirst,
    VerticalFirst,
  )
  assert_true(working.commit_batch([], ord_b, pb, cb).is_valid)
  let recs : Array[@panelsaw.BatchRecord] = [
    { added_new_boards: [], order: ord_a, plan: pa, closing_inventory: ca, },
    { added_new_boards: [], order: ord_b, plan: pb, closing_inventory: cb, },
  ]

  // 1. Original order passes
  let ok_res = @protocol.validate_ledger_against_order(doc, init_inv, recs)
  assert_true(ok_res.is_valid)
  assert_eq(ok_res.area_balance_error, 0L)

  // 2. External width 600 -> 601 rejected
  let ord_a_601 : @panelsaw.BatchOrder = {
    ..ord_a,
    parts: [
      {
        part: { id: "A1", width: 601, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
  }
  let res_601 = @protocol.validate_ledger_against_order(
    {
      initial_inventory: init_inv,
      batches: [
        { added_new_boards: [], order: ord_a_601, },
        { added_new_boards: [], order: ord_b, },
      ],
    },
    init_inv,
    recs,
  )
  assert_false(res_601.is_valid)

  // 3. External kerf 3 -> 4 rejected
  let ord_a_k4 : @panelsaw.BatchOrder = {
    ..ord_a,
    rules: @panelsaw.CutRules::simple(4, 2),
  }
  let res_k4 = @protocol.validate_ledger_against_order(
    {
      initial_inventory: init_inv,
      batches: [
        { added_new_boards: [], order: ord_a_k4, },
        { added_new_boards: [], order: ord_b, },
      ],
    },
    init_inv,
    recs,
  )
  assert_false(res_k4.is_valid)

  // 4. External inventory modified rejected
  let alt_inv = @panelsaw.Inventory::new()
  assert_true(
    alt_inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1200, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let res_inv = @protocol.validate_ledger_against_order(
    { ..doc, initial_inventory: alt_inv, },
    init_inv,
    recs,
  )
  assert_false(res_inv.is_valid)

  // 5. Batch deleted rejected
  let res_del = @protocol.validate_ledger_against_order(
    {
      initial_inventory: init_inv,
      batches: [{ added_new_boards: [], order: ord_a, }],
    },
    init_inv,
    recs,
  )
  assert_false(res_del.is_valid)

  // 6. Batch order swapped rejected
  let res_swap = @protocol.validate_ledger_against_order(
    {
      initial_inventory: init_inv,
      batches: [
        { added_new_boards: [], order: ord_b, },
        { added_new_boards: [], order: ord_a, },
      ],
    },
    init_inv,
    recs,
  )
  assert_false(res_swap.is_valid)
}

///|
test "compare_cross_batch_strategies isolates snapshots and never double-counts internal recycled remnants" {
  let init_inv = @panelsaw.Inventory::new()
  assert_true(
    init_inv.add_new_board(
      @panelsaw.StockItem::new_board("B-NEW-1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  assert_true(
    init_inv.add_new_board(
      @panelsaw.StockItem::new_board("B-NEW-2", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let r_k3 = @panelsaw.CutRules::simple(3, 2)
  let rec = @panelsaw.RecoveryRules::strict(100, 100, 0L)
  let doc : @protocol.CrossBatchOrderDoc = {
    initial_inventory: init_inv,
    batches: [
      {
        added_new_boards: [],
        order: {
          batch_id: "XB-1",
          parts: [
            {
              part: { id: "P1", width: 600, height: 500, allow_rotate: false, },
              material: "OAK",
              thickness: 18,
              grain: NoGrain,
            },
          ],
          rules: r_k3,
          remnant_trim: NoRetrim,
          recovery: rec,
        },
      },
      {
        added_new_boards: [],
        order: {
          batch_id: "XB-2",
          parts: [
            {
              part: { id: "P2", width: 300, height: 500, allow_rotate: false, },
              material: "OAK",
              thickness: 18,
              grain: NoGrain,
            },
          ],
          rules: r_k3,
          remnant_trim: NoRetrim,
          recovery: rec,
        },
      },
    ],
  }
  let cmp = @protocol.compare_cross_batch_strategies(doc, VerticalFirst)
  assert_eq(cmp.batch_count, 2)
  assert_eq(cmp.rows.length(), 3)
  assert_eq(cmp.best_strategy_id, Some("RemnantFirst+VerticalFirst"))

  // Verify RemnantFirst: external_input=500000 (NOT 698500!), util=450000/500000=9000 bps (0.9000)
  let mut found_rem = false
  let mut found_new = false
  for row in cmp.rows {
    assert_true(row.is_valid)
    assert_eq(row.area_balance_error, 0L)
    if row.stock_strategy == RemnantFirst {
      found_rem = true
      assert_eq(row.consumed_new_board_count, 1)
      assert_eq(row.consumed_new_board_area, 500000L)
      assert_eq(row.consumed_remnant_count, 1)
      assert_eq(row.consumed_remnant_area, 198500L)
      assert_eq(row.processed_material_area, 698500L)
      assert_eq(row.external_input_material_area, 500000L)
      assert_eq(row.cross_batch_utilization_bps, Some(9000L))
    }
    if row.stock_strategy == NewStockFirst {
      found_new = true
      assert_eq(row.consumed_new_board_count, 2)
      assert_eq(row.consumed_new_board_area, 1000000L)
      assert_eq(row.consumed_remnant_count, 0)
      assert_eq(row.external_input_material_area, 1000000L)
      assert_eq(row.cross_batch_utilization_bps, Some(4500L))
    }
  }
  assert_true(found_rem)
  assert_true(found_new)
}
