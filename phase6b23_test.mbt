///|
/// Phase 6B.2.3 targeted regression tests (positive and negative controls).
/// Characterization was performed against the 8be0753 baseline before these
/// assertions were written; these tests are intended as post-fix contracts.
fn p623_has_code(
  issues : Array[@panelsaw.BatchValidationIssue],
  code : @panelsaw.BatchValidationCode,
) -> Bool {
  for iss in issues {
    if iss.code == code {
      return true
    }
  }
  false
}

///|
fn p623_has_code_for(
  issues : Array[@panelsaw.BatchValidationIssue],
  code : @panelsaw.BatchValidationCode,
  stock_id : String,
  board_id : String,
) -> Bool {
  for iss in issues {
    if iss.code == code &&
      iss.stock_id == Some(stock_id) &&
      iss.board_id == Some(board_id) {
      return true
    }
  }
  false
}

///|
test "phase6b23 inventory: missing parent still checks known origin root" {
  let root = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let missing = @panelsaw.StockItem::new_remnant(
    "MISSING", root, "OLD", 2, 500, 500,
  )
  let rem = @panelsaw.StockItem::new_remnant("R", missing, "PRIOR", 2, 397, 500)

  // Known origin board is still Available while a descendant exists.
  let root_available : @panelsaw.Inventory = { items: [root, rem], }
  let errs_available = @panelsaw.validate_inventory_integrity(root_available)
  assert_true(
    p623_has_code_for(errs_available, ParentStillAvailable, "R", "B1"),
  )

  // Known origin board is Scrapped.
  let root_scrapped : @panelsaw.Inventory = {
    items: [{ ..root, status: Scrapped, }, rem],
  }
  let errs_scrapped = @panelsaw.validate_inventory_integrity(root_scrapped)
  assert_true(p623_has_code_for(errs_scrapped, ParentScrapped, "R", "B1"))

  // Known origin board is Consumed; metadata still has to agree.
  let root_consumed : @panelsaw.StockItem = { ..root, status: Consumed, }
  let valid : @panelsaw.Inventory = { items: [root_consumed, rem], }
  assert_eq(@panelsaw.validate_inventory_integrity(valid).length(), 0)

  // Material, thickness, grain, and dimension conflicts are detected even when
  // the immediate parent is absent from the snapshot.
  let root_mdf : @panelsaw.Inventory = {
    items: [{ ..root_consumed, material: "MDF", }, rem],
  }
  assert_true(
    p623_has_code_for(
      @panelsaw.validate_inventory_integrity(root_mdf),
      MaterialMismatch,
      "R",
      "B1",
    ),
  )
  let root_thick : @panelsaw.Inventory = {
    items: [{ ..root_consumed, thickness: 15, }, rem],
  }
  assert_true(
    p623_has_code_for(
      @panelsaw.validate_inventory_integrity(root_thick),
      ThicknessMismatch,
      "R",
      "B1",
    ),
  )
  let root_grain = @panelsaw.StockItem::new_board(
    "B1",
    1000,
    500,
    "OAK",
    18,
    grain=HorizontalGrain,
  )
  let rem_plain_grain : @panelsaw.StockItem = { ..rem, grain: NoGrain, }
  let root_grain_inv : @panelsaw.Inventory = {
    items: [{ ..root_grain, status: Consumed, }, rem_plain_grain],
  }
  assert_true(
    p623_has_code_for(
      @panelsaw.validate_inventory_integrity(root_grain_inv),
      IllegalGrainRotation,
      "R",
      "B1",
    ),
  )
  let root_small : @panelsaw.Inventory = {
    items: [
      { ..root_consumed, width: 500, height: 500, },
      { ..rem, width: 600, height: 500, },
    ],
  }
  assert_true(
    p623_has_code_for(
      @panelsaw.validate_inventory_integrity(root_small),
      RemnantExceedsParent,
      "R",
      "B1",
    ),
  )

  // Known origin_board_id that is not a NewBoard root is invalid.
  let root_rem = @panelsaw.StockItem::new_remnant(
    "ROOT-R", root, "OLD", 2, 500, 500,
  )
  let child_of_root_rem : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("CHILD", root_rem, "PRIOR", 2, 397, 500),
    origin_board_id: root_rem.id,
    parent_stock_id: Some("MISSING"),
  }
  let errs_root_rem = @panelsaw.validate_inventory_integrity({
    items: [root_rem, child_of_root_rem],
  })
  assert_true(p623_has_code(errs_root_rem, LineageOriginMismatch))

  // A missing origin is a legal external historical remnant.
  let hist : @panelsaw.Inventory = {
    items: [
      { ..rem, origin_board_id: "HIST", parent_stock_id: Some("MISSING"), },
    ],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(hist).length(), 0)

  // Self-referential origin and differing origins for one missing parent.
  let orphan : @panelsaw.Inventory = {
    items: [
      {
        ..rem,
        id: "R",
        origin_board_id: "R",
        parent_stock_id: Some("MISSING"),
      },
    ],
  }
  assert_true(
    p623_has_code(
      @panelsaw.validate_inventory_integrity(orphan),
      LineageCycleDetected,
    ),
  )
  let sib1 : @panelsaw.StockItem = {
    ..rem,
    id: "R1",
    origin_board_id: "OLD-1",
    parent_stock_id: Some("MISSING"),
    source_node_id: Some(2),
  }
  let sib2 : @panelsaw.StockItem = {
    ..rem,
    id: "R2",
    origin_board_id: "OLD-2",
    parent_stock_id: Some("MISSING"),
    source_node_id: Some(3),
  }
  let same_parent : @panelsaw.Inventory = { items: [sib1, sib2], }
  let errs_same = @panelsaw.validate_inventory_integrity(same_parent)
  assert_true(p623_has_code(errs_same, LineageOriginMismatch))
  // Direct Inventory construction is order-independent for the same contradiction.
  let same_parent_rev : @panelsaw.Inventory = { items: [sib2, sib1], }
  assert_true(
    p623_has_code(
      @panelsaw.validate_inventory_integrity(same_parent_rev),
      LineageOriginMismatch,
    ),
  )
}

