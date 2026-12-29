///|
/// Top-level document wrapper for a single-board order input (`kind = "single_board_order"`).
#derive(Eq, Debug)
pub(all) struct SingleBoardOrderDoc {
  board : @panelsaw.Board
  rules : @panelsaw.CutRules
  parts : Array[@panelsaw.Part]
}

///|
pub extend SingleBoardOrderDoc with Eq::{equal, not_equal}

///|
pub extend SingleBoardOrderDoc with @debug.Debug::{to_repr}

///|
/// Top-level document wrapper for a multi-board order input (`kind = "multi_board_order"`).
#derive(Eq, Debug)
pub(all) struct MultiBoardOrderDoc {
  opening_inventory : @panelsaw.Inventory
  added_new_boards : Array[@panelsaw.StockItem]
  order : @panelsaw.BatchOrder
}

///|
pub extend MultiBoardOrderDoc with Eq::{equal, not_equal}

///|
pub extend MultiBoardOrderDoc with @debug.Debug::{to_repr}

///|
/// One batch entry inside a cross-batch order input.
#derive(Eq, Debug)
pub(all) struct CrossBatchInputItem {
  added_new_boards : Array[@panelsaw.StockItem]
  order : @panelsaw.BatchOrder
}

///|
pub extend CrossBatchInputItem with Eq::{equal, not_equal}

///|
pub extend CrossBatchInputItem with @debug.Debug::{to_repr}

///|
/// Top-level document wrapper for a multi-batch input (`kind = "cross_batch_order"`).
#derive(Eq, Debug)
pub(all) struct CrossBatchOrderDoc {
  initial_inventory : @panelsaw.Inventory
  batches : Array[CrossBatchInputItem]
}

///|
pub extend CrossBatchOrderDoc with Eq::{equal, not_equal}

///|
pub extend CrossBatchOrderDoc with @debug.Debug::{to_repr}

///|
// --- Top-Level Document Public Codecs ---

///|
/// Encode a SingleBoardOrderDoc (`kind = "single_board_order"`).
pub fn encode_single_board_order(doc : SingleBoardOrderDoc) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("single_board_order")),
    ("board", encode_board(doc.board)),
    ("rules", encode_rules(doc.rules)),
    ("parts", JArray(doc.parts.map(encode_part))),
  ])
}

///|
/// Decode a SingleBoardOrderDoc from JSON text strictly.
pub fn decode_single_board_order(
  src : String,
) -> Result[SingleBoardOrderDoc, ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      ["schema_version", "kind", "board", "rules", "parts"],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "single_board_order") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let board = match
    req_field(fs, "board", "$").bind(fn(a) { decode_board(a, "$.board") }) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  let rules = match
    req_field(fs, "rules", "$").bind(fn(a) { decode_rules(a, "$.rules") }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let parts_arr = match
    req_field(fs, "parts", "$").bind(fn(a) { decode_array(a, "$.parts") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let parts : Array[@panelsaw.Part] = []
  for i = 0; i < parts_arr.length(); i = i + 1 {
    match decode_part(parts_arr[i], "$.parts[\{i}]") {
      Ok(p) => parts.push(p)
      Err(e) => return Err(e)
    }
  }
  Ok({ board, rules, parts, })
}

///|
/// Encode a MultiBoardOrderDoc (`kind = "multi_board_order"`).
pub fn encode_multi_board_order(doc : MultiBoardOrderDoc) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("multi_board_order")),
    ("opening_inventory", encode_inventory(doc.opening_inventory)),
    ("added_new_boards", JArray(doc.added_new_boards.map(encode_stock_item))),
    ("order", encode_batch_order(doc.order)),
  ])
}

