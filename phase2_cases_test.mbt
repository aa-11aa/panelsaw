///|
test "phase2 case 1: cross-order remnant reuse (1000x500 -> 600x500 -> 300x500)" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let init_snap = inv.clone()

  let rules = @panelsaw.CutRules::simple(3, 2)
  let recovery = @panelsaw.RecoveryRules::strict(100, 100, 0L)

  // Order A: 600x500
  let order_a : @panelsaw.BatchOrder = {
    batch_id: "ORDER-A",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (plan_a, closing_a) = @panelsaw.plan_batch(
    inv,
    order_a,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_a.status, Complete)
  assert_eq(plan_a.stats.delivered_parts_area, 300000L)
  assert_eq(plan_a.stats.kerf_loss, 1500L)
  assert_eq(plan_a.stats.recovered_remnant_area, 198500L)
  assert_eq(plan_a.stats.scrap_area, 0L)
  assert_eq(plan_a.assignments.length(), 1)
  assert_eq(plan_a.assignments[0].recovered_remnants.length(), 1)
  let rem_a = plan_a.assignments[0].recovered_remnants[0]
  assert_eq(rem_a.width, 397)
  assert_eq(rem_a.height, 500)
  let commit_a = inv.commit_batch([], order_a, plan_a, closing_a)
  assert_true(commit_a.is_valid)
  assert_eq(commit_a.area_balance_error, 0L)

  // Order B: 300x500 reusing Order A's 397x500 remnant; must consume 0 new boards
  let order_b : @panelsaw.BatchOrder = {
    batch_id: "ORDER-B",
    parts: [
      {
        part: { id: "B1", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (plan_b, closing_b) = @panelsaw.plan_batch(
    inv,
    order_b,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_b.status, Complete)
  assert_eq(plan_b.stats.consumed_new_board_count, 0)
  assert_eq(plan_b.stats.consumed_new_board_area, 0L)
  assert_eq(plan_b.stats.consumed_remnant_count, 1)
  assert_eq(plan_b.stats.consumed_remnant_area, 198500L)
  assert_eq(plan_b.stats.delivered_parts_area, 150000L)
  assert_eq(plan_b.stats.kerf_loss, 1500L)
  assert_eq(plan_b.stats.recovered_remnant_area, 0L)
  assert_eq(plan_b.stats.scrap_area, 47000L)
  assert_eq(plan_b.stats.closing_available_area, 0L)
  assert_eq(plan_b.assignments[0].scrap_records.length(), 1)
  assert_eq(plan_b.assignments[0].scrap_records[0].rect.width, 94)
  assert_eq(plan_b.assignments[0].scrap_records[0].rect.height, 500)
  let commit_b = inv.commit_batch([], order_b, plan_b, closing_b)
  assert_true(commit_b.is_valid)
  assert_eq(commit_b.area_balance_error, 0L)

  // Independent cumulative cross-batch ledger verification:
  // 500000 = 300000 + 150000 + 1500 + 1500 + 47000
  let seq_val = @panelsaw.validate_multi_batch_sequence(init_snap, [
    {
      added_new_boards: [],
      order: order_a,
      plan: plan_a,
      closing_inventory: closing_a,
    },
    {
      added_new_boards: [],
      order: order_b,
      plan: plan_b,
      closing_inventory: closing_b,
    },
  ])
  assert_true(seq_val.is_valid)
  assert_eq(seq_val.area_balance_error, 0L)
  match seq_val.recomputed_stats {
    Some(st) => {
      assert_eq(st.opening_available_area, 500000L)
      assert_eq(st.delivered_parts_area, 450000L)
      assert_eq(st.kerf_loss, 3000L)
      assert_eq(st.scrap_area, 47000L)
      assert_eq(st.closing_available_area, 0L)
    }
    None => assert_true(false)
  }
}

///|
test "phase2 case 2: recovery threshold boundaries (99/100/101 width and exact/minus-1 area)" {
  // Strict width & height threshold = 100 mm, swap explicitly forbidden.
  let rules_w = @panelsaw.RecoveryRules::strict(100, 100, 0L)
  let r99 : @panelsaw.Rect = { x: 0, y: 0, width: 99, height: 500, }
  let r100 : @panelsaw.Rect = { x: 0, y: 0, width: 100, height: 500, }
  let r101 : @panelsaw.Rect = { x: 0, y: 0, width: 101, height: 500, }

  assert_false(@panelsaw.classify_remnant(r99, NoGrain, rules_w))
  assert_true(@panelsaw.classify_remnant(r100, NoGrain, rules_w))
  assert_true(@panelsaw.classify_remnant(r101, NoGrain, rules_w))

  // Area threshold exact equality (50000 mm^2) vs 1 mm^2 short (50001 mm^2)
  let rules_area_eq = @panelsaw.RecoveryRules::strict(100, 100, 50000L)
  let rules_area_plus1 = @panelsaw.RecoveryRules::strict(100, 100, 50001L)
  assert_true(@panelsaw.classify_remnant(r100, NoGrain, rules_area_eq))
  assert_false(@panelsaw.classify_remnant(r100, NoGrain, rules_area_plus1))

  // Verify swap-enabled only works for NoGrain, never for directional grain
  let rules_swap : @panelsaw.RecoveryRules = {
    min_width: 200,
    min_height: 100,
    min_area: 0L,
    allow_swap_dimensions: true,
  }
  let tall_narrow : @panelsaw.Rect = { x: 0, y: 0, width: 100, height: 300, }
  assert_true(@panelsaw.classify_remnant(tall_narrow, NoGrain, rules_swap))
  assert_false(
    @panelsaw.classify_remnant(tall_narrow, VerticalGrain, rules_swap),
  )
}

///|
test "phase2 case 3: duplicate remnant consumption across two subsequent orders rejected" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let rules = @panelsaw.CutRules::simple(3, 2)
  let recovery = @panelsaw.RecoveryRules::strict(100, 100, 0L)

  // Order A produces 397x500 remnant
  let order_a : @panelsaw.BatchOrder = {
    batch_id: "ORDER-A",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (plan_a, closing_a) = @panelsaw.plan_batch(
    inv,
    order_a,
    RemnantFirst,
    VerticalFirst,
  )
  assert_true(inv.commit_batch([], order_a, plan_a, closing_a).is_valid)
  let rem_id = plan_a.assignments[0].recovered_remnants[0].id

  // Order B validly consumes the 397x500 remnant
  let order_b : @panelsaw.BatchOrder = {
    batch_id: "ORDER-B",
    parts: [
      {
        part: { id: "B1", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let snap_before_b = inv.clone()
  let (plan_b, closing_b) = @panelsaw.plan_batch(
    inv,
    order_b,
    RemnantFirst,
    VerticalFirst,
  )
  assert_true(inv.commit_batch([], order_b, plan_b, closing_b).is_valid)

  // Order C maliciously attempts to consume the SAME remnant again using a plan generated
  // from the stale pre-B snapshot.
  let order_c : @panelsaw.BatchOrder = {
    batch_id: "ORDER-C",
    parts: [
      {
        part: { id: "C1", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (forged_plan_c, forged_closing_c) = @panelsaw.plan_batch(
    snap_before_b,
    order_c,
    RemnantFirst,
    VerticalFirst,
  )

  // Independent validator rejects second consumption of rem_id in ORDER-C
  let inv_before_c = inv.clone()
  let res_c = inv.commit_batch([], order_c, forged_plan_c, forged_closing_c)
  assert_false(res_c.is_valid)
  assert_eq(res_c.issues[0].code, StockAlreadyConsumed)
  assert_eq(res_c.issues[0].stock_id, Some(rem_id))
  assert_eq(res_c.issues[0].batch_id, Some("ORDER-C"))
  // Atomic commit guarantee: failed commit leaves inventory completely untouched
  assert_eq(inv, inv_before_c)
}

///|
test "phase2 case 4: strategy difference (NewStockFirst vs RemnantFirst)" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B-NEW", 1000, 500, "MDF", 18),
    )
    is Ok(_),
  )
  let seed_rem : @panelsaw.StockItem = {
    id: "R-EXIST",
    kind: ReusableRemnant,
    origin_board_id: "B-PREV",
    source_batch_id: "ORDER-PREV",
    source_node_id: Some(2),
    parent_stock_id: Some("B-PREV"),
    width: 397,
    height: 500,
    material: "MDF",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  assert_true(inv.add_remnant(seed_rem) is Ok(_))
  let inv_before = inv.clone()

  let order : @panelsaw.BatchOrder = {
    batch_id: "ORDER-CMP",
    parts: [
      {
        part: { id: "D1", width: 300, height: 500, allow_rotate: false, },
        material: "MDF",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }

  let cmp = @panelsaw.compare_strategies(inv, order, strategy_pairs=[
    (NewStockFirst, VerticalFirst),
    (RemnantFirst, VerticalFirst),
    (BestFit, VerticalFirst),
  ])
  // Snapshot isolation: original inventory must remain completely unmodified
  assert_eq(inv, inv_before)
  assert_eq(cmp.entries.length(), 3)

  let e_new = cmp.entries[0]
  let e_rem = cmp.entries[1]
  assert_eq(e_new.plan.status, Complete)
  assert_eq(e_rem.plan.status, Complete)
  assert_true(e_new.validation.is_valid)
  assert_true(e_rem.validation.is_valid)
  assert_eq(e_new.validation.area_balance_error, 0L)
  assert_eq(e_rem.validation.area_balance_error, 0L)

  // NewStockFirst consumes B-NEW (500000 mm^2), leaves R-EXIST untouched
  assert_eq(e_new.plan.stats.consumed_new_board_count, 1)
  assert_eq(e_new.plan.stats.consumed_new_board_area, 500000L)
  assert_eq(e_new.plan.stats.consumed_remnant_count, 0)
  assert_eq(e_new.projected_inventory.get("B-NEW").unwrap().status, Consumed)
  assert_eq(e_new.projected_inventory.get("R-EXIST").unwrap().status, Available)

  // RemnantFirst consumes R-EXIST (198500 mm^2), preserves B-NEW intact
  assert_eq(e_rem.plan.stats.consumed_new_board_count, 0)
  assert_eq(e_rem.plan.stats.consumed_new_board_area, 0L)
  assert_eq(e_rem.plan.stats.consumed_remnant_count, 1)
  assert_eq(e_rem.projected_inventory.get("B-NEW").unwrap().status, Available)
  assert_eq(e_rem.projected_inventory.get("R-EXIST").unwrap().status, Consumed)

  // Deterministic ranking prefers zero new-stock consumption (RemnantFirst / BestFit over NewStockFirst)
  let best = cmp.entries[cmp.best_index.unwrap()]
  assert_eq(best.plan.stats.consumed_new_board_area, 0L)
}

///|
test "phase2 case 5: continuous 3-batch lineage flow and cumulative area conservation" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B-ROOT", 1200, 600, "BIRCH", 15),
    )
    is Ok(_),
  )
  let init_snap = inv.clone()
  let rules = @panelsaw.CutRules::simple(3, 2)
  let recovery = @panelsaw.RecoveryRules::strict(100, 100, 0L)

  // Batch 1: cut 400x600 -> recovers R1 (797x600)
  let o1 : @panelsaw.BatchOrder = {
    batch_id: "BCH-1",
    parts: [
      {
        part: { id: "P1", width: 400, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (p1, c1) = @panelsaw.plan_batch(inv, o1, RemnantFirst, VerticalFirst)
  assert_true(inv.commit_batch([], o1, p1, c1).is_valid)
  let r1_id = p1.assignments[0].recovered_remnants[0].id
  assert_eq(p1.assignments[0].recovered_remnants[0].width, 797)

  // Batch 2: reuse R1 (797x600), cut 300x600 -> recovers R2 (494x600)
  let o2 : @panelsaw.BatchOrder = {
    batch_id: "BCH-2",
    parts: [
      {
        part: { id: "P2", width: 300, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (p2, c2) = @panelsaw.plan_batch(inv, o2, RemnantFirst, VerticalFirst)
  assert_true(inv.commit_batch([], o2, p2, c2).is_valid)
  let r2_id = p2.assignments[0].recovered_remnants[0].id
  assert_eq(p2.assignments[0].recovered_remnants[0].width, 494)

  // Batch 3: reuse R2 (494x600), cut 250x600 -> recovers R3 (241x600)
  let o3 : @panelsaw.BatchOrder = {
    batch_id: "BCH-3",
    parts: [
      {
        part: { id: "P3", width: 250, height: 600, allow_rotate: false, },
        material: "BIRCH",
        thickness: 15,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (p3, c3) = @panelsaw.plan_batch(inv, o3, RemnantFirst, VerticalFirst)
  assert_true(inv.commit_batch([], o3, p3, c3).is_valid)
  let r3_id = p3.assignments[0].recovered_remnants[0].id
  assert_eq(p3.assignments[0].recovered_remnants[0].width, 241)

  // Verify complete lineage chain: R3 -> R2 -> R1 -> B-ROOT
  let lineage = inv.trace_lineage(r3_id)
  assert_eq(lineage, Ok([r3_id, r2_id, r1_id, "B-ROOT"]))
  assert_eq(inv.get(r3_id).unwrap().origin_board_id, "B-ROOT")

  // Cumulative 3-batch area conservation:
  // 1200*600 = 720000 = (240000 + 180000 + 150000) + (1800*3) + 0 + (241*600)
  // 720000 = 570000 + 5400 + 144600
  let seq_val = @panelsaw.validate_multi_batch_sequence(init_snap, [
    { added_new_boards: [], order: o1, plan: p1, closing_inventory: c1, },
    { added_new_boards: [], order: o2, plan: p2, closing_inventory: c2, },
    { added_new_boards: [], order: o3, plan: p3, closing_inventory: c3, },
  ])
  assert_true(seq_val.is_valid)
  assert_eq(seq_val.area_balance_error, 0L)
  match seq_val.recomputed_stats {
    Some(st) => {
      assert_eq(st.opening_available_area, 720000L)
      assert_eq(st.delivered_parts_area, 570000L)
      assert_eq(st.kerf_loss, 5400L)
      assert_eq(st.scrap_area, 0L)
      assert_eq(st.closing_available_area, 144600L)
    }
    None => assert_true(false)
  }
}

///|
test "phase2: material, thickness, grain restrictions, and multi-board different sizes" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board(
        "B-OAK-18-H",
        1000,
        500,
        "OAK",
        18,
        grain=HorizontalGrain,
      ),
    )
    is Ok(_),
  )
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board(
        "B-WALNUT-18",
        800,
        400,
        "WALNUT",
        18,
        grain=NoGrain,
      ),
    )
    is Ok(_),
  )
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board(
        "B-OAK-25",
        900,
        500,
        "OAK",
        25,
        grain=NoGrain,
      ),
    )
    is Ok(_),
  )

  let order : @panelsaw.BatchOrder = {
    batch_id: "MIX-1",
    parts: [
      // Matches B-OAK-18-H unrotated (Horizontal == Horizontal)
      {
        part: { id: "OAK-H", width: 400, height: 200, allow_rotate: true, },
        material: "OAK",
        thickness: 18,
        grain: HorizontalGrain,
      },
      // Matches B-OAK-18-H ONLY rotated 90 deg (Vertical vs Horizontal, allow_rotate=true -> 200x400)
      {
        part: { id: "OAK-V-ROT", width: 400, height: 200, allow_rotate: true, },
        material: "OAK",
        thickness: 18,
        grain: VerticalGrain,
      },
      // Matches B-WALNUT-18
      {
        part: { id: "WAL-1", width: 500, height: 300, allow_rotate: false, },
        material: "WALNUT",
        thickness: 18,
        grain: NoGrain,
      },
      // Incompatible thickness (OAK 12mm does not exist)
      {
        part: {
          id: "OAK-12-MISS",
          width: 200,
          height: 200,
          allow_rotate: true,
        },
        material: "OAK",
        thickness: 12,
        grain: NoGrain,
      },
      // Incompatible grain (Vertical vs Horizontal with allow_rotate=false)
      {
        part: {
          id: "OAK-V-NOROT",
          width: 200,
          height: 200,
          allow_rotate: false,
        },
        material: "OAK",
        thickness: 18,
        grain: VerticalGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }

  let (plan, closing) = @panelsaw.plan_batch(inv, order, BestFit, VerticalFirst)
  assert_eq(plan.status, Partial)
  assert_eq(plan.stats.delivered_part_count, 3)
  assert_eq(plan.unplaced_part_ids, ["OAK-12-MISS", "OAK-V-NOROT"])
  let v = @panelsaw.validate_batch_transition(inv, [], order, plan, closing)
  assert_true(v.is_valid)
  assert_eq(v.area_balance_error, 0L)

  // Verify determinism across repeated runs
  let (plan2, closing2) = @panelsaw.plan_batch(
    inv,
    order,
    BestFit,
    VerticalFirst,
  )
  assert_eq(plan, plan2)
  assert_eq(closing, closing2)
}

///|
test "phase2: remnant no double-trim default vs explicit retrim" {
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "PLY", 18),
    )
    is Ok(_),
  )
  let order1 : @panelsaw.BatchOrder = {
    batch_id: "TRIM-1",
    parts: [
      {
        part: { id: "T1", width: 400, height: 480, allow_rotate: false, },
        material: "PLY",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::uniform_trim(3, 10, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  // Usable = 980x480, cut 400x480 -> remnant 577x480 (already trimmed!)
  let (p1, c1) = @panelsaw.plan_batch(inv, order1, RemnantFirst, VerticalFirst)
  assert_true(inv.commit_batch([], order1, p1, c1).is_valid)
  assert_eq(p1.stats.trim_loss, 29600L)

  // Batch 2 with NoRetrim: 577x480 part fits with 0 trim_loss and 0 cuts!
  let order2_no_retrim : @panelsaw.BatchOrder = {
    batch_id: "TRIM-2A",
    parts: [
      {
        part: { id: "T2", width: 577, height: 480, allow_rotate: false, },
        material: "PLY",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::uniform_trim(3, 10, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (p2a, c2a) = @panelsaw.plan_batch(
    inv,
    order2_no_retrim,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(p2a.status, Complete)
  assert_eq(p2a.stats.trim_loss, 0L)
  assert_true(
    @panelsaw.validate_batch_transition(inv, [], order2_no_retrim, p2a, c2a).is_valid,
  )

  // Batch 2 with ExplicitRetrim(5,5,5,5): usable = 567x470, trim_loss = 577*480 - 567*470 = 10470
  let order2_retrim : @panelsaw.BatchOrder = {
    batch_id: "TRIM-2B",
    parts: [
      {
        part: { id: "T2B", width: 567, height: 470, allow_rotate: false, },
        material: "PLY",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::uniform_trim(3, 10, 2),
    remnant_trim: ExplicitRetrim(5, 5, 5, 5),
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (p2b, c2b) = @panelsaw.plan_batch(
    inv,
    order2_retrim,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(p2b.status, Complete)
  assert_eq(p2b.stats.trim_loss, 10470L)
  let v2b = @panelsaw.validate_batch_transition(
    inv,
    [],
    order2_retrim,
    p2b,
    c2b,
  )
  assert_true(v2b.is_valid)
  assert_eq(v2b.area_balance_error, 0L)
}

///|
test "phase2 counterexamples: lineage tampering, cycle, fabricated inventory, wrong classification, overflow" {
  // 1. Tampered remnant origin_board_id & parent_stock_id
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let order : @panelsaw.BatchOrder = {
    batch_id: "TAMPER-1",
    parts: [
      {
        part: { id: "P1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan, closing) = @panelsaw.plan_batch(
    inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )

  // 1a. Tamper recovered remnant origin_board_id -> LineageOriginMismatch
  let bad_rem_origin = {
    ..plan.assignments[0].recovered_remnants[0],
    origin_board_id: "FAKE-BOARD",
  }
  let plan_bad_origin : @panelsaw.MultiBoardPlan = {
    ..plan,
    assignments: [
      { ..plan.assignments[0], recovered_remnants: [bad_rem_origin], },
    ],
  }
  let r_orig = @panelsaw.validate_batch_transition(
    inv,
    [],
    order,
    plan_bad_origin,
    closing,
  )
  assert_false(r_orig.is_valid)
  assert_eq(r_orig.issues[0].code, LineageOriginMismatch)

  // 1b. Tamper recovered remnant into scrap -> RemnantClassificationError
  let rem_leaf = plan.assignments[0].cut_plan.tree.remnant_nodes()[0]
  let plan_bad_class : @panelsaw.MultiBoardPlan = {
    ..plan,
    assignments: [
      {
        ..plan.assignments[0],
        recovered_remnants: [],
        scrap_records: [
          {
            stock_id: "B1",
            node_id: rem_leaf.id,
            rect: rem_leaf.rect,
            area: @panelsaw.rect_area(rem_leaf.rect),
          },
        ],
      },
    ],
  }
  let r_cls = @panelsaw.validate_batch_transition(
    inv,
    [],
    order,
    plan_bad_class,
    closing,
  )
  assert_false(r_cls.is_valid)
  assert_eq(r_cls.issues[0].code, RemnantClassificationError)

  // 1c. Fabricated extra stock item injected into closing inventory -> FabricatedInventory
  let closing_fake = closing.clone()
  closing_fake.items.push(
    @panelsaw.StockItem::new_board("B-PHANTOM", 500, 500, "OAK", 18),
  )
  let r_fab = @panelsaw.validate_batch_transition(
    inv,
    [],
    order,
    plan,
    closing_fake,
  )
  assert_false(r_fab.is_valid)
  assert_eq(r_fab.issues[0].code, FabricatedInventory)

  // 1d. Lineage cycle in opening inventory -> LineageCycleDetected
  let cyc_inv : @panelsaw.Inventory = {
    items: [
      {
        id: "R-A",
        kind: ReusableRemnant,
        origin_board_id: "B0",
        source_batch_id: "X",
        source_node_id: Some(1),
        parent_stock_id: Some("R-B"),
        width: 300,
        height: 300,
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
        status: Available,
        is_trimmed: true,
      },
      {
        id: "R-B",
        kind: ReusableRemnant,
        origin_board_id: "B0",
        source_batch_id: "X",
        source_node_id: Some(2),
        parent_stock_id: Some("R-A"),
        width: 300,
        height: 300,
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
        status: Available,
        is_trimmed: true,
      },
    ],
  }
  assert_true(cyc_inv.trace_lineage("R-A") is Err(_))
  let r_cyc = @panelsaw.validate_batch_transition(
    cyc_inv,
    [],
    order,
    plan,
    closing,
  )
  assert_false(r_cyc.is_valid)
  assert_eq(r_cyc.issues[0].code, LineageCycleDetected)

  // 1e. Scrapped material rejected on add_remnant
  let scrapped_item : @panelsaw.StockItem = {
    ..plan.assignments[0].recovered_remnants[0],
    id: "R-SCRAP",
    status: Scrapped,
  }
  assert_true(inv.add_remnant(scrapped_item) is Err(_))

  // 1f. Illegal grain rotation caught independently by batch validator
  let g_inv = @panelsaw.Inventory::new()
  assert_true(
    g_inv.add_new_board(
      @panelsaw.StockItem::new_board(
        "BG",
        1000,
        500,
        "OAK",
        18,
        grain=HorizontalGrain,
      ),
    )
    is Ok(_),
  )
  let g_order : @panelsaw.BatchOrder = {
    batch_id: "GRAIN-BAD",
    parts: [
      {
        part: { id: "GP", width: 200, height: 400, allow_rotate: true, },
        material: "OAK",
        thickness: 18,
        grain: HorizontalGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  // Plan with VerticalGrain (so GP rotates 90 deg -> 400x200), then validate against HorizontalGrain order!
  let g_order_alt : @panelsaw.BatchOrder = {
    ..g_order,
    parts: [{ ..g_order.parts[0], grain: VerticalGrain, }],
  }
  let (g_plan, g_closing) = @panelsaw.plan_batch(
    g_inv,
    g_order_alt,
    NewStockFirst,
    VerticalFirst,
  )
  assert_eq(g_plan.status, Complete)
  let r_grain = @panelsaw.validate_batch_transition(
    g_inv,
    [],
    g_order,
    g_plan,
    g_closing,
  )
  assert_false(r_grain.is_valid)
  assert_eq(r_grain.issues[0].code, IllegalGrainRotation)

  // 1g. Overflow-safe Int64 addition check
  assert_eq(@panelsaw.checked_add_i64(@panelsaw.MAX_SAFE_AREA, 1L), None)
  assert_eq(@panelsaw.checked_add_i64(-1L, 10L), None)
  assert_eq(@panelsaw.checked_add_i64(500000L, 250000L), Some(750000L))

  // 1h. No feasible stock returns NoPlanFound and is rejected by validator
  let empty_inv = @panelsaw.Inventory::new()
  let (no_plan, no_closing) = @panelsaw.plan_batch(
    empty_inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(no_plan.status, NoPlanFound)
  assert_eq(no_plan.unplaced_part_ids, ["P1"])
  assert_false(
    @panelsaw.validate_batch_transition(
      empty_inv,
      [],
      order,
      no_plan,
      no_closing,
    ).is_valid,
  )
}

///|
test "phase2.1 inventory integrity: all 8 double-counting and source-conflict counterexamples rejected" {
  let base_board = @panelsaw.StockItem::new_board("P1", 1000, 500, "OAK", 18)

  // 1. Available parent + Available child remnant coexisting -> ParentStillAvailable
  let inv1 = @panelsaw.Inventory::new()
  assert_true(inv1.add_new_board(base_board) is Ok(_))
  let r1 = @panelsaw.StockItem::new_remnant("R1", base_board, "B0", 2, 397, 500)
  match inv1.add_remnant(r1) {
    Err(iss) => assert_eq(iss.code, ParentStillAvailable)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv1.items.length(), 1)

  // 2. Scrapped parent producing an Available child remnant -> ParentScrapped
  let p_scrapped : @panelsaw.StockItem = {
    ..base_board,
    id: "P2",
    origin_board_id: "P2",
    status: Scrapped,
  }
  let inv2 : @panelsaw.Inventory = { items: [p_scrapped], }
  let r2 = @panelsaw.StockItem::new_remnant("R2", p_scrapped, "B0", 2, 300, 500)
  match inv2.add_remnant(r2) {
    Err(iss) => assert_eq(iss.code, ParentScrapped)
    Ok(_) => assert_true(false)
  }

  // 3. Child remnant dimensions exceeding known parent -> RemnantExceedsParent
  let p_consumed : @panelsaw.StockItem = {
    ..base_board,
    id: "P3",
    origin_board_id: "P3",
    status: Consumed,
  }
  let inv3 : @panelsaw.Inventory = { items: [p_consumed], }
  let r3 = @panelsaw.StockItem::new_remnant(
    "R3", p_consumed, "B0", 2, 1200, 500,
  )
  match inv3.add_remnant(r3) {
    Err(iss) => assert_eq(iss.code, RemnantExceedsParent)
    Ok(_) => assert_true(false)
  }

  // 4. Child material, thickness, and grain conflicts with known parent
  let p_grain : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board(
      "P4",
      1000,
      500,
      "OAK",
      18,
      grain=HorizontalGrain,
    ),
    status: Consumed,
  }
  let inv4 : @panelsaw.Inventory = { items: [p_grain], }
  let r4_mat : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("R4M", p_grain, "B0", 2, 300, 500),
    material: "MDF",
  }
  match inv4.add_remnant(r4_mat) {
    Err(iss) => assert_eq(iss.code, MaterialMismatch)
    Ok(_) => assert_true(false)
  }
  let r4_thick : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("R4T", p_grain, "B0", 2, 300, 500),
    thickness: 25,
  }
  match inv4.add_remnant(r4_thick) {
    Err(iss) => assert_eq(iss.code, ThicknessMismatch)
    Ok(_) => assert_true(false)
  }
  let r4_grain : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("R4G", p_grain, "B0", 2, 300, 500),
    grain: VerticalGrain,
  }
  match inv4.add_remnant(r4_grain) {
    Err(iss) => assert_eq(iss.code, IllegalGrainRotation)
    Ok(_) => assert_true(false)
  }

  // 5. Two different remnant IDs claiming same (parent, batch, node) -> DuplicateRemnantSource
  let inv5 : @panelsaw.Inventory = { items: [p_consumed], }
  let r5a = @panelsaw.StockItem::new_remnant(
    "R5A", p_consumed, "B0", 2, 300, 500,
  )
  let r5b = @panelsaw.StockItem::new_remnant(
    "R5B", p_consumed, "B0", 2, 300, 500,
  )
  assert_true(inv5.add_remnant(r5a) is Ok(_))
  match inv5.add_remnant(r5b) {
    Err(iss) => assert_eq(iss.code, DuplicateRemnantSource)
    Ok(_) => assert_true(false)
  }

  // 6 & 8. Direct Inventory struct construction bypassing add_remnant -> caught by validate_inventory_integrity and validate_batch_transition
  let bypassed_inv : @panelsaw.Inventory = { items: [base_board, r1], }
  let direct_errs = @panelsaw.validate_inventory_integrity(bypassed_inv)
  assert_true(direct_errs.length() > 0)
  assert_eq(direct_errs[0].code, ParentStillAvailable)

  let probe_order : @panelsaw.BatchOrder = {
    batch_id: "ORD-BYPASS",
    parts: [
      {
        part: { id: "X1", width: 200, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (bp, _) = @panelsaw.plan_batch(
    bypassed_inv,
    probe_order,
    RemnantFirst,
    VerticalFirst,
  )
  // Planner itself rejects corrupted opening inventory immediately
  assert_eq(bp.status, InvalidInput)
  assert_eq(bp.input_issues[0].code, ParentStillAvailable)

  // Even with a Complete plan crafted from a clean inventory, independent validator rejects bypassed_inv
  let clean_inv : @panelsaw.Inventory = {
    items: [{ ..base_board, status: Consumed, }, r1],
  }
  let (complete_plan, complete_close) = @panelsaw.plan_batch(
    clean_inv,
    probe_order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(complete_plan.status, Complete)
  let val_bypass = @panelsaw.validate_batch_transition(
    bypassed_inv,
    [],
    probe_order,
    complete_plan,
    complete_close,
  )
  assert_false(val_bypass.is_valid)
  assert_eq(val_bypass.issues[0].code, ParentStillAvailable)

  // 7. Historical remnant admitted first, then adding its parent later as Available -> ParentStillAvailable (rolled back)
  let inv7 = @panelsaw.Inventory::new()
  let hist_rem : @panelsaw.StockItem = {
    id: "R7",
    kind: ReusableRemnant,
    origin_board_id: "P7",
    source_batch_id: "B0",
    source_node_id: Some(2),
    parent_stock_id: Some("P7"),
    width: 400,
    height: 500,
    material: "OAK",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  // External historical remnant (parent absent from snapshot) is permitted cleanly
  assert_true(inv7.add_remnant(hist_rem) is Ok(_))
  assert_eq(@panelsaw.validate_inventory_integrity(inv7).length(), 0)
  // Later adding P7 as Available triggers ParentStillAvailable and rolls back
  match
    inv7.add_new_board(
      @panelsaw.StockItem::new_board("P7", 1000, 500, "OAK", 18),
    ) {
    Err(iss) => assert_eq(iss.code, ParentStillAvailable)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv7.items.length(), 1)
}

///|
test "phase2.1 overflow protection: MAX_SAFE_AREA boundaries, negatives, multi-term sum, util scaling, rollback" {
  let limit = @panelsaw.MAX_SAFE_AREA
  // Exact boundary
  assert_eq(@panelsaw.checked_add_i64(limit, 0L), Some(limit))
  assert_eq(@panelsaw.checked_add_i64(limit - 1L, 1L), Some(limit))
  assert_eq(@panelsaw.checked_mul_i64(limit, 1L), Some(limit))
  assert_eq(@panelsaw.checked_mul_i64(0L, limit), Some(0L))

  // MAX_SAFE_AREA + 1
  assert_eq(@panelsaw.checked_add_i64(limit, 1L), None)
  assert_eq(@panelsaw.checked_add_i64(limit + 1L, 0L), None)
  assert_eq(@panelsaw.checked_mul_i64(limit, 2L), None)

  // Illegal negative areas
  assert_eq(@panelsaw.checked_add_i64(-1L, 10L), None)
  assert_eq(@panelsaw.checked_add_i64(10L, -1L), None)
  assert_eq(@panelsaw.checked_mul_i64(-1L, 10L), None)
  assert_eq(@panelsaw.checked_util_bps(-1L, 100L), None)
  assert_eq(@panelsaw.checked_util_bps(10L, 0L), None)
  assert_eq(@panelsaw.checked_util_bps(101L, 100L), None)

  // Multi-term accumulation overflow vs exact fit
  assert_eq(
    @panelsaw.checked_add_many_i64([
      3_000_000_000_000_000_000L, 3_000_000_000_000_000_000L, 3_000_000_000_000_000_000L,
    ]),
    Some(limit),
  )
  assert_eq(
    @panelsaw.checked_add_many_i64([
      3_000_000_000_000_000_000L, 3_000_000_000_000_000_000L, 3_000_000_000_000_000_001L,
    ]),
    None,
  )

  // Utilization scaling: valid 10^12 mm^2 board works; intermediate scaling overflow returns None
  assert_eq(
    @panelsaw.checked_util_bps(500_000_000_000L, 1_000_000_000_000L),
    Some(5000L),
  )
  assert_eq(@panelsaw.checked_util_bps(limit, limit), None)

  // Failed overflow-limit order leaves original inventory completely unchanged
  let inv = @panelsaw.Inventory::new()
  assert_true(
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let inv_before = inv.clone()
  let bad_order : @panelsaw.BatchOrder = {
    batch_id: "OVF-1",
    parts: [
      {
        part: { id: "P1", width: 500, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: {
      min_width: 100,
      min_height: 100,
      min_area: limit + 1L,
      allow_swap_dimensions: false,
    },
  }
  let (bad_plan, bad_close) = @panelsaw.plan_batch(
    inv,
    bad_order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(bad_plan.status, InvalidInput)
  assert_eq(bad_plan.input_issues[0].code, InvalidRecoveryRules)
  let commit_res = inv.commit_batch([], bad_order, bad_plan, bad_close)
  assert_false(commit_res.is_valid)
  assert_eq(inv, inv_before)
}

///|
test "phase2.1 benchmark: plan_batch_with_additions (empty opening + 1000x500 added -> 2-batch reuse)" {
  // Benchmark:
  // Opening inventory: empty (0 mm^2)
  // Batch 1 added_new_boards: 1000x500 mm (500000 mm^2)
  // Order 1: 600x500 mm, kerf 3, no trim, recovery 100x100
  // Expected: opening=0, added=500000, parts=300000, kerf=1500, closing=198500, err=0
  // Batch 2 (no additions): 300x500 mm reusing 397x500 remnant -> added=0, parts=150000, kerf=1500, scrap=47000, closing=0
  let inv = @panelsaw.Inventory::new()
  let init_empty = inv.clone()
  let added1 : Array[@panelsaw.StockItem] = [
    @panelsaw.StockItem::new_board("B-ADD-1", 1000, 500, "OAK", 18),
  ]
  let rules = @panelsaw.CutRules::simple(3, 2)
  let recovery = @panelsaw.RecoveryRules::strict(100, 100, 0L)

  let ord1 : @panelsaw.BatchOrder = {
    batch_id: "ADD-B1",
    parts: [
      {
        part: { id: "A1", width: 600, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }

  let (p1, c1) = @panelsaw.plan_batch_with_additions(
    inv,
    added1,
    ord1,
    RemnantFirst,
    VerticalFirst,
  )
  // Trial planning must NOT mutate original inventory
  assert_eq(inv.items.length(), 0)
  assert_eq(p1.status, Complete)
  assert_eq(p1.stats.opening_available_area, 0L)
  assert_eq(p1.stats.added_new_board_area, 500000L)
  assert_eq(p1.stats.delivered_parts_area, 300000L)
  assert_eq(p1.stats.kerf_loss, 1500L)
  assert_eq(p1.stats.scrap_area, 0L)
  assert_eq(p1.stats.closing_available_area, 198500L)
  assert_eq(p1.events[0], AddedNewBoard("B-ADD-1", 500000L))

  // Directly validated and committed via independent validator & commit_batch
  let v1 = @panelsaw.validate_batch_transition(inv, added1, ord1, p1, c1)
  assert_true(v1.is_valid)
  assert_eq(v1.area_balance_error, 0L)
  let commit1 = inv.commit_batch(added1, ord1, p1, c1)
  assert_true(commit1.is_valid)
  assert_eq(inv.available_area(), Some(198500L))

  // Batch 2: reuse recovered 397x500 remnant without adding new boards
  let ord2 : @panelsaw.BatchOrder = {
    batch_id: "ADD-B2",
    parts: [
      {
        part: { id: "A2", width: 300, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules,
    remnant_trim: NoRetrim,
    recovery,
  }
  let (p2, c2) = @panelsaw.plan_batch_with_additions(
    inv,
    [],
    ord2,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(p2.status, Complete)
  assert_eq(p2.stats.opening_available_area, 198500L)
  assert_eq(p2.stats.added_new_board_area, 0L)
  assert_eq(p2.stats.consumed_new_board_count, 0)
  assert_eq(p2.stats.delivered_parts_area, 150000L)
  assert_eq(p2.stats.kerf_loss, 1500L)
  assert_eq(p2.stats.scrap_area, 47000L)
  assert_eq(p2.stats.closing_available_area, 0L)
  assert_true(inv.commit_batch([], ord2, p2, c2).is_valid)

  // End-to-end 2-batch sequence conservation: 0 + 500000 = 450000 + 3000 + 47000 + 0
  let seq = @panelsaw.validate_multi_batch_sequence(init_empty, [
    { added_new_boards: added1, order: ord1, plan: p1, closing_inventory: c1, },
    { added_new_boards: [], order: ord2, plan: p2, closing_inventory: c2, },
  ])
  assert_true(seq.is_valid)
  assert_eq(seq.area_balance_error, 0L)
  match seq.recomputed_stats {
    Some(st) => {
      assert_eq(st.opening_available_area, 0L)
      assert_eq(st.added_new_board_area, 500000L)
      assert_eq(st.delivered_parts_area, 450000L)
      assert_eq(st.kerf_loss, 3000L)
      assert_eq(st.scrap_area, 47000L)
      assert_eq(st.closing_available_area, 0L)
    }
    None => assert_true(false)
  }

  // compare_strategies_with_additions uses the exact same additions across all strategies
  let cmp = @panelsaw.compare_strategies_with_additions(
    init_empty,
    added1,
    ord1,
    strategy_pairs=[
      (NewStockFirst, VerticalFirst),
      (RemnantFirst, VerticalFirst),
      (BestFit, VerticalFirst),
    ],
  )
  assert_eq(init_empty.items.length(), 0)
  assert_eq(cmp.entries.length(), 3)
  for e in cmp.entries {
    assert_eq(e.plan.status, Complete)
    assert_eq(e.plan.stats.added_new_board_area, 500000L)
    assert_true(e.validation.is_valid)
    assert_eq(e.validation.area_balance_error, 0L)
  }

  // Reject invalid added boards: duplicate ID, wrong status, wrong kind, invalid dimensions
  let dup_added = [
    @panelsaw.StockItem::new_board("DUP", 1000, 500, "OAK", 18),
    @panelsaw.StockItem::new_board("DUP", 1000, 500, "OAK", 18),
  ]
  let (p_dup, _) = @panelsaw.plan_batch_with_additions(
    init_empty,
    dup_added,
    ord1,
    NewStockFirst,
    VerticalFirst,
  )
  assert_eq(p_dup.status, InvalidInput)
  assert_eq(p_dup.input_issues[0].code, DuplicateStockId)

  let consumed_added : Array[@panelsaw.StockItem] = [
    {
      ..@panelsaw.StockItem::new_board("BAD-ST", 1000, 500, "OAK", 18),
      status: Consumed,
    },
  ]
  let (p_st, _) = @panelsaw.plan_batch_with_additions(
    init_empty,
    consumed_added,
    ord1,
    NewStockFirst,
    VerticalFirst,
  )
  assert_eq(p_st.status, InvalidInput)
  assert_eq(p_st.input_issues[0].code, StockStateMismatch)

  let bad_dim_added = [
    @panelsaw.StockItem::new_board("BAD-DIM", 0, 500, "OAK", 18),
  ]
  let (p_dim, _) = @panelsaw.plan_batch_with_additions(
    init_empty,
    bad_dim_added,
    ord1,
    NewStockFirst,
    VerticalFirst,
  )
  assert_eq(p_dim.status, InvalidInput)
  assert_eq(p_dim.input_issues[0].code, InvalidStockItem)
}

///|
test "phase2.2 gap 1: direct-child cumulative area limit, batch conflict, exact equality, and 3-generation lineage" {
  let parent_p : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board("P", 1000, 500, "OAK", 18),
    status: Consumed,
  }
  let r1 = @panelsaw.StockItem::new_remnant("R1", parent_p, "B0", 2, 600, 500)
  let r2 = @panelsaw.StockItem::new_remnant("R2", parent_p, "B0", 3, 600, 500)

  // 1a. Two Available direct children sum to 600000 > 500000 -> ParentChildrenAreaExceeded
  let inv_over : @panelsaw.Inventory = { items: [parent_p, r1], }
  let inv_over_before = inv_over.clone()
  match inv_over.add_remnant(r2) {
    Err(iss) => {
      assert_eq(iss.code, ParentChildrenAreaExceeded)
      assert_eq(iss.stock_id, Some("P"))
      assert_eq(iss.board_id, Some("P"))
    }
    Ok(_) => assert_true(false)
  }
  // Admission failure rolls back inventory untouched
  assert_eq(inv_over, inv_over_before)

  // 1b. Direct Inventory struct bypass caught by validate_inventory_integrity and validate_batch_transition
  let bypassed_over : @panelsaw.Inventory = { items: [parent_p, r1, r2], }
  let errs_over = @panelsaw.validate_inventory_integrity(bypassed_over)
  assert_eq(errs_over.length(), 1)
  assert_eq(errs_over[0].code, ParentChildrenAreaExceeded)

  let probe_order : @panelsaw.BatchOrder = {
    batch_id: "ORD-OVER",
    parts: [
      {
        part: { id: "X1", width: 200, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let clean_inv : @panelsaw.Inventory = { items: [parent_p, r1], }
  let (clean_p, clean_c) = @panelsaw.plan_batch(
    clean_inv,
    probe_order,
    RemnantFirst,
    VerticalFirst,
  )
  let val_over = @panelsaw.validate_batch_transition(
    bypassed_over,
    [],
    probe_order,
    clean_p,
    clean_c,
  )
  assert_false(val_over.is_valid)
  assert_eq(val_over.issues[0].code, ParentChildrenAreaExceeded)

  // 1c. Attempting to bypass by changing source_batch_id on R2 -> BOTH ParentBatchConflict and ParentChildrenAreaExceeded
  let r2_diff_batch : @panelsaw.StockItem = { ..r2, source_batch_id: "B1", }
  let errs_bypass_batch = @panelsaw.validate_inventory_integrity({
    items: [parent_p, r1, r2_diff_batch],
  })
  let mut has_batch_conflict = false
  let mut has_area_exceeded = false
  for iss in errs_bypass_batch {
    if iss.code == ParentBatchConflict {
      has_batch_conflict = true
    }
    if iss.code == ParentChildrenAreaExceeded {
      has_area_exceeded = true
    }
  }
  assert_true(has_batch_conflict)
  assert_true(has_area_exceeded)

  // 1d. Consumed direct child R1 (300000) + Available direct child R2 (300000) still exceeds P (500000)
  let r1_consumed : @panelsaw.StockItem = { ..r1, status: Consumed, }
  let errs_hist = @panelsaw.validate_inventory_integrity({
    items: [parent_p, r1_consumed, r2],
  })
  assert_eq(errs_hist.length(), 1)
  assert_eq(errs_hist[0].code, ParentChildrenAreaExceeded)

  // 1e. Cumulative direct-child area strictly equal to parent area (300000 + 200000 == 500000) -> valid
  let r2_exact = @panelsaw.StockItem::new_remnant(
    "R2-EXACT", parent_p, "B0", 3, 400, 500,
  )
  let inv_exact : @panelsaw.Inventory = { items: [parent_p, r1, r2_exact], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv_exact).length(), 0)

  // 1f. Valid 3-generation lineage: grandchildren must NOT be added into grandparent direct-child area
  // P (500000, Consumed) -> R1 (300000, Consumed) + R1b (198500, Available) [direct sum = 498500 <= 500000]
  // R1 (300000, Consumed) -> R2 (200000, Consumed) [direct sum = 200000 <= 300000]
  // R2 (200000, Consumed) -> R3 (125000, Available) [direct sum = 125000 <= 200000]
  // Naive sum of all remnants = 823500 > 500000, yet each parent's direct-child sum is valid!
  let r1b = @panelsaw.StockItem::new_remnant("R1B", parent_p, "B0", 3, 397, 500)
  let gen2 : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("R2-G2", r1_consumed, "B1", 2, 400, 500),
    status: Consumed,
  }
  let gen3 = @panelsaw.StockItem::new_remnant("R3-G3", gen2, "B2", 2, 250, 500)
  let inv_3gen : @panelsaw.Inventory = {
    items: [parent_p, r1_consumed, r1b, gen2, gen3],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(inv_3gen).length(), 0)
  assert_eq(inv_3gen.trace_lineage("R3-G3"), Ok(["R3-G3", "R2-G2", "R1", "P"]))
  assert_eq(inv_3gen.available_area(), Some(323500L))
}

///|
test "phase2.2 gap 2: source field completeness, whitespace checks, and duplicate-source bypass prevention" {
  let parent_p : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board("P", 1000, 500, "OAK", 18),
    status: Consumed,
  }
  let valid_r = @panelsaw.StockItem::new_remnant(
    "R1", parent_p, "B0", 2, 400, 500,
  )

  // Missing source_node_id = None -> MissingSourceNode (cannot bypass DuplicateRemnantSource!)
  let r_no_node : @panelsaw.StockItem = {
    ..valid_r,
    id: "R-NONE",
    source_node_id: None,
  }
  let inv = @panelsaw.Inventory::new()
  match inv.add_remnant(r_no_node) {
    Err(iss) => assert_eq(iss.code, MissingSourceNode)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv.items.length(), 0)

  // Invalid source_node_id = Some(0) or Some(-1) on ReusableRemnant -> InvalidSourceNode
  let r_node0 : @panelsaw.StockItem = {
    ..valid_r,
    id: "R-ZERO",
    source_node_id: Some(0),
  }
  match inv.add_remnant(r_node0) {
    Err(iss) => assert_eq(iss.code, InvalidSourceNode)
    Ok(_) => assert_true(false)
  }

  // NewBoard illegally carrying source_node_id = Some(1) -> InvalidSourceNode
  let nb_with_node : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board("NB1", 1000, 500, "OAK", 18),
    source_node_id: Some(1),
  }
  match inv.add_new_board(nb_with_node) {
    Err(iss) => assert_eq(iss.code, InvalidSourceNode)
    Ok(_) => assert_true(false)
  }

  // Empty and whitespace-only source_batch_id -> InvalidSourceBatch
  let r_empty_batch : @panelsaw.StockItem = {
    ..valid_r,
    id: "R-EB",
    source_batch_id: "",
  }
  let r_ws_batch : @panelsaw.StockItem = {
    ..valid_r,
    id: "R-WSB",
    source_batch_id: "   \t\n ",
  }
  match inv.add_remnant(r_empty_batch) {
    Err(iss) => assert_eq(iss.code, InvalidSourceBatch)
    Ok(_) => assert_true(false)
  }
  match inv.add_remnant(r_ws_batch) {
    Err(iss) => assert_eq(iss.code, InvalidSourceBatch)
    Ok(_) => assert_true(false)
  }

  // Whitespace-only id, origin_board_id, parent_stock_id, material all rejected
  let r_ws_parent : @panelsaw.StockItem = {
    ..valid_r,
    id: "R-WSP",
    parent_stock_id: Some("  "),
  }
  match inv.add_remnant(r_ws_parent) {
    Err(iss) => assert_eq(iss.code, LineageParentMismatch)
    Ok(_) => assert_true(false)
  }
  let nb_ws_id = @panelsaw.StockItem::new_board("  ", 1000, 500, "OAK", 18)
  match inv.add_new_board(nb_ws_id) {
    Err(iss) => assert_eq(iss.code, InvalidStockItem)
    Ok(_) => assert_true(false)
  }
  let nb_ws_mat = @panelsaw.StockItem::new_board("NB2", 1000, 500, " \t ", 18)
  match inv.add_new_board(nb_ws_mat) {
    Err(iss) => assert_eq(iss.code, InvalidStockItem)
    Ok(_) => assert_true(false)
  }

  // Direct Inventory construction bypassing add_remnant rejected by validate_multi_batch_sequence
  let bad_direct : @panelsaw.Inventory = { items: [parent_p, r_no_node], }
  let order_probe : @panelsaw.BatchOrder = {
    batch_id: "ORD-DIRECT",
    parts: [
      {
        part: { id: "D1", width: 200, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let clean_inv : @panelsaw.Inventory = { items: [parent_p, valid_r], }
  let (cp, cc) = @panelsaw.plan_batch(
    clean_inv,
    order_probe,
    RemnantFirst,
    VerticalFirst,
  )
  let seq_bad = @panelsaw.validate_multi_batch_sequence(bad_direct, [
    {
      added_new_boards: [],
      order: order_probe,
      plan: cp,
      closing_inventory: cc,
    },
  ])
  assert_false(seq_bad.is_valid)
  assert_eq(seq_bad.issues[0].code, MissingSourceNode)

  // Valid external historical remnant (parent absent from snapshot, valid source fields) passes cleanly
  let hist_ok : @panelsaw.StockItem = {
    id: "HIST-OK",
    kind: ReusableRemnant,
    origin_board_id: "EXT-BOARD-1",
    source_batch_id: "EXT-BATCH-2026",
    source_node_id: Some(2),
    parent_stock_id: Some("EXT-BOARD-1"),
    width: 397,
    height: 500,
    material: "OAK",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  assert_true(inv.add_remnant(hist_ok) is Ok(_))
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)
}

///|
test "phase2.2 gap 3: collision-free nested source keys and length-prefixed business signatures" {
  // 1. Distinct composite keys with `|` delimiter must coexist cleanly:
  //    ("a", "b|c", 2) vs ("a|b", "c", 2)
  let ra : @panelsaw.StockItem = {
    id: "RA",
    kind: ReusableRemnant,
    origin_board_id: "a",
    source_batch_id: "b|c",
    source_node_id: Some(2),
    parent_stock_id: Some("a"),
    width: 200,
    height: 200,
    material: "OAK",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  let rb : @panelsaw.StockItem = {
    id: "RB",
    kind: ReusableRemnant,
    origin_board_id: "a|b",
    source_batch_id: "c",
    source_node_id: Some(2),
    parent_stock_id: Some("a|b"),
    width: 200,
    height: 200,
    material: "OAK",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  let inv = @panelsaw.Inventory::new()
  assert_true(inv.add_remnant(ra) is Ok(_))
  assert_true(inv.add_remnant(rb) is Ok(_))
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)

  // 2. Identical composite keys containing special delimiters are STILL rejected
  let rb_dup : @panelsaw.StockItem = { ..rb, id: "RB-DUP", }
  match inv.add_remnant(rb_dup) {
    Err(iss) => assert_eq(iss.code, DuplicateRemnantSource)
    Ok(_) => assert_true(false)
  }

  // 3. Chinese, spaces, and special characters in source keys and materials handled stably
  let rc_cn : @panelsaw.StockItem = {
    id: "余料-中文 01",
    kind: ReusableRemnant,
    origin_board_id: "原板|甲:1",
    source_batch_id: "批次 2026;一",
    source_node_id: Some(4),
    parent_stock_id: Some("原板|甲:1"),
    width: 300,
    height: 250,
    material: "橡木 实木:18|特选",
    thickness: 18,
    grain: NoGrain,
    status: Available,
    is_trimmed: true,
  }
  assert_true(inv.add_remnant(rc_cn) is Ok(_))
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)

  // 4. Length-prefixed encode_tuple_key and scenario_business_signature never collide on delimiter tricks
  assert_true(
    @panelsaw.encode_tuple_key(["a", "b|c", "2"]) !=
    @panelsaw.encode_tuple_key(["a|b", "c", "2"]),
  )
  assert_true(
    @panelsaw.encode_tuple_key(["a;3:b", "c"]) !=
    @panelsaw.encode_tuple_key(["a", "b;1:c"]),
  )

  let inv_s1 = @panelsaw.Inventory::new()
  assert_true(
    inv_s1.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK:18,MDF", 18),
    )
    is Ok(_),
  )
  let inv_s2 = @panelsaw.Inventory::new()
  assert_true(
    inv_s2.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  assert_true(
    inv_s2.add_new_board(
      @panelsaw.StockItem::new_board("B2", 1000, 500, "MDF", 18),
    )
    is Ok(_),
  )
  let ord_s : @panelsaw.BatchOrder = {
    batch_id: "O1",
    parts: [
      {
        part: { id: "P1", width: 300, height: 200, allow_rotate: false, },
        material: "橡木 实木:18|特选",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let sig1 = @panelsaw.scenario_business_signature(inv_s1, [ord_s])
  let sig2 = @panelsaw.scenario_business_signature(inv_s2, [ord_s])
  assert_true(sig1 != sig2)
}

///|
test "phase2.2 unicode whitespace: reject full-width, NBSP, ASCII, and mixed blanks while preserving valid names" {
  let ws_ascii = "   "
  let ws_ideographic = "\u{3000}" // U+3000 Chinese full-width space
  let ws_nbsp = "\u{00A0}" // U+00A0 No-break space
  let ws_mixed = " \t\u{00A0}\u{3000}\u{2003}\r\n"

  let inv = @panelsaw.Inventory::new()
  let base_p : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board("P-WS", 1000, 500, "OAK", 18),
    status: Consumed,
  }
  let base_r = @panelsaw.StockItem::new_remnant(
    "R-WS", base_p, "B0", 2, 300, 500,
  )

  // 1. Reject pure Unicode whitespace in source_batch_id (ASCII, U+3000, U+00A0, mixed)
  for bad_batch in [ws_ascii, ws_ideographic, ws_nbsp, ws_mixed] {
    let r_bad : @panelsaw.StockItem = {
      ..base_r,
      id: "R-BAD-B",
      source_batch_id: bad_batch,
    }
    match inv.add_remnant(r_bad) {
      Err(iss) => assert_eq(iss.code, InvalidSourceBatch)
      Ok(_) => assert_true(false)
    }
  }

  // 2. Reject Unicode whitespace in stock id, origin_board_id, parent_stock_id, material
  match
    inv.add_new_board(
      @panelsaw.StockItem::new_board(ws_ideographic, 1000, 500, "OAK", 18),
    ) {
    Err(iss) => assert_eq(iss.code, InvalidStockItem)
    Ok(_) => assert_true(false)
  }
  match
    inv.add_new_board(
      @panelsaw.StockItem::new_board("B-NBSP-MAT", 1000, 500, ws_nbsp, 18),
    ) {
    Err(iss) => assert_eq(iss.code, InvalidStockItem)
    Ok(_) => assert_true(false)
  }
  let r_bad_parent : @panelsaw.StockItem = {
    ..base_r,
    id: "R-BAD-P",
    parent_stock_id: Some(ws_mixed),
  }
  match inv.add_remnant(r_bad_parent) {
    Err(iss) => assert_eq(iss.code, LineageParentMismatch)
    Ok(_) => assert_true(false)
  }
  let r_bad_origin : @panelsaw.StockItem = {
    ..base_r,
    id: "R-BAD-O",
    origin_board_id: ws_ideographic,
  }
  match inv.add_remnant(r_bad_origin) {
    Err(iss) => assert_eq(iss.code, InvalidStockItem)
    Ok(_) => assert_true(false)
  }

  // 3. Reject Unicode whitespace in BatchOrder (batch_id, part.id, material) and Phase 1 Part.id
  let bad_ord_batch : @panelsaw.BatchOrder = {
    batch_id: ws_ideographic,
    parts: [
      {
        part: { id: "P1", width: 200, height: 200, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  assert_eq(
    @panelsaw.validate_batch_order(bad_ord_batch)[0].code,
    InvalidBatchInput,
  )

  let bad_ord_part : @panelsaw.BatchOrder = {
    ..bad_ord_batch,
    batch_id: "ORD-1",
    parts: [
      {
        ..bad_ord_batch.parts[0],
        part: { ..bad_ord_batch.parts[0].part, id: ws_nbsp, },
      },
    ],
  }
  assert_eq(
    @panelsaw.validate_batch_order(bad_ord_part)[0].code,
    InvalidBatchInput,
  )

  let bad_ord_mat : @panelsaw.BatchOrder = {
    ..bad_ord_batch,
    batch_id: "ORD-1",
    parts: [{ ..bad_ord_batch.parts[0], material: ws_mixed, }],
  }
  assert_eq(
    @panelsaw.validate_batch_order(bad_ord_mat)[0].code,
    InvalidBatchInput,
  )

  let p1_ws = @panelsaw.validate_parts([
    { id: ws_ideographic, width: 200, height: 200, allow_rotate: false, },
  ])
  assert_eq(p1_ws[0].code, EmptyPartId)

  // 4. Preserve valid Chinese, English, and names with internal/surrounding spaces verbatim (no trimming!)
  let cn_board_id = "原板 2026\u{3000}甲"
  let cn_mat = "橡木 实木"
  let cn_batch = "批次 01"
  let cn_part_id = " 门板 A "
  let ok_inv = @panelsaw.Inventory::new()
  let ok_board = @panelsaw.StockItem::new_board(
    cn_board_id,
    1000,
    500,
    cn_mat,
    18,
    source_batch_id=cn_batch,
  )
  assert_true(ok_inv.add_new_board(ok_board) is Ok(_))
  // Exact identifier preserved without trimming or mutation
  assert_eq(ok_inv.get(cn_board_id).unwrap().id, cn_board_id)
  assert_eq(ok_inv.get(cn_board_id).unwrap().material, cn_mat)
  assert_eq(ok_inv.get(cn_board_id).unwrap().source_batch_id, cn_batch)

  let ok_order : @panelsaw.BatchOrder = {
    batch_id: cn_batch,
    parts: [
      {
        part: { id: cn_part_id, width: 600, height: 500, allow_rotate: false, },
        material: cn_mat,
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (ok_plan, ok_close) = @panelsaw.plan_batch(
    ok_inv,
    ok_order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(ok_plan.status, Complete)
  assert_eq(ok_plan.assignments[0].assigned_part_ids[0], cn_part_id)
  let ok_val = ok_inv.commit_batch([], ok_order, ok_plan, ok_close)
  assert_true(ok_val.is_valid)
  assert_eq(ok_val.area_balance_error, 0L)
}
