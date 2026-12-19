///|
fn p624_single_part_order() -> @panelsaw.BatchOrder {
  {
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
}

///|
test "phase6b24 planner: missing parent and origin references reserve numeric IDs" {
  let b1 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let seed = @panelsaw.StockItem::new_remnant("R", b1, "PRIOR", 2, 120, 500)
  let order = p624_single_part_order()

  // Historical parent_stock_id is missing as an entity but still owns its ID.
  let parent_ref : @panelsaw.StockItem = {
    ..seed,
    origin_board_id: "OLD",
    parent_stock_id: Some("T-R-B1-N2"),
    material: "MDF",
  }
  let inv_parent : @panelsaw.Inventory = { items: [b1, parent_ref], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv_parent).length(), 0)
  let (plan_p, closing_p) = @panelsaw.plan_batch(
    inv_parent,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_p.status, Complete)
  assert_eq(plan_p.assignments[0].recovered_remnants[0].id, "T-R-B1-N2-1")
  assert_eq(closing_p.get("T-R-B1-N2"), None)
  assert_true(
    @panelsaw.validate_batch_transition(
      inv_parent,
      [],
      order,
      plan_p,
      closing_p,
    ).is_valid,
  )
  assert_true(inv_parent.commit_batch([], order, plan_p, closing_p).is_valid)
  assert_eq(inv_parent.get("R").unwrap().parent_stock_id, Some("T-R-B1-N2"))

  // Historical origin_board_id is missing as an entity but still owns its ID.
  let root_ref : @panelsaw.StockItem = {
    ..seed,
    origin_board_id: "T-R-B1-N2",
    parent_stock_id: Some("OLD"),
    material: "MDF",
  }
  let inv_root : @panelsaw.Inventory = { items: [b1, root_ref], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv_root).length(), 0)
  let (plan_r, closing_r) = @panelsaw.plan_batch(
    inv_root,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_r.status, Complete)
  assert_eq(plan_r.assignments[0].recovered_remnants[0].id, "T-R-B1-N2-1")
  assert_eq(closing_r.get("T-R-B1-N2"), None)
  assert_true(
    @panelsaw.validate_batch_transition(inv_root, [], order, plan_r, closing_r).is_valid,
  )
  assert_true(inv_root.commit_batch([], order, plan_r, closing_r).is_valid)
  assert_eq(inv_root.get("R").unwrap().origin_board_id, "T-R-B1-N2")

  // No historical reference occupies the generated base: preserve old naming.
  let ok_ref : @panelsaw.StockItem = {
    ..seed,
    origin_board_id: "OLD",
    parent_stock_id: Some("HIST"),
    material: "MDF",
  }
  let inv_ok : @panelsaw.Inventory = { items: [b1, ok_ref], }
  let (plan_o, closing_o) = @panelsaw.plan_batch(
    inv_ok,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_o.status, Complete)
  assert_eq(plan_o.assignments[0].recovered_remnants[0].id, "T-R-B1-N2")
  assert_eq(closing_o.get("T-R-B1-N2").unwrap().id, "T-R-B1-N2")
  assert_true(
    @panelsaw.validate_batch_transition(inv_ok, [], order, plan_o, closing_o).is_valid,
  )
  assert_true(inv_ok.commit_batch([], order, plan_o, closing_o).is_valid)
}