///|
/// Decode a MultiBoardOrderDoc from JSON text strictly.
pub fn decode_multi_board_order(
  src : String,
) -> Result[MultiBoardOrderDoc, ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      [
        "schema_version", "kind", "opening_inventory", "added_new_boards", "order",
      ],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "multi_board_order") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let opening = match
    req_field(fs, "opening_inventory", "$").bind(fn(a) {
      decode_inventory(a, "$.opening_inventory")
    }) {
    Ok(inv) => inv
    Err(e) => return Err(e)
  }
  let added : Array[@panelsaw.StockItem] = match
    obj_get(fs, "added_new_boards") {
    None => []
    Some(x) => {
      let arr = match decode_array(x, "$.added_new_boards") {
        Ok(xs) => xs
        Err(e) => return Err(e)
      }
      let out : Array[@panelsaw.StockItem] = []
      for i = 0; i < arr.length(); i = i + 1 {
        match decode_stock_item(arr[i], "$.added_new_boards[\{i}]") {
          Ok(nb) => out.push(nb)
          Err(e) => return Err(e)
        }
      }
      out
    }
  }
  let order = match
    req_field(fs, "order", "$").bind(fn(a) { decode_batch_order(a, "$.order") }) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  Ok({ opening_inventory: opening, added_new_boards: added, order, })
}

///|
/// Encode a CrossBatchOrderDoc (`kind = "cross_batch_order"`).
pub fn encode_cross_batch_order(doc : CrossBatchOrderDoc) -> JsonVal {
  let batches_json = doc.batches.map(fn(b) {
    JObject([
      ("added_new_boards", JArray(b.added_new_boards.map(encode_stock_item))),
      ("order", encode_batch_order(b.order)),
    ])
  })
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cross_batch_order")),
    ("initial_inventory", encode_inventory(doc.initial_inventory)),
    ("batches", JArray(batches_json)),
  ])
}

///|
/// Decode a CrossBatchOrderDoc from JSON text strictly.
pub fn decode_cross_batch_order(
  src : String,
) -> Result[CrossBatchOrderDoc, ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      ["schema_version", "kind", "initial_inventory", "batches"],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "cross_batch_order") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let init_inv = match
    req_field(fs, "initial_inventory", "$").bind(fn(a) {
      decode_inventory(a, "$.initial_inventory")
    }) {
    Ok(inv) => inv
    Err(e) => return Err(e)
  }
  let b_arr = match
    req_field(fs, "batches", "$").bind(fn(a) { decode_array(a, "$.batches") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let batches : Array[CrossBatchInputItem] = []
  let seen_batches : Map[String, Bool] = Map([])
  for i = 0; i < b_arr.length(); i = i + 1 {
    let bp = "$.batches[\{i}]"
    let bfs = match
      expect_object_fields(b_arr[i], ["added_new_boards", "order"], bp) {
      Ok(f) => f
      Err(e) => return Err(e)
    }
    let added : Array[@panelsaw.StockItem] = match
      obj_get(bfs, "added_new_boards") {
      None => []
      Some(x) => {
        let arr = match decode_array(x, "\{bp}.added_new_boards") {
          Ok(xs) => xs
          Err(e) => return Err(e)
        }
        let out : Array[@panelsaw.StockItem] = []
        for j = 0; j < arr.length(); j = j + 1 {
          match decode_stock_item(arr[j], "\{bp}.added_new_boards[\{j}]") {
            Ok(nb) => out.push(nb)
            Err(e) => return Err(e)
          }
        }
        out
      }
    }
    let order = match
      req_field(bfs, "order", bp).bind(fn(a) {
        decode_batch_order(a, "\{bp}.order")
      }) {
      Ok(o) => o
      Err(e) => return Err(e)
    }
    if seen_batches.contains(order.batch_id) {
      return Err(
        make_proto_err(
          ValidationError,
          "\{bp}.order.batch_id",
          "unique batch_id within one sequence",
          order.batch_id,
          "Duplicate batch ID.",
        ),
      )
    }
    seen_batches[order.batch_id] = true
    batches.push({ added_new_boards: added, order, })
  }
  Ok({ initial_inventory: init_inv, batches, })
}

///|
/// Encode a single-board CutPlan document (`kind = "single_board_plan"`).
pub fn encode_single_board_plan(
  plan : @panelsaw.CutPlan,
  validation~ : @panelsaw.ValidationResult? = None,
) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("single_board_plan")),
    ("plan", encode_cut_plan_body(plan)),
    (
      "validation",
      match validation {
        Some(v) => encode_validation_result(v)
        None => JNull
      },
    ),
  ])
}

