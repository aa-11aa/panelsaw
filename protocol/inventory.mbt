///|
// --- Phase 2 Domain Codecs ---

fn encode_stock_item(it : @panelsaw.StockItem) -> JsonVal {
  JObject([
    ("id", JString(it.id)),
    ("kind", encode_stock_kind(it.kind)),
    ("origin_board_id", JString(it.origin_board_id)),
    ("source_batch_id", JString(it.source_batch_id)),
    (
      "source_node_id",
      match it.source_node_id {
        Some(n) => encode_i32(n)
        None => JNull
      },
    ),
    (
      "parent_stock_id",
      match it.parent_stock_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    ("width", encode_i32(it.width)),
    ("height", encode_i32(it.height)),
    ("material", JString(it.material)),
    ("thickness", encode_i32(it.thickness)),
    ("grain", encode_grain(it.grain)),
    ("status", encode_stock_status(it.status)),
    ("is_trimmed", JBool(it.is_trimmed)),
  ])
}

///|
fn decode_stock_item(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.StockItem, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "id", "kind", "origin_board_id", "source_batch_id", "source_node_id", "parent_stock_id",
        "width", "height", "material", "thickness", "grain", "status", "is_trimmed",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let id = match
    req_field(fs, "id", path).bind(fn(a) { decode_string(a, "\{path}.id") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let kind = match
    req_field(fs, "kind", path).bind(fn(a) {
      decode_stock_kind(a, "\{path}.kind")
    }) {
    Ok(k) => k
    Err(e) => return Err(e)
  }
  let origin_board_id = match obj_get(fs, "origin_board_id") {
    None =>
      match kind {
        NewBoard => id
        ReusableRemnant =>
          return Err(
            make_proto_err(
              MissingRequiredField,
              "\{path}.origin_board_id",
              "origin_board_id for reusable_remnant",
              "missing",
              "Reusable remnant must specify origin_board_id.",
            ),
          )
      }
    Some(x) =>
      match decode_string(x, "\{path}.origin_board_id") {
        Ok(s) => s
        Err(e) => return Err(e)
      }
  }
  let source_batch_id = match obj_get(fs, "source_batch_id") {
    None =>
      match kind {
        NewBoard => "INITIAL"
        ReusableRemnant =>
          return Err(
            make_proto_err(
              MissingRequiredField,
              "\{path}.source_batch_id",
              "source_batch_id for reusable_remnant",
              "missing",
              "Reusable remnant must specify source_batch_id.",
            ),
          )
      }
    Some(x) =>
      match decode_string(x, "\{path}.source_batch_id") {
        Ok(s) => s
        Err(e) => return Err(e)
      }
  }
  let source_node_id = match decode_opt_i32(fs, "source_node_id", path) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let parent_stock_id = match decode_opt_string(fs, "parent_stock_id", path) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let width = match
    req_field(fs, "width", path).bind(fn(a) { decode_i32(a, "\{path}.width") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let height = match
    req_field(fs, "height", path).bind(fn(a) { decode_i32(a, "\{path}.height") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let material = match
    req_field(fs, "material", path).bind(fn(a) {
      decode_string(a, "\{path}.material")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let thickness = match
    req_field(fs, "thickness", path).bind(fn(a) {
      decode_i32(a, "\{path}.thickness")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let grain = match obj_get(fs, "grain") {
    None => @panelsaw.GrainDirection::NoGrain
    Some(x) =>
      match decode_grain(x, "\{path}.grain") {
        Ok(g) => g
        Err(e) => return Err(e)
      }
  }
  let status = match obj_get(fs, "status") {
    None => @panelsaw.StockStatus::Available
    Some(x) =>
      match decode_stock_status(x, "\{path}.status") {
        Ok(st) => st
        Err(e) => return Err(e)
      }
  }
  let is_trimmed = match obj_get(fs, "is_trimmed") {
    None => kind == ReusableRemnant
    Some(x) =>
      match decode_bool(x, "\{path}.is_trimmed") {
        Ok(b) => b
        Err(e) => return Err(e)
      }
  }
  Ok({
    id,
    kind,
    origin_board_id,
    source_batch_id,
    source_node_id,
    parent_stock_id,
    width,
    height,
    material,
    thickness,
    grain,
    status,
    is_trimmed,
  })
}

///|
fn encode_inventory(inv : @panelsaw.Inventory) -> JsonVal {
  JArray(inv.items.map(encode_stock_item))
}

///|
fn decode_inventory(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.Inventory, ProtocolError] {
  let arr = match decode_array(v, path) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let items : Array[@panelsaw.StockItem] = []
  for i = 0; i < arr.length(); i = i + 1 {
    match decode_stock_item(arr[i], "\{path}[\{i}]") {
      Ok(it) => items.push(it)
      Err(e) => return Err(e)
    }
  }
  Ok({ items, })
}

///|
fn encode_recovery_rules(r : @panelsaw.RecoveryRules) -> JsonVal {
  JObject([
    ("min_width", encode_i32(r.min_width)),
    ("min_height", encode_i32(r.min_height)),
    ("min_area", encode_i64_string(r.min_area)),
    ("allow_swap_dimensions", JBool(r.allow_swap_dimensions)),
  ])
}

///|
fn decode_recovery_rules(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.RecoveryRules, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      ["min_width", "min_height", "min_area", "allow_swap_dimensions"],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let mw = match obj_get(fs, "min_width") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.min_width") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let mh = match obj_get(fs, "min_height") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.min_height") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let ma = match obj_get(fs, "min_area") {
    None => 0L
    Some(x) =>
      match decode_i64_exact(x, "\{path}.min_area") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let sw = match obj_get(fs, "allow_swap_dimensions") {
    None => false
    Some(x) =>
      match decode_bool(x, "\{path}.allow_swap_dimensions") {
        Ok(b) => b
        Err(e) => return Err(e)
      }
  }
  Ok({ min_width: mw, min_height: mh, min_area: ma, allow_swap_dimensions: sw, })
}

///|
fn encode_remnant_trim(p : @panelsaw.RemnantTrimPolicy) -> JsonVal {
  match p {
    NoRetrim => JObject([("mode", JString("no_retrim"))])
    ExplicitRetrim(l, r, t, b) =>
      JObject([
        ("mode", JString("explicit_retrim")),
        ("trim_left", encode_i32(l)),
        ("trim_right", encode_i32(r)),
        ("trim_top", encode_i32(t)),
        ("trim_bottom", encode_i32(b)),
      ])
  }
}

///|
fn decode_remnant_trim(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.RemnantTrimPolicy, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      ["mode", "trim_left", "trim_right", "trim_top", "trim_bottom"],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let mode = match
    req_field(fs, "mode", path).bind(fn(a) { decode_string(a, "\{path}.mode") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  match mode {
    "no_retrim" => {
      for key in ["trim_left", "trim_right", "trim_top", "trim_bottom"] {
        match decode_opt_i32(fs, key, path) {
          Err(e) => return Err(e)
          Ok(None) | Ok(Some(0)) => continue
          Ok(Some(n)) =>
            return Err(
              make_proto_err(
                ValidationError,
                "\{path}.\{key}",
                "absent, null or zero for no_retrim",
                n.to_string(),
                "Nonzero remnant margins require explicit_retrim.",
              ),
            )
        }
      }
      Ok(NoRetrim)
    }
    "explicit_retrim" => {
      let l = match
        req_field(fs, "trim_left", path).bind(fn(a) {
          decode_i32(a, "\{path}.trim_left")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      let r = match
        req_field(fs, "trim_right", path).bind(fn(a) {
          decode_i32(a, "\{path}.trim_right")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      let t = match
        req_field(fs, "trim_top", path).bind(fn(a) {
          decode_i32(a, "\{path}.trim_top")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      let b = match
        req_field(fs, "trim_bottom", path).bind(fn(a) {
          decode_i32(a, "\{path}.trim_bottom")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      Ok(ExplicitRetrim(l, r, t, b))
    }
    other =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          "\{path}.mode",
          "no_retrim | explicit_retrim",
          other,
          "Invalid remnant_trim mode.",
        ),
      )
  }
}

///|
fn encode_order_part(op : @panelsaw.OrderPart) -> JsonVal {
  JObject([
    ("id", JString(op.part.id)),
    ("width", encode_i32(op.part.width)),
    ("height", encode_i32(op.part.height)),
    ("allow_rotate", JBool(op.part.allow_rotate)),
    ("material", JString(op.material)),
    ("thickness", encode_i32(op.thickness)),
    ("grain", encode_grain(op.grain)),
  ])
}

///|
fn decode_order_part(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.OrderPart, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "id", "width", "height", "allow_rotate", "material", "thickness", "grain",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let id = match
    req_field(fs, "id", path).bind(fn(a) { decode_string(a, "\{path}.id") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let width = match
    req_field(fs, "width", path).bind(fn(a) { decode_i32(a, "\{path}.width") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let height = match
    req_field(fs, "height", path).bind(fn(a) { decode_i32(a, "\{path}.height") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let rot = match obj_get(fs, "allow_rotate") {
    None => false
    Some(x) =>
      match decode_bool(x, "\{path}.allow_rotate") {
        Ok(b) => b
        Err(e) => return Err(e)
      }
  }
  let material = match
    req_field(fs, "material", path).bind(fn(a) {
      decode_string(a, "\{path}.material")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let thickness = match
    req_field(fs, "thickness", path).bind(fn(a) {
      decode_i32(a, "\{path}.thickness")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let grain = match obj_get(fs, "grain") {
    None => @panelsaw.GrainDirection::NoGrain
    Some(x) =>
      match decode_grain(x, "\{path}.grain") {
        Ok(g) => g
        Err(e) => return Err(e)
      }
  }
  Ok({
    part: { id, width, height, allow_rotate: rot, },
    material,
    thickness,
    grain,
  })
}

///|
fn encode_batch_order(o : @panelsaw.BatchOrder) -> JsonVal {
  JObject([
    ("batch_id", JString(o.batch_id)),
    ("parts", JArray(o.parts.map(encode_order_part))),
    ("rules", encode_rules(o.rules)),
    ("remnant_trim", encode_remnant_trim(o.remnant_trim)),
    ("recovery", encode_recovery_rules(o.recovery)),
  ])
}

///|
fn decode_batch_order(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.BatchOrder, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      ["batch_id", "parts", "rules", "remnant_trim", "recovery"],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let batch_id = match
    req_field(fs, "batch_id", path).bind(fn(a) {
      decode_string(a, "\{path}.batch_id")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let parts_arr = match
    req_field(fs, "parts", path).bind(fn(a) { decode_array(a, "\{path}.parts") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let parts : Array[@panelsaw.OrderPart] = []
  for i = 0; i < parts_arr.length(); i = i + 1 {
    match decode_order_part(parts_arr[i], "\{path}.parts[\{i}]") {
      Ok(op) => parts.push(op)
      Err(e) => return Err(e)
    }
  }
  let rules = match
    req_field(fs, "rules", path).bind(fn(a) { decode_rules(a, "\{path}.rules") }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let remnant_trim = match obj_get(fs, "remnant_trim") {
    None => @panelsaw.RemnantTrimPolicy::NoRetrim
    Some(x) =>
      match decode_remnant_trim(x, "\{path}.remnant_trim") {
        Ok(rt) => rt
        Err(e) => return Err(e)
      }
  }
  let recovery = match
    req_field(fs, "recovery", path).bind(fn(a) {
      decode_recovery_rules(a, "\{path}.recovery")
    }) {
    Ok(rec) => rec
    Err(e) => return Err(e)
  }
  Ok({ batch_id, parts, rules, remnant_trim, recovery, })
}
