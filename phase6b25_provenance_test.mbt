///|
/// Phase 6B.2.5 provenance-role tests: one stock ID belongs to one origin
/// board across actual entities and missing historical references.
fn p625_has_code(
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
test "phase6b25 inventory: missing-node origin and parent roles are consistent" {
  let b = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let r1 = @panelsaw.StockItem::new_remnant("R", b, "PRIOR", 2, 397, 500)
  let r2 = @panelsaw.StockItem::new_remnant("R2", b, "PRIOR", 3, 397, 500)

  // Role contradiction: R says B1 is its root; R2 says B1 is a descendant of B2.
  let role_r : @panelsaw.StockItem = { ..r1, parent_stock_id: Some("MISSING"), }
  let role_r2 : @panelsaw.StockItem = {
    ..r2,
    origin_board_id: "B2",
    parent_stock_id: Some("B1"),
    material: "MDF",
  }
  let role : @panelsaw.Inventory = { items: [role_r, role_r2], }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(role),
      LineageOriginMismatch,
    ),
  )
  let role_rev : @panelsaw.Inventory = { items: [role_r2, role_r], }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(role_rev),
      LineageOriginMismatch,
    ),
  )

  // Same contradiction with one material (not a material-consistency error).
  let same_r2 : @panelsaw.StockItem = { ..role_r2, material: "OAK", }
  let same : @panelsaw.Inventory = { items: [role_r, same_r2], }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(same),
      LineageOriginMismatch,
    ),
  )

  // Two-node contradictory role cycle: R->B1 root but parent B2; R2->B2 root
  // but parent B1. B1/B2 are missing entities.
  let cycle_r : @panelsaw.StockItem = { ..role_r, parent_stock_id: Some("B2"), }
  let cycle_r2 : @panelsaw.StockItem = {
    ..role_r2,
    origin_board_id: "B2",
    parent_stock_id: Some("B1"),
    material: "OAK",
  }
  let cycle : @panelsaw.Inventory = { items: [cycle_r, cycle_r2], }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(cycle),
      LineageOriginMismatch,
    ),
  )

  // Legal direct child of a missing root: R2 origin B1 parent B1.
  let direct_r2 : @panelsaw.StockItem = {
    ..r2,
    origin_board_id: "B1",
    parent_stock_id: Some("B1"),
    material: "OAK",
  }
  let direct : @panelsaw.Inventory = { items: [role_r, direct_r2], }
  assert_eq(@panelsaw.validate_inventory_integrity(direct).length(), 0)

  // Distinct missing historical branches remain legal.
  let distinct_r2 : @panelsaw.StockItem = {
    ..r2,
    origin_board_id: "B2",
    parent_stock_id: Some("M2"),
    material: "MDF",
  }
  let distinct : @panelsaw.Inventory = { items: [role_r, distinct_r2], }
  assert_eq(@panelsaw.validate_inventory_integrity(distinct).length(), 0)

  // Actual NewBoard B1 is still B1's root; it may not become a B2 descendant.
  let b_consumed : @panelsaw.StockItem = { ..b, status: Consumed, }
  let actual_role : @panelsaw.Inventory = {
    items: [b_consumed, role_r, role_r2],
  }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(actual_role),
      LineageOriginMismatch,
    ),
  )
  let actual_role_rev : @panelsaw.Inventory = {
    items: [role_r2, b_consumed, role_r],
  }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(actual_role_rev),
      LineageOriginMismatch,
    ),
  )
  let actual_direct : @panelsaw.Inventory = {
    items: [b_consumed, role_r, direct_r2],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(actual_direct).length(), 0)
}

///|
test "phase6b25 inventory: role conflict is atomic on add, plan, commit and replay" {
  let b = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let r1 = @panelsaw.StockItem::new_remnant("R", b, "PRIOR", 2, 397, 500)
  let role_r : @panelsaw.StockItem = { ..r1, parent_stock_id: Some("MISSING"), }
  let role_r2 : @panelsaw.StockItem = {
    ..r1,
    id: "R2",
    origin_board_id: "B2",
    parent_stock_id: Some("B1"),
    material: "MDF",
    source_node_id: Some(3),
  }
  let inv = @panelsaw.Inventory::new()
  assert_true(inv.add_remnant(role_r) is Ok(_))
  let before = inv.clone()
  match inv.add_remnant(role_r2) {
    Err(iss) => assert_eq(iss.code, LineageOriginMismatch)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv, before)

  let role_inv : @panelsaw.Inventory = { items: [role_r, role_r2], }
  let order : @panelsaw.BatchOrder = {
    batch_id: "T",
    parts: [
      {
        part: { id: "Q", width: 397, height: 500, allow_rotate: false, },
        material: "OAK",
        thickness: 18,
        grain: NoGrain,
      },
      {
        part: { id: "M", width: 397, height: 500, allow_rotate: false, },
        material: "MDF",
        thickness: 18,
        grain: NoGrain,
      },
    ],
    rules: @panelsaw.CutRules::simple(3, 2),
    remnant_trim: NoRetrim,
    recovery: @panelsaw.RecoveryRules::strict(100, 100, 0L),
  }
  let (plan, closing) = @panelsaw.plan_batch(
    role_inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan.status, InvalidInput)
  assert_true(p625_has_code(plan.input_issues, LineageOriginMismatch))
  assert_eq(closing, role_inv)
  let before_commit = role_inv.clone()
  let outcome = role_inv.commit_batch([], order, plan, closing)
  assert_false(outcome.is_valid)
  assert_eq(role_inv, before_commit)
  // Empty cross-batch replay must validate the opening snapshot too.
  let seq = @panelsaw.validate_multi_batch_sequence(role_inv, [])
  assert_false(seq.is_valid)
  assert_true(p625_has_code(seq.issues, LineageOriginMismatch))
  // Positive zero-batch control with a legal missing-root history.
  let direct : @panelsaw.Inventory = {
    items: [
      role_r,
      { ..r1, id: "RD", parent_stock_id: Some("B1"), source_node_id: Some(3), },
    ],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(direct).length(), 0)
  assert_true(@panelsaw.validate_multi_batch_sequence(direct, []).is_valid)
}

///|
test "phase6b25 inventory: actual parent cycles remain rejected and legal chains pass" {
  let b = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let base = @panelsaw.StockItem::new_remnant("R1", b, "PRIOR", 2, 300, 500)
  let r1 : @panelsaw.StockItem = {
    ..base,
    origin_board_id: "B1",
    parent_stock_id: Some("R2"),
    status: Consumed,
  }
  let r2 : @panelsaw.StockItem = {
    ..base,
    id: "R2",
    source_node_id: Some(3),
    origin_board_id: "B1",
    parent_stock_id: Some("R1"),
    status: Consumed,
  }
  let cycle : @panelsaw.Inventory = { items: [r1, r2], }
  assert_true(
    p625_has_code(
      @panelsaw.validate_inventory_integrity(cycle),
      LineageCycleDetected,
    ),
  )
  // Same-origin legal chain R1 -> R2 (R1 root B1; R2 child of R1).
  let r2_ok : @panelsaw.StockItem = {
    ..r2,
    width: 299,
    parent_stock_id: Some("R1"),
  }
  let r1_ok : @panelsaw.StockItem = { ..r1, parent_stock_id: Some("B1"), }
  let chain : @panelsaw.Inventory = {
    items: [{ ..b, status: Consumed, }, r1_ok, r2_ok],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(chain).length(), 0)
}