///|
/// Decode a single-board CutPlan document strictly (ignoring optional validation summary).
pub fn decode_single_board_plan(
  src : String,
) -> Result[@panelsaw.CutPlan, ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      ["schema_version", "kind", "plan", "validation"],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "single_board_plan") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  req_field(fs, "plan", "$").bind(fn(a) { decode_cut_plan_body(a, "$.plan") })
}

///|
/// Encode a multi-board plan document (`kind = "multi_board_plan"`).
pub fn encode_multi_board_plan(
  plan : @panelsaw.MultiBoardPlan,
  closing_inventory : @panelsaw.Inventory,
  validation~ : @panelsaw.BatchValidationResult? = None,
) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("multi_board_plan")),
    ("plan", encode_multi_board_plan_body(plan)),
    ("closing_inventory", encode_inventory(closing_inventory)),
    (
      "validation",
      match validation {
        Some(v) => encode_batch_validation_result(v)
        None => JNull
      },
    ),
  ])
}

///|
/// Decode a multi-board plan document (`plan`, `closing_inventory`).
pub fn decode_multi_board_plan(
  src : String,
) -> Result[(@panelsaw.MultiBoardPlan, @panelsaw.Inventory), ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      ["schema_version", "kind", "plan", "closing_inventory", "validation"],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "multi_board_plan") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let plan = match
    req_field(fs, "plan", "$").bind(fn(a) {
      decode_multi_board_plan_body(a, "$.plan")
    }) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let closing = match
    req_field(fs, "closing_inventory", "$").bind(fn(a) {
      decode_inventory(a, "$.closing_inventory")
    }) {
    Ok(inv) => inv
    Err(e) => return Err(e)
  }
  Ok((plan, closing))
}

///|
/// Encode a cross-batch ledger document (`kind = "cross_batch_ledger"`).
pub fn encode_cross_batch_ledger(
  initial_inventory : @panelsaw.Inventory,
  batches : Array[@panelsaw.BatchRecord],
  validation : @panelsaw.BatchValidationResult,
) -> JsonVal {
  let batches_json = batches.map(fn(rec) {
    JObject([
      ("added_new_boards", JArray(rec.added_new_boards.map(encode_stock_item))),
      ("order", encode_batch_order(rec.order)),
      ("plan", encode_multi_board_plan_body(rec.plan)),
      ("closing_inventory", encode_inventory(rec.closing_inventory)),
    ])
  })
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cross_batch_ledger")),
    ("initial_inventory", encode_inventory(initial_inventory)),
    ("batches", JArray(batches_json)),
    ("validation", encode_batch_validation_result(validation)),
  ])
}

