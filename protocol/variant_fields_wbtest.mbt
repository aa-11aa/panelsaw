///|
test "cut nodes reject non-null fields from another kind" {
  let rect : @panelsaw.Rect = { x: 0, y: 0, width: 100, height: 100, }
  let base : @panelsaw.CutNode = {
    id: 0,
    parent_id: None,
    rect,
    kind: Remnant,
    left_child_id: None,
    right_child_id: None,
  }
  for
    (kind, field, value) in [
      (base.kind, "part_id", JString("P")),
      (Remnant, "rotated", JBool(false)),
      (Remnant, "cut_step", JNumber("1")),
      (Internal(1), "part_id", JString("P")),
      (Internal(1), "rotated", JBool(false)),
      (FinishedPart("P", false), "cut_step", JNumber("2")),
    ] {
    let v = encode_cut_node({ ..base, kind, })
    assert_true(decode_cut_node(v, "$") is Ok(_))
    guard v is JObject(fields) else { fail("expected a node object") }
    let edited = fields.map(fn(pair) {
      if pair.0 == field {
        (field, value)
      } else {
        pair
      }
    })
    guard decode_cut_node(JObject(edited), "$") is Err(e) else {
      fail("ignored conflicting \{field}")
    }
    assert_eq(e.code, ValidationError)
    assert_eq(e.path, "$." + field)
  }
}

///|
test "inventory event variants preserve null padding but reject conflicting stock identities" {
  let events : Array[@panelsaw.InventoryEvent] = [
    AddedNewBoard("B", 50L),
    ConsumedStock("B", "T", 50L),
    RecoveredRemnant("R", "B", "T", 2, 30L),
    ScrappedRemnant("B", "T", 3, 20L),
  ]
  for event in events {
    guard encode_inventory_event(event) is JObject(fields) else {
      fail("expected an event object")
    }
    for
      key in [
        "stock_id", "remnant_id", "batch_id", "parent_stock_id", "source_node_id",
      ] {
      if obj_get(fields, key) is Some(_) {
        continue
      }
      let padded = fields.copy()
      padded.push((key, JNull))
      assert_true(decode_inventory_event(JObject(padded), "$") is Ok(_))
      let conflict = fields.copy()
      conflict.push(
        (
          key,
          if key == "source_node_id" {
            JNumber("7")
          } else {
            JString("extra")
          },
        ),
      )
      guard decode_inventory_event(JObject(conflict), "$") is Err(e) else {
        fail("ignored conflicting \{key}")
      }
      assert_eq(e.code, ValidationError)
      assert_eq(e.path, "$." + key)
    }
  }
}

///|
test "no_retrim accepts omitted, null or zero trim and rejects contradictory margins" {
  assert_true(
    decode_remnant_trim(encode_remnant_trim(NoRetrim), "$") is Ok(NoRetrim),
  )
  for key in ["trim_left", "trim_right", "trim_top", "trim_bottom"] {
    for
      value in [JNull, JNumber("0"), JNumber("1"), JNumber("-1"), JString("0")] {
      let body : JsonVal = JObject([
        ("mode", JString("no_retrim")),
        (key, value),
      ])
      let result = decode_remnant_trim(body, "$")
      match value {
        JNull | JNumber("0") => assert_true(result is Ok(NoRetrim))
        _ => {
          guard result is Err(e) else { fail("ignored invalid margin") }
          assert_eq(e.path, "$." + key)
        }
      }
    }
  }
  let full = encode_remnant_trim(ExplicitRetrim(1, 2, 3, 4))
  assert_true(decode_remnant_trim(full, "$") is Ok(ExplicitRetrim(1, 2, 3, 4)))
}
