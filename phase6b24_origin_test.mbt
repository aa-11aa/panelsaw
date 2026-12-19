///|
/// Phase 6B.2.4 targeted regression tests for missing-origin metadata.
fn p624_has_code(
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
fn p624_has_code_for(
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
test "phase6b24 inventory: same-origin metadata is consistent across missing parents" {
  let b = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let base = @panelsaw.StockItem::new_remnant("R", b, "PRIOR", 2, 397, 500)
  let oak : @panelsaw.StockItem = { ..base, parent_stock_id: Some("MISSING"), }
  let mdf : @panelsaw.StockItem = {
    ..base,
    id: "R2",
    origin_board_id: "B1",
    parent_stock_id: Some("M2"),
    material: "MDF",
  }
  let mixed : @panelsaw.Inventory = { items: [oak, mdf], }
  assert_true(
    p624_has_code_for(
      @panelsaw.validate_inventory_integrity(mixed),
      MaterialMismatch,
      "R2",
      "B1",
    ),
  )
  let mixed_rev : @panelsaw.Inventory = { items: [mdf, oak], }
  assert_true(
    p624_has_code(
      @panelsaw.validate_inventory_integrity(mixed_rev),
      MaterialMismatch,
    ),
  )
  // Material is consistent; thickness still has to agree across different parents.
  let thick : @panelsaw.StockItem = { ..mdf, material: "OAK", thickness: 15, }
  let inv_thick : @panelsaw.Inventory = { items: [oak, thick], }
  assert_true(
    p624_has_code_for(
      @panelsaw.validate_inventory_integrity(inv_thick),
      ThicknessMismatch,
      "R2",
      "B1",
    ),
  )
  // Grain is an immutable origin-board property too.
  let grain : @panelsaw.StockItem = {
    ..mdf,
    material: "OAK",
    grain: HorizontalGrain,
  }
  let inv_grain : @panelsaw.Inventory = { items: [oak, grain], }
  assert_true(
    p624_has_code_for(
      @panelsaw.validate_inventory_integrity(inv_grain),
      IllegalGrainRotation,
      "R2",
      "B1",
    ),
  )
  // The same conflict is still caught when the origin board is known and consumed.
  let known_root : @panelsaw.Inventory = {
    items: [{ ..b, status: Consumed, }, oak, mdf],
  }
  assert_true(
    p624_has_code(
      @panelsaw.validate_inventory_integrity(known_root),
      MaterialMismatch,
    ),
  )

  // Different origin boards may legitimately use different materials.
  let mdf_other : @panelsaw.StockItem = { ..mdf, origin_board_id: "B2", }
  let distinct : @panelsaw.Inventory = { items: [oak, mdf_other], }
  assert_eq(@panelsaw.validate_inventory_integrity(distinct).length(), 0)

  // Different sizes are normal for descendants of one origin board; they are
  // not a source conflict and must not be rejected.
  let smaller : @panelsaw.StockItem = {
    ..oak,
    id: "RS",
    parent_stock_id: Some("M3"),
    width: 200,
    height: 400,
    source_node_id: Some(3),
  }
  let same_origin : @panelsaw.Inventory = { items: [oak, smaller], }
  assert_eq(@panelsaw.validate_inventory_integrity(same_origin).length(), 0)
}

///|
test "phase6b24 inventory: same-origin conflict is atomic on add, plan and commit" {
  let b = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let oak = @panelsaw.StockItem::new_remnant("R", b, "PRIOR", 2, 397, 500)
  let inv = @panelsaw.Inventory::new()
  assert_true(inv.add_remnant(oak) is Ok(_))
  let before = inv.clone()
  let mdf : @panelsaw.StockItem = {
    ..oak,
    id: "R2",
    parent_stock_id: Some("M2"),
    material: "MDF",
  }
  match inv.add_remnant(mdf) {
    Err(iss) => assert_eq(iss.code, MaterialMismatch)
    Ok(_) => assert_true(false)
  }
  assert_eq(inv, before)

  let mixed : @panelsaw.Inventory = { items: [oak, mdf], }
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
    mixed,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan.status, InvalidInput)
  assert_true(p624_has_code(plan.input_issues, MaterialMismatch))
  assert_eq(closing, mixed)
  let before_commit = mixed.clone()
  let outcome = mixed.commit_batch([], order, plan, closing)
  assert_false(outcome.is_valid)
  assert_eq(mixed, before_commit)
}