///|
test "phase6b23 inventory: known-root live sum, exact boundary, consumed middle" {
  let root : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    status: Consumed,
  }
  let r1 = @panelsaw.StockItem::new_remnant("R1", root, "PRIOR", 2, 500, 500)
  let r2 = @panelsaw.StockItem::new_remnant("R2", root, "PRIOR", 3, 500, 500)
  let r1_missing : @panelsaw.StockItem = {
    ..r1,
    parent_stock_id: Some("MISSING"),
  }
  let r2_missing : @panelsaw.StockItem = {
    ..r2,
    parent_stock_id: Some("MISSING"),
  }
  let exact : @panelsaw.Inventory = { items: [root, r1_missing, r2_missing], }
  // The missing parent is distinct from the root and must itself be smaller.
  assert_false(@panelsaw.validate_inventory_integrity(exact).is_empty())
  let direct : @panelsaw.Inventory = { items: [root, r1, r2], }
  assert_true(@panelsaw.validate_inventory_integrity(direct).is_empty())

  let over_child = @panelsaw.StockItem::new_remnant(
    "R3", root, "PRIOR", 4, 1, 1,
  )
  let over_missing : @panelsaw.StockItem = {
    ..over_child,
    parent_stock_id: Some("MISSING"),
  }
  let over : @panelsaw.Inventory = {
    items: [root, r1_missing, r2_missing, over_missing],
  }
  assert_true(
    p623_has_code_for(
      @panelsaw.validate_inventory_integrity(over),
      ParentChildrenAreaExceeded,
      "B1",
      "B1",
    ),
  )
  // Input ordering must not change the conclusion.
  let over_rev : @panelsaw.Inventory = {
    items: [over_missing, r2_missing, r1_missing, root],
  }
  assert_true(
    p623_has_code(
      @panelsaw.validate_inventory_integrity(over_rev),
      ParentChildrenAreaExceeded,
    ),
  )

  // The 600-wide middle and its own child overlap. Two separate missing
  // parents of widths 601 and 399 can fit exactly. A 400-wide other leaf
  // instead needs a 401-wide parent inside the middle, leaving 199.
  let r_mid : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("RMID", root, "OLD", 2, 600, 500),
    parent_stock_id: Some("MISSING"),
    status: Consumed,
  }
  let r_child = @panelsaw.StockItem::new_remnant(
    "RCHILD", r_mid, "LATER", 2, 397, 500,
  )
  let r_other : @panelsaw.StockItem = {
    ..@panelsaw.StockItem::new_remnant("ROTHER", root, "OLD2", 2, 400, 500),
    parent_stock_id: Some("MISSING2"),
  }
  for
    (child, other, valid) in [
      (397, 400, false),
      (397, 399, false),
      (397, 398, true),
      (199, 400, true),
      (200, 400, false),
    ] {
    let rows = [
      root,
      r_mid,
      { ..r_child, width: child, },
      { ..r_other, width: other, },
    ]
    for items in [rows, rows.rev()] {
      let issues = @panelsaw.validate_inventory_integrity({ items, })
      assert_eq(issues.is_empty(), valid)
      if !valid {
        assert_true(p623_has_code(issues, ParentChildrenAreaExceeded))
      }
    }
  }
}