///|
test "phase6b24 planner: consecutive reference suffixes and same-batch reuse" {
  let b1 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let seed = @panelsaw.StockItem::new_remnant("R", b1, "PRIOR", 2, 120, 500)
  // Two absent historical references occupy base and base-1.
  let ref_base : @panelsaw.StockItem = {
    ..seed,
    id: "R-BASE",
    origin_board_id: "OLD-BASE",
    parent_stock_id: Some("T-R-B1-N2"),
    material: "MDF",
  }
  let ref_next : @panelsaw.StockItem = {
    ..seed,
    id: "R-NEXT",
    origin_board_id: "OLD-NEXT",
    parent_stock_id: Some("T-R-B1-N2-1"),
    material: "MDF",
    source_node_id: Some(3),
  }
  let inv : @panelsaw.Inventory = { items: [b1, ref_base, ref_next], }
  assert_eq(@panelsaw.validate_inventory_integrity(inv).length(), 0)
  let order = p624_single_part_order()
  let (plan_s, closing_s) = @panelsaw.plan_batch(
    inv,
    order,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan_s.status, Complete)
  assert_eq(plan_s.assignments[0].recovered_remnants[0].id, "T-R-B1-N2-2")
  assert_eq(closing_s.get("T-R-B1-N2"), None)
  assert_eq(closing_s.get("T-R-B1-N2-1"), None)
  assert_true(
    @panelsaw.validate_batch_transition(inv, [], order, plan_s, closing_s).is_valid,
  )
  assert_true(inv.commit_batch([], order, plan_s, closing_s).is_valid)

  // Same-batch reuse under four missing parent-reference collisions.
  let b2 = @panelsaw.StockItem::new_board("B1", 1000, 500, "OAK", 18)
  let seed2 = @panelsaw.StockItem::new_remnant("R", b2, "PRIOR", 2, 120, 500)
  let ref14 : @panelsaw.StockItem = {
    ..seed2,
    id: "R14",
    origin_board_id: "OLD14",
    parent_stock_id: Some("T-R-B1-N14"),
    material: "MDF",
  }
  let ref14b : @panelsaw.StockItem = {
    ..seed2,
    id: "R14B",
    origin_board_id: "OLD14B",
    parent_stock_id: Some("T-R-B1-N14-1"),
    material: "MDF",
    source_node_id: Some(3),
  }
  let ref16 : @panelsaw.StockItem = {
    ..seed2,
    id: "R16",
    origin_board_id: "OLD16",
    parent_stock_id: Some("T-R-B1-N16"),
    material: "MDF",
    source_node_id: Some(4),
  }
  let ref16b : @panelsaw.StockItem = {
    ..seed2,
    id: "R16B",
    origin_board_id: "OLD16B",
    parent_stock_id: Some("T-R-B1-N16-1"),
    material: "MDF",
    source_node_id: Some(5),
  }
  let inv2 : @panelsaw.Inventory = {
    items: [b2, ref14, ref14b, ref16, ref16b],
  }
  assert_eq(@panelsaw.validate_inventory_integrity(inv2).length(), 0)
  let order2 : @panelsaw.BatchOrder = {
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
  let (plan2, closing2) = @panelsaw.plan_batch(
    inv2,
    order2,
    RemnantFirst,
    VerticalFirst,
  )
  assert_eq(plan2.status, Complete)
  assert_eq(plan2.stats.delivered_part_count, 5)
  assert_eq(plan2.stats.consumed_remnant_count, 1)
  assert_eq(plan2.assignments.length(), 2)
  let ids : Array[String] = []
  for rem in plan2.assignments[0].recovered_remnants {
    ids.push(rem.id)
  }
  assert_eq(ids, ["T-R-B1-N14-2", "T-R-B1-N16-2"])
  assert_eq(plan2.assignments[1].stock_id, "T-R-B1-N14-2")
  assert_true(
    @panelsaw.validate_batch_transition(inv2, [], order2, plan2, closing2).is_valid,
  )
  assert_true(inv2.commit_batch([], order2, plan2, closing2).is_valid)
  // Every historical reference and the runtime stock-ID namespace stay disjoint.
  assert_eq(inv2.get("R14").unwrap().parent_stock_id, Some("T-R-B1-N14"))
  assert_eq(inv2.get("R14B").unwrap().parent_stock_id, Some("T-R-B1-N14-1"))
  assert_eq(inv2.get("R16").unwrap().parent_stock_id, Some("T-R-B1-N16"))
  assert_eq(inv2.get("R16B").unwrap().parent_stock_id, Some("T-R-B1-N16-1"))
  let seen : Map[String, Bool] = Map([])
  for item in inv2.items {
    assert_false(seen.contains(item.id))
    seen[item.id] = true
  }
}
