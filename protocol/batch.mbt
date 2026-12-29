///|
fn encode_scrap_record(sc : @panelsaw.ScrapRecord) -> JsonVal {
  JObject([
    ("stock_id", JString(sc.stock_id)),
    ("node_id", encode_i32(sc.node_id)),
    ("rect", encode_rect(sc.rect)),
    ("area", encode_i64_string(sc.area)),
  ])
}

///|
fn decode_scrap_record(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.ScrapRecord, ProtocolError] {
  let fs = match
    expect_object_fields(v, ["stock_id", "node_id", "rect", "area"], path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let sid = match
    req_field(fs, "stock_id", path).bind(fn(a) {
      decode_string(a, "\{path}.stock_id")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let nid = match
    req_field(fs, "node_id", path).bind(fn(a) {
      decode_i32(a, "\{path}.node_id")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let rect = match
    req_field(fs, "rect", path).bind(fn(a) { decode_rect(a, "\{path}.rect") }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let area = match
    req_field(fs, "area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Ok({ stock_id: sid, node_id: nid, rect, area, })
}

///|
fn encode_board_assignment(a : @panelsaw.BoardAssignment) -> JsonVal {
  JObject([
    ("stock_id", JString(a.stock_id)),
    ("stock_kind", encode_stock_kind(a.stock_kind)),
    ("effective_rules", encode_rules(a.effective_rules)),
    ("assigned_part_ids", JArray(a.assigned_part_ids.map(fn(s) { JString(s) }))),
    ("cut_plan", encode_cut_plan_body(a.cut_plan)),
    ("recovered_remnants", JArray(a.recovered_remnants.map(encode_stock_item))),
    ("scrap_records", JArray(a.scrap_records.map(encode_scrap_record))),
  ])
}

///|
fn decode_board_assignment(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.BoardAssignment, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "stock_id", "stock_kind", "effective_rules", "assigned_part_ids", "cut_plan",
        "recovered_remnants", "scrap_records",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let sid = match
    req_field(fs, "stock_id", path).bind(fn(a) {
      decode_string(a, "\{path}.stock_id")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let sk = match
    req_field(fs, "stock_kind", path).bind(fn(a) {
      decode_stock_kind(a, "\{path}.stock_kind")
    }) {
    Ok(k) => k
    Err(e) => return Err(e)
  }
  let er = match
    req_field(fs, "effective_rules", path).bind(fn(a) {
      decode_rules(a, "\{path}.effective_rules")
    }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let ap_arr = match
    req_field(fs, "assigned_part_ids", path).bind(fn(a) {
      decode_array(a, "\{path}.assigned_part_ids")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let assigned : Array[String] = []
  for i = 0; i < ap_arr.length(); i = i + 1 {
    match decode_string(ap_arr[i], "\{path}.assigned_part_ids[\{i}]") {
      Ok(s) => assigned.push(s)
      Err(e) => return Err(e)
    }
  }
  let cp = match
    req_field(fs, "cut_plan", path).bind(fn(a) {
      decode_cut_plan_body(a, "\{path}.cut_plan")
    }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let rec_arr = match
    req_field(fs, "recovered_remnants", path).bind(fn(a) {
      decode_array(a, "\{path}.recovered_remnants")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let recs : Array[@panelsaw.StockItem] = []
  for i = 0; i < rec_arr.length(); i = i + 1 {
    match decode_stock_item(rec_arr[i], "\{path}.recovered_remnants[\{i}]") {
      Ok(r) => recs.push(r)
      Err(e) => return Err(e)
    }
  }
  let sc_arr = match
    req_field(fs, "scrap_records", path).bind(fn(a) {
      decode_array(a, "\{path}.scrap_records")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let scraps : Array[@panelsaw.ScrapRecord] = []
  for i = 0; i < sc_arr.length(); i = i + 1 {
    match decode_scrap_record(sc_arr[i], "\{path}.scrap_records[\{i}]") {
      Ok(s) => scraps.push(s)
      Err(e) => return Err(e)
    }
  }
  Ok({
    stock_id: sid,
    stock_kind: sk,
    effective_rules: er,
    assigned_part_ids: assigned,
    cut_plan: cp,
    recovered_remnants: recs,
    scrap_records: scraps,
  })
}

///|
fn encode_inventory_event(ev : @panelsaw.InventoryEvent) -> JsonVal {
  match ev {
    AddedNewBoard(sid, area) =>
      JObject([
        ("type", JString("added_new_board")),
        ("stock_id", JString(sid)),
        ("area", encode_i64_string(area)),
      ])
    ConsumedStock(sid, bid, area) =>
      JObject([
        ("type", JString("consumed_stock")),
        ("stock_id", JString(sid)),
        ("batch_id", JString(bid)),
        ("area", encode_i64_string(area)),
      ])
    RecoveredRemnant(rid, pid, bid, nid, area) =>
      JObject([
        ("type", JString("recovered_remnant")),
        ("remnant_id", JString(rid)),
        ("parent_stock_id", JString(pid)),
        ("batch_id", JString(bid)),
        ("source_node_id", encode_i32(nid)),
        ("area", encode_i64_string(area)),
      ])
    ScrappedRemnant(pid, bid, nid, area) =>
      JObject([
        ("type", JString("scrapped_remnant")),
        ("parent_stock_id", JString(pid)),
        ("batch_id", JString(bid)),
        ("source_node_id", encode_i32(nid)),
        ("area", encode_i64_string(area)),
      ])
  }
}

///|
fn decode_inventory_event(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.InventoryEvent, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "type", "stock_id", "remnant_id", "parent_stock_id", "batch_id", "source_node_id",
        "area",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let ty = match
    req_field(fs, "type", path).bind(fn(a) { decode_string(a, "\{path}.type") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let area = match
    req_field(fs, "area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let inactive = match ty {
    "added_new_board" =>
      ["batch_id", "parent_stock_id", "source_node_id", "remnant_id"]
    "consumed_stock" => ["parent_stock_id", "source_node_id", "remnant_id"]
    "recovered_remnant" => ["stock_id"]
    "scrapped_remnant" => ["stock_id", "remnant_id"]
    _ => []
  }
  if inactive_field_error(fs, inactive, ty, path) is Some(e) {
    return Err(e)
  }
  match ty {
    "added_new_board" => {
      let sid = match
        req_field(fs, "stock_id", path).bind(fn(a) {
          decode_string(a, "\{path}.stock_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      Ok(AddedNewBoard(sid, area))
    }
    "consumed_stock" => {
      let sid = match
        req_field(fs, "stock_id", path).bind(fn(a) {
          decode_string(a, "\{path}.stock_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let bid = match
        req_field(fs, "batch_id", path).bind(fn(a) {
          decode_string(a, "\{path}.batch_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      Ok(ConsumedStock(sid, bid, area))
    }
    "recovered_remnant" => {
      let rid = match
        req_field(fs, "remnant_id", path).bind(fn(a) {
          decode_string(a, "\{path}.remnant_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let pid = match
        req_field(fs, "parent_stock_id", path).bind(fn(a) {
          decode_string(a, "\{path}.parent_stock_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let bid = match
        req_field(fs, "batch_id", path).bind(fn(a) {
          decode_string(a, "\{path}.batch_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let nid = match
        req_field(fs, "source_node_id", path).bind(fn(a) {
          decode_i32(a, "\{path}.source_node_id")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      Ok(RecoveredRemnant(rid, pid, bid, nid, area))
    }
    "scrapped_remnant" => {
      let pid = match
        req_field(fs, "parent_stock_id", path).bind(fn(a) {
          decode_string(a, "\{path}.parent_stock_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let bid = match
        req_field(fs, "batch_id", path).bind(fn(a) {
          decode_string(a, "\{path}.batch_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let nid = match
        req_field(fs, "source_node_id", path).bind(fn(a) {
          decode_i32(a, "\{path}.source_node_id")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      Ok(ScrappedRemnant(pid, bid, nid, area))
    }
    other =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          "\{path}.type",
          "added_new_board | consumed_stock | recovered_remnant | scrapped_remnant",
          other,
          "Invalid InventoryEvent type.",
        ),
      )
  }
}

///|
fn encode_batch_stats(s : @panelsaw.BatchStats) -> JsonVal {
  JObject([
    ("opening_available_area", encode_i64_string(s.opening_available_area)),
    ("added_new_board_area", encode_i64_string(s.added_new_board_area)),
    ("consumed_new_board_area", encode_i64_string(s.consumed_new_board_area)),
    ("consumed_remnant_area", encode_i64_string(s.consumed_remnant_area)),
    ("consumed_new_board_count", encode_i32(s.consumed_new_board_count)),
    ("consumed_remnant_count", encode_i32(s.consumed_remnant_count)),
    ("delivered_parts_area", encode_i64_string(s.delivered_parts_area)),
    ("kerf_loss", encode_i64_string(s.kerf_loss)),
    ("trim_loss", encode_i64_string(s.trim_loss)),
    ("scrap_area", encode_i64_string(s.scrap_area)),
    ("recovered_remnant_area", encode_i64_string(s.recovered_remnant_area)),
    ("closing_available_area", encode_i64_string(s.closing_available_area)),
    ("total_cuts", encode_i32(s.total_cuts)),
    ("delivered_part_count", encode_i32(s.delivered_part_count)),
    ("unplaced_part_count", encode_i32(s.unplaced_part_count)),
  ])
}

///|
fn decode_batch_stats(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.BatchStats, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "opening_available_area", "added_new_board_area", "consumed_new_board_area",
        "consumed_remnant_area", "consumed_new_board_count", "consumed_remnant_count",
        "delivered_parts_area", "kerf_loss", "trim_loss", "scrap_area", "recovered_remnant_area",
        "closing_available_area", "total_cuts", "delivered_part_count", "unplaced_part_count",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let oa = match
    req_field(fs, "opening_available_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.opening_available_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let aa = match
    req_field(fs, "added_new_board_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.added_new_board_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let cna = match
    req_field(fs, "consumed_new_board_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.consumed_new_board_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let cra = match
    req_field(fs, "consumed_remnant_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.consumed_remnant_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let cnc = match
    req_field(fs, "consumed_new_board_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.consumed_new_board_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let crc = match
    req_field(fs, "consumed_remnant_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.consumed_remnant_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let dpa = match
    req_field(fs, "delivered_parts_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.delivered_parts_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let kl = match
    req_field(fs, "kerf_loss", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.kerf_loss")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let tl = match
    req_field(fs, "trim_loss", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.trim_loss")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let sa = match
    req_field(fs, "scrap_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.scrap_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let rra = match
    req_field(fs, "recovered_remnant_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.recovered_remnant_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let ca = match
    req_field(fs, "closing_available_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.closing_available_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let tc = match
    req_field(fs, "total_cuts", path).bind(fn(a) {
      decode_i32(a, "\{path}.total_cuts")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let dpc = match
    req_field(fs, "delivered_part_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.delivered_part_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let upc = match
    req_field(fs, "unplaced_part_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.unplaced_part_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Ok({
    opening_available_area: oa,
    added_new_board_area: aa,
    consumed_new_board_area: cna,
    consumed_remnant_area: cra,
    consumed_new_board_count: cnc,
    consumed_remnant_count: crc,
    delivered_parts_area: dpa,
    kerf_loss: kl,
    trim_loss: tl,
    scrap_area: sa,
    recovered_remnant_area: rra,
    closing_available_area: ca,
    total_cuts: tc,
    delivered_part_count: dpc,
    unplaced_part_count: upc,
  })
}

///|
fn encode_batch_validation_issue(
  iss : @panelsaw.BatchValidationIssue,
) -> JsonVal {
  JObject([
    ("code", JString(@debug.to_string(iss.code))),
    (
      "batch_id",
      match iss.batch_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    (
      "stock_id",
      match iss.stock_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    (
      "board_id",
      match iss.board_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    (
      "part_id",
      match iss.part_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    (
      "step",
      match iss.step {
        Some(n) => encode_i32(n)
        None => JNull
      },
    ),
    (
      "node_id",
      match iss.node_id {
        Some(n) => encode_i32(n)
        None => JNull
      },
    ),
    ("expected", JString(iss.expected)),
    ("actual", JString(iss.actual)),
    ("message", JString(iss.message)),
  ])
}

///|
pub fn encode_batch_validation_result(
  res : @panelsaw.BatchValidationResult,
) -> JsonVal {
  JObject([
    ("is_valid", JBool(res.is_valid)),
    ("area_balance_error", encode_i64_string(res.area_balance_error)),
    ("issues", JArray(res.issues.map(encode_batch_validation_issue))),
    (
      "recomputed_stats",
      match res.recomputed_stats {
        Some(st) => encode_batch_stats(st)
        None => JNull
      },
    ),
  ])
}

///|
fn encode_multi_board_plan_body(p : @panelsaw.MultiBoardPlan) -> JsonVal {
  JObject([
    ("batch_id", JString(p.batch_id)),
    ("stock_strategy", encode_stock_strategy(p.stock_strategy)),
    ("cut_strategy", encode_plan_strategy(p.cut_strategy)),
    ("status", encode_plan_status(p.status)),
    ("assignments", JArray(p.assignments.map(encode_board_assignment))),
    ("unplaced_part_ids", JArray(p.unplaced_part_ids.map(fn(s) { JString(s) }))),
    ("events", JArray(p.events.map(encode_inventory_event))),
    ("stats", encode_batch_stats(p.stats)),
  ])
}

///|
fn decode_multi_board_plan_body(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.MultiBoardPlan, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "batch_id", "stock_strategy", "cut_strategy", "status", "assignments", "unplaced_part_ids",
        "events", "stats",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let bid = match
    req_field(fs, "batch_id", path).bind(fn(a) {
      decode_string(a, "\{path}.batch_id")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let ss = match
    req_field(fs, "stock_strategy", path).bind(fn(a) {
      decode_stock_strategy(a, "\{path}.stock_strategy")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let cs = match
    req_field(fs, "cut_strategy", path).bind(fn(a) {
      decode_plan_strategy(a, "\{path}.cut_strategy")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let status = match
    req_field(fs, "status", path).bind(fn(a) {
      decode_plan_status(a, "\{path}.status")
    }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let as_arr = match
    req_field(fs, "assignments", path).bind(fn(a) {
      decode_array(a, "\{path}.assignments")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let assignments : Array[@panelsaw.BoardAssignment] = []
  for i = 0; i < as_arr.length(); i = i + 1 {
    match decode_board_assignment(as_arr[i], "\{path}.assignments[\{i}]") {
      Ok(a) => assignments.push(a)
      Err(e) => return Err(e)
    }
  }
  let unp_arr = match
    req_field(fs, "unplaced_part_ids", path).bind(fn(a) {
      decode_array(a, "\{path}.unplaced_part_ids")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let unplaced : Array[String] = []
  for i = 0; i < unp_arr.length(); i = i + 1 {
    match decode_string(unp_arr[i], "\{path}.unplaced_part_ids[\{i}]") {
      Ok(s) => unplaced.push(s)
      Err(e) => return Err(e)
    }
  }
  let ev_arr = match
    req_field(fs, "events", path).bind(fn(a) {
      decode_array(a, "\{path}.events")
    }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let events : Array[@panelsaw.InventoryEvent] = []
  for i = 0; i < ev_arr.length(); i = i + 1 {
    match decode_inventory_event(ev_arr[i], "\{path}.events[\{i}]") {
      Ok(ev) => events.push(ev)
      Err(e) => return Err(e)
    }
  }
  let stats = match
    req_field(fs, "stats", path).bind(fn(a) {
      decode_batch_stats(a, "\{path}.stats")
    }) {
    Ok(st) => st
    Err(e) => return Err(e)
  }
  Ok({
    batch_id: bid,
    stock_strategy: ss,
    cut_strategy: cs,
    status,
    assignments,
    unplaced_part_ids: unplaced,
    events,
    stats,
    input_issues: [],
  })
}