///|
test "phase6b23 inventory: add order, added-board path, empty sequence, rollback" {
  let root = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let missing = @panelsaw.StockItem::new_remnant(
    "MISSING", root, "OLD", 2, 500, 500,
  )
  let rem = @panelsaw.StockItem::new_remnant("R", missing, "PRIOR", 2, 397, 500)

  // Historical remnant first, then its now-known origin board is admitted:
  // add_new_board must roll back.
  let inv = @panelsaw.Inventory::new()
  assert_true(inv.add_remnant(rem) is Ok(_))
  let before = inv.clone()
  match inv.add_new_board(root) {
    Err(iss) => assert_eq(iss.code, ParentStillAvailable)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv, before)

  // Known origin board first, then its descendant is added: add_remnant rolls back.
  let inv2 = @panelsaw.Inventory::new()
  assert_true(inv2.add_new_board(root) is Ok(_))
  let before2 = inv2.clone()
  match inv2.add_remnant(rem) {
    Err(iss) => assert_eq(iss.code, ParentStillAvailable)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv2, before2)

  let order : @panelsaw.BatchOrder = {
    batch_id: "T",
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
  // Opening [R] alone is legal external history; adding B1 in the same batch
  // makes the now-known root Available and must reject before planning.
  let opening : @panelsaw.Inventory = { items: [rem], }
  let (added_plan, added_closing) = @panelsaw.plan_batch_with_additions(
    opening,
    [root],
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(added_plan.status, InvalidInput)
  assert_true(p623_has_code(added_plan.input_issues, ParentStillAvailable))
  assert_eq(added_closing, opening)
  let before_commit = opening.clone()
  let commit_result = opening.commit_batch(
    [root],
    order,
    added_plan,
    added_closing,
  )
  assert_false(commit_result.is_valid)
  assert_eq(opening, before_commit)

  // Zero batches must still validate the opening snapshot.
  let dup : @panelsaw.Inventory = { items: [root, root], }
  let empty_dup = @panelsaw.validate_multi_batch_sequence(dup, [])
  assert_false(empty_dup.is_valid)
  assert_true(p623_has_code(empty_dup.issues, DuplicateStockId))

  let invalid_root : @panelsaw.Inventory = { items: [root, rem], }
  let empty_bad_root = @panelsaw.validate_multi_batch_sequence(invalid_root, [])
  assert_false(empty_bad_root.is_valid)
  assert_true(p623_has_code(empty_bad_root.issues, ParentStillAvailable))

  // Positive zero-batch controls: empty inventory and legal historical-only.
  assert_true(
    @panelsaw.validate_multi_batch_sequence(@panelsaw.Inventory::new(), []).is_valid,
  )
  let legal_hist : @panelsaw.Inventory = { items: [rem], }
  assert_true(@panelsaw.validate_multi_batch_sequence(legal_hist, []).is_valid)
  let legal_hist2 = @panelsaw.validate_multi_batch_sequence(legal_hist, [])
  assert_eq(legal_hist2.area_balance_error, 0L)
}

///|
test "phase6b23 batch: closing and cross-batch replay reject known-root bypass" {
  let b1 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let clean = @panelsaw.Inventory::new()
  assert_true(clean.add_new_board(b1) is Ok(_))
  let order : @panelsaw.BatchOrder = {
    batch_id: "T",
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
  let (plan, closing) = @panelsaw.plan_batch(
    clean,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_true(
    @panelsaw.validate_batch_transition(clean, [], order, plan, closing).is_valid,
  )

  // Tampered closing inventory: B1 is Available again while its recovered child exists.
  let closing_items = closing.items.copy()
  for i = 0; i < closing_items.length(); i = i + 1 {
    if closing_items[i].id == "B1" {
      closing_items[i] = { ..closing_items[i], status: Available, }
    }
  }
  let closing_bad : @panelsaw.Inventory = { items: closing_items, }
  let v_close = @panelsaw.validate_batch_transition(
    clean,
    [],
    order,
    plan,
    closing_bad,
  )
  assert_false(v_close.is_valid)
  assert_true(p623_has_code(v_close.issues, ParentStillAvailable))

  // A valid clean plan cannot launder an invalid opening snapshot through a
  // cross-batch replay; the initial snapshot is checked before any batch.
  let missing = @panelsaw.StockItem::new_remnant(
    "MISSING", b1, "OLD", 2, 500, 500,
  )
  let rem = @panelsaw.StockItem::new_remnant("R", missing, "PRIOR", 2, 397, 500)
  let bad_initial : @panelsaw.Inventory = { items: [b1, rem], }
  let record : @panelsaw.BatchRecord = {
    added_new_boards: [],
    order,
    plan,
    closing_inventory: closing,
  }
  let seq = @panelsaw.validate_multi_batch_sequence(bad_initial, [record])
  assert_false(seq.is_valid)
  assert_true(p623_has_code(seq.issues, ParentStillAvailable))

  // Failed commit leaves the bad inventory unchanged.
  let before = bad_initial.clone()
  let outcome = bad_initial.commit_batch([], order, plan, closing)
  assert_false(outcome.is_valid)
  assert_eq(bad_initial, before)
}

///|
test "phase6b23 planner: historical conflicts allocate unique remnant IDs" {
  let b1 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let other = @panelsaw.StockItem::new_board("T-R-B1-N2", 1000, 500, "MDF", 18)
  let other2 = @panelsaw.StockItem::new_board(
    "T-R-B1-N2-1", 1000, 500, "MDF", 18,
  )
  let inv : @panelsaw.Inventory = { items: [b1, other, other2], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)
  let order : @panelsaw.BatchOrder = {
    batch_id: "T",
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
  let (plan, closing) = @panelsaw.plan_batch(
    inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan.status, Complete)
  assert_eq(plan.assignments[0].recovered_remnants.length(), 1)
  let rem = plan.assignments[0].recovered_remnants[0]
  assert_eq(rem.id, "T-R-B1-N2-2")
  let val = @panelsaw.validate_batch_transition(inv, [], order, plan, closing)
  assert_true(val.is_valid)
  let outcome = inv.commit_batch([], order, plan, closing)
  assert_true(outcome.is_valid)
  assert_eq(inv.items.length(), 4)

  // Without a conflict, the historical generated ID is preserved. A second
  // batch with no conflict must keep the same naming rule.
  let plain_inv = @panelsaw.Inventory::new()
  assert_true(
    plain_inv.add_new_board(
      @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18),
    )
    is Ok(_),
  )
  let (plain_plan, plain_closing) = @panelsaw.plan_batch(
    plain_inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plain_plan.assignments[0].recovered_remnants[0].id, "T-R-B1-N2")
  assert_true(
    @panelsaw.validate_batch_transition(
      plain_inv,
      [],
      order,
      plain_plan,
      plain_closing,
    ).is_valid,
  )
}

///|
test "phase6b23 planner: same-batch reuse and cross-batch tracking with collisions" {
  let b1 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  // Occupy both the base and first suffix for both generated IDs. The chosen
  // pattern recovers T-R-B1-N14 and T-R-B1-N16 and then reuses N14 in the same
  // batch.
  let h14 = @panelsaw.StockItem::new_board("T-R-B1-N14", 1000, 500, "MDF", 18)
  let h14_1 = @panelsaw.StockItem::new_board(
    "T-R-B1-N14-1", 1000, 500, "MDF", 18,
  )
  let h16 = @panelsaw.StockItem::new_board("T-R-B1-N16", 1000, 500, "MDF", 18)
  let h16_1 = @panelsaw.StockItem::new_board(
    "T-R-B1-N16-1", 1000, 500, "MDF", 18,
  )
  let inv : @panelsaw.Inventory = { items: [b1, h14, h14_1, h16, h16_1], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)
  let order1 : @panelsaw.BatchOrder = {
    batch_id: "T",
    parts: [
      {
        part: { id: "P0", width: 314, height: 228, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "P1", width: 230, height: 180, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "P2", width: 602, height: 210, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "P3", width: 390, height: 306, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "P4", width: 218, height: 228, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 3),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan1, closing1) = @panelsaw.plan_batch(
    inv,
    order1,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan1.status, Complete)
  assert_eq(plan1.stats.delivered_part_count, 5)
  assert_eq(plan1.stats.consumed_remnant_count, 1)
  assert_eq(plan1.assignments.length(), 2)
  assert_eq(plan1.assignments[0].recovered_remnants.length(), 2)
  let first_rem_ids : Array[String] = []
  for rem in plan1.assignments[0].recovered_remnants {
    first_rem_ids.push(rem.id)
  }
  assert_eq(first_rem_ids, ["T-R-B1-N14-2", "T-R-B1-N16-2"])
  let reused_id = plan1.assignments[1].stock_id
  assert_eq(reused_id, "T-R-B1-N14-2")
  assert_true(
    @panelsaw.validate_batch_transition(inv, [], order1, plan1, closing1).is_valid,
  )
  let outcome1 = inv.commit_batch([], order1, plan1, closing1)
  assert_true(outcome1.is_valid)

  // Consume the remaining generated N16 ID in a second batch and check the
  // lineage tracks back to the original root, with no duplicate IDs.
  let order2 : @panelsaw.BatchOrder = {
    batch_id: "T2",
    parts: [
      {
        part: { id: "Q", width: 157, height: 180, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan2, closing2) = @panelsaw.plan_batch(
    closing1,
    order2,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan2.status, Complete)
  assert_eq(plan2.stats.consumed_remnant_count, 1)
  assert_eq(plan2.assignments[0].stock_id, "T-R-B1-N16-2")
  assert_true(
    @panelsaw.validate_batch_transition(closing1, [], order2, plan2, closing2).is_valid,
  )
  let outcome2 = closing1.commit_batch([], order2, plan2, closing2)
  assert_true(outcome2.is_valid)
  let trace = closing1.trace_lineage("T-R-B1-N16-2")
  assert_eq(Ok(["T-R-B1-N16-2", "B1"]), trace)
  let seen : Map[String, Bool] = Map([])
  for item in closing1.items {
    assert_false(seen.contains(item.id))
    seen[item.id] = true
  }
}