///|
/// Decode a cross-batch ledger document (`initial_inventory`, `batches`) for independent verification.
pub fn decode_cross_batch_ledger(
  src : String,
) -> Result[(@panelsaw.Inventory, Array[@panelsaw.BatchRecord]), ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fs = match
    expect_object_fields(
      root,
      ["schema_version", "kind", "initial_inventory", "batches", "validation"],
      "$",
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  match check_doc_header(fs, "cross_batch_ledger") {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let init_inv = match
    req_field(fs, "initial_inventory", "$").bind(fn(a) {
      decode_inventory(a, "$.initial_inventory")
    }) {
    Ok(inv) => inv
    Err(e) => return Err(e)
  }
  let b_arr = match
    req_field(fs, "batches", "$").bind(fn(a) { decode_array(a, "$.batches") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let recs : Array[@panelsaw.BatchRecord] = []
  let seen_batches : Map[String, Bool] = Map([])
  for i = 0; i < b_arr.length(); i = i + 1 {
    let bp = "$.batches[\{i}]"
    let bfs = match
      expect_object_fields(
        b_arr[i],
        ["added_new_boards", "order", "plan", "closing_inventory"],
        bp,
      ) {
      Ok(f) => f
      Err(e) => return Err(e)
    }
    let added : Array[@panelsaw.StockItem] = match
      obj_get(bfs, "added_new_boards") {
      None => []
      Some(x) => {
        let arr = match decode_array(x, "\{bp}.added_new_boards") {
          Ok(xs) => xs
          Err(e) => return Err(e)
        }
        let out : Array[@panelsaw.StockItem] = []
        for j = 0; j < arr.length(); j = j + 1 {
          match decode_stock_item(arr[j], "\{bp}.added_new_boards[\{j}]") {
            Ok(nb) => out.push(nb)
            Err(e) => return Err(e)
          }
        }
        out
      }
    }
    let order = match
      req_field(bfs, "order", bp).bind(fn(a) {
        decode_batch_order(a, "\{bp}.order")
      }) {
      Ok(o) => o
      Err(e) => return Err(e)
    }
    if seen_batches.contains(order.batch_id) {
      return Err(
        make_proto_err(
          ValidationError,
          "\{bp}.order.batch_id",
          "unique batch_id within one sequence",
          order.batch_id,
          "Duplicate batch ID.",
        ),
      )
    }
    seen_batches[order.batch_id] = true
    let plan = match
      req_field(bfs, "plan", bp).bind(fn(a) {
        decode_multi_board_plan_body(a, "\{bp}.plan")
      }) {
      Ok(p) => p
      Err(e) => return Err(e)
    }
    let closing = match
      req_field(bfs, "closing_inventory", bp).bind(fn(a) {
        decode_inventory(a, "\{bp}.closing_inventory")
      }) {
      Ok(inv) => inv
      Err(e) => return Err(e)
    }
    recs.push({
      added_new_boards: added,
      order,
      plan,
      closing_inventory: closing,
    })
  }
  Ok((init_inv, recs))
}

///|
/// Encode a standalone validation report (`kind = "validation_report"`).
/// Explicitly distinguishes `plan_unexecutable_order_feasibility_unproven` from
/// claiming an order has no feasible solution.
pub fn encode_single_validation_report(
  res : @panelsaw.ValidationResult,
  target_kind~ : String = "single_board_plan",
) -> JsonVal {
  let scope = if target_kind == "single_board_order" {
    if res.is_valid {
      "order_input_valid_feasibility_unproven"
    } else {
      "order_input_invalid_feasibility_unproven"
    }
  } else if res.is_valid {
    "plan_valid"
  } else {
    "plan_unexecutable_order_feasibility_unproven"
  }
  let fields = [
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("validation_report")),
    ("target_kind", JString(target_kind)),
    ("is_valid", JBool(res.is_valid)),
    ("conclusion_scope", JString(scope)),
    ("result", encode_validation_result(res)),
  ]
  if target_kind == "single_board_order" {
    fields.push(("validation_scope", JString("order_input_only")))
  }
  JObject(fields)
}

///|
/// Encode a standalone cross-batch validation report (`kind = "validation_report"`).
pub fn encode_batch_validation_report(
  target_kind : String,
  res : @panelsaw.BatchValidationResult,
  validation_scope~ : String = "external_authoritative_order",
) -> JsonVal {
  let scope = if target_kind == "multi_board_order" ||
    target_kind == "cross_batch_order" {
    if res.is_valid {
      "order_input_valid_feasibility_unproven"
    } else {
      "order_input_invalid_feasibility_unproven"
    }
  } else if res.is_valid {
    "plan_valid"
  } else {
    "plan_unexecutable_order_feasibility_unproven"
  }
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("validation_report")),
    ("target_kind", JString(target_kind)),
    ("validation_scope", JString(validation_scope)),
    ("is_valid", JBool(res.is_valid)),
    ("conclusion_scope", JString(scope)),
    ("result", encode_batch_validation_result(res)),
  ])
}
