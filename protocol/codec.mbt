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
/// Quantitative metrics row for one strategy in a strategy comparison report.
/// Utilization and remnant_reuse_rate are None (encoded as JSON null) when denominator is 0.
#derive(Eq, Debug)
pub(all) struct StrategyMetricsRow {
  strategy_id : String
  stock_strategy : @panelsaw.StockSelectionStrategy
  cut_strategy : @panelsaw.PlanStrategy
  rank : Int32
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  delivered_parts_area : Int64
  processed_material_area : Int64
  external_input_material_area : Int64
  single_batch_utilization_bps : Int64?
  cross_batch_utilization_bps : Int64?
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  total_cuts : Int32
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  opening_available_remnant_area : Int64
  consumed_opening_remnant_area : Int64
  remnant_reuse_rate_bps : Int64?
  is_valid : Bool
  area_balance_error : Int64
}

///|
pub extend StrategyMetricsRow with Eq::{equal, not_equal}

///|
pub extend StrategyMetricsRow with @debug.Debug::{to_repr}

///|
/// Helper: lookup a field in a JObject by key.
fn obj_get(fields : Array[(String, JsonVal)], key : String) -> JsonVal? {
  for pair in fields {
    let (k, v) = pair
    if k == key {
      return Some(v)
    }
  }
  None
}

///|
/// Expect a JObject and enforce strict unknown-field rejection.
fn expect_object_fields(
  v : JsonVal,
  allowed : Array[String],
  path : String,
) -> Result[Array[(String, JsonVal)], ProtocolError] {
  match v {
    JObject(fields) => {
      let allow_map : Map[String, Bool] = Map([])
      for k in allowed {
        allow_map[k] = true
      }
      for pair in fields {
        let (k, _) = pair
        if !allow_map.contains(k) {
          return Err(
            make_proto_err(
              UnknownField,
              "\{path}.\{k}",
              "one of allowed schema fields",
              k,
              "Unknown field '\{k}' is not permitted in PanelSaw Protocol v1.",
            ),
          )
        }
      }
      Ok(fields)
    }
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "JSON object",
          "non-object",
          "Expected JSON object.",
        ),
      )
  }
}

///|
/// Variant fields may be omitted or padded with null. A real value must
/// never disappear when a document is decoded and replayed.
fn inactive_field_error(
  fields : Array[(String, JsonVal)],
  keys : Array[String],
  variant : String,
  path : String,
) -> ProtocolError? {
  for key in keys {
    match obj_get(fields, key) {
      None | Some(JNull) => continue
      Some(_) =>
        return Some(
          make_proto_err(
            ValidationError,
            "\{path}.\{key}",
            "absent or null for \{variant}",
            "non-null",
            "Field '\{key}' does not apply to '\{variant}'.",
          ),
        )
    }
  }
  None
}

///|
fn req_field(
  fields : Array[(String, JsonVal)],
  key : String,
  path : String,
) -> Result[JsonVal, ProtocolError] {
  match obj_get(fields, key) {
    Some(v) => Ok(v)
    None =>
      Err(
        make_proto_err(
          MissingRequiredField,
          "\{path}.\{key}",
          "required field '\{key}'",
          "missing",
          "Missing required field '\{key}'.",
        ),
      )
  }
}

///|
fn decode_string(v : JsonVal, path : String) -> Result[String, ProtocolError] {
  match v {
    JString(s) => Ok(s)
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "JSON string",
          "non-string",
          "Expected JSON string.",
        ),
      )
  }
}

///|
fn decode_bool(v : JsonVal, path : String) -> Result[Bool, ProtocolError] {
  match v {
    JBool(b) => Ok(b)
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "JSON boolean",
          "non-boolean",
          "Expected JSON boolean.",
        ),
      )
  }
}

///|
fn decode_array(
  v : JsonVal,
  path : String,
) -> Result[Array[JsonVal], ProtocolError] {
  match v {
    JArray(xs) => Ok(xs)
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "JSON array",
          "non-array",
          "Expected JSON array.",
        ),
      )
  }
}

///|
fn decode_opt_string(
  fields : Array[(String, JsonVal)],
  key : String,
  path : String,
) -> Result[String?, ProtocolError] {
  match obj_get(fields, key) {
    None | Some(JNull) => Ok(None)
    Some(v) =>
      match decode_string(v, "\{path}.\{key}") {
        Ok(s) => Ok(Some(s))
        Err(e) => Err(e)
      }
  }
}

///|
fn decode_opt_i32(
  fields : Array[(String, JsonVal)],
  key : String,
  path : String,
) -> Result[Int32?, ProtocolError] {
  match obj_get(fields, key) {
    None | Some(JNull) => Ok(None)
    Some(v) =>
      match decode_i32(v, "\{path}.\{key}") {
        Ok(n) => Ok(Some(n))
        Err(e) => Err(e)
      }
  }
}

///|
/// Verify protocol header `schema_version == 1` and `kind == expected_kind`.
fn check_doc_header(
  fields : Array[(String, JsonVal)],
  expected_kind : String,
) -> Result[Unit, ProtocolError] {
  let ver_v = match req_field(fields, "schema_version", "$") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let ver = match decode_i32(ver_v, "$.schema_version") {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  if ver != SCHEMA_VERSION {
    return Err(
      make_proto_err(
        UnsupportedSchemaVersion,
        "$.schema_version",
        "\{SCHEMA_VERSION}",
        "\{ver}",
        "Unsupported PanelSaw JSON schema_version.",
      ),
    )
  }
  let kind_v = match req_field(fields, "kind", "$") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let kind = match decode_string(kind_v, "$.kind") {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  if kind != expected_kind {
    return Err(
      make_proto_err(
        InvalidDocumentKind,
        "$.kind",
        expected_kind,
        kind,
        "Document kind does not match expected type '\{expected_kind}'.",
      ),
    )
  }
  Ok(())
}

///|
/// Inspect the `kind` field of a JSON document after strict parsing & schema_version check.
pub fn inspect_document_kind(src : String) -> Result[String, ProtocolError] {
  let root = match parse_json_strict(src) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let fields = match root {
    JObject(fs) => fs
    _ =>
      return Err(
        make_proto_err(
          TypeMismatch,
          "$",
          "JSON object",
          "non-object",
          "Top-level PanelSaw document must be a JSON object.",
        ),
      )
  }
  let ver_v = match req_field(fields, "schema_version", "$") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let ver = match decode_i32(ver_v, "$.schema_version") {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  if ver != SCHEMA_VERSION {
    return Err(
      make_proto_err(
        UnsupportedSchemaVersion,
        "$.schema_version",
        "\{SCHEMA_VERSION}",
        "\{ver}",
        "Unsupported PanelSaw JSON schema_version.",
      ),
    )
  }
  let kind_v = match req_field(fields, "kind", "$") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  decode_string(kind_v, "$.kind")
}

///|
/// Encode a ProtocolError into a machine-readable JSON object.
pub fn encode_protocol_error(err : ProtocolError) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("protocol_error")),
    ("code", JString(@debug.to_string(err.code))),
    ("path", JString(err.path)),
    ("expected", JString(err.expected)),
    ("actual", JString(err.actual)),
    ("message", JString(err.message)),
  ])
}

///|
// --- Enum Encoders / Decoders ---

fn encode_cut_direction(d : @panelsaw.CutDirection) -> JsonVal {
  match d {
    Vertical => JString("vertical")
    Horizontal => JString("horizontal")
  }
}

///|
fn decode_cut_direction(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.CutDirection, ProtocolError] {
  match decode_string(v, path) {
    Ok("vertical") => Ok(Vertical)
    Ok("horizontal") => Ok(Horizontal)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "vertical | horizontal",
          other,
          "Invalid cut direction enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_plan_strategy(s : @panelsaw.PlanStrategy) -> JsonVal {
  match s {
    VerticalFirst => JString("vertical-first")
    HorizontalFirst => JString("horizontal-first")
  }
}

///|
fn decode_plan_strategy(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.PlanStrategy, ProtocolError] {
  match decode_string(v, path) {
    Ok("vertical-first") => Ok(VerticalFirst)
    Ok("horizontal-first") => Ok(HorizontalFirst)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "vertical-first | horizontal-first",
          other,
          "Invalid cut strategy enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_stock_strategy(s : @panelsaw.StockSelectionStrategy) -> JsonVal {
  match s {
    NewStockFirst => JString("new-first")
    RemnantFirst => JString("remnant-first")
    BestFit => JString("best-fit")
  }
}

///|
fn decode_stock_strategy(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.StockSelectionStrategy, ProtocolError] {
  match decode_string(v, path) {
    Ok("new-first") => Ok(NewStockFirst)
    Ok("remnant-first") => Ok(RemnantFirst)
    Ok("best-fit") => Ok(BestFit)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "new-first | remnant-first | best-fit",
          other,
          "Invalid stock strategy enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_plan_status(s : @panelsaw.PlanStatus) -> JsonVal {
  match s {
    Complete => JString("complete")
    Partial => JString("partial")
    InvalidInput => JString("invalid_input")
    NoPlanFound => JString("no_plan_found")
  }
}

///|
fn decode_plan_status(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.PlanStatus, ProtocolError] {
  match decode_string(v, path) {
    Ok("complete") => Ok(Complete)
    Ok("partial") => Ok(Partial)
    Ok("invalid_input") => Ok(InvalidInput)
    Ok("no_plan_found") => Ok(NoPlanFound)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "complete | partial | invalid_input | no_plan_found",
          other,
          "Invalid plan status enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_grain(g : @panelsaw.GrainDirection) -> JsonVal {
  match g {
    NoGrain => JString("none")
    HorizontalGrain => JString("horizontal")
    VerticalGrain => JString("vertical")
  }
}

///|
fn decode_grain(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.GrainDirection, ProtocolError] {
  match decode_string(v, path) {
    Ok("none") => Ok(NoGrain)
    Ok("horizontal") => Ok(HorizontalGrain)
    Ok("vertical") => Ok(VerticalGrain)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "none | horizontal | vertical",
          other,
          "Invalid grain direction enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_stock_kind(k : @panelsaw.StockKind) -> JsonVal {
  match k {
    NewBoard => JString("new_board")
    ReusableRemnant => JString("reusable_remnant")
  }
}

///|
fn decode_stock_kind(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.StockKind, ProtocolError] {
  match decode_string(v, path) {
    Ok("new_board") => Ok(NewBoard)
    Ok("reusable_remnant") => Ok(ReusableRemnant)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "new_board | reusable_remnant",
          other,
          "Invalid stock kind enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
fn encode_stock_status(s : @panelsaw.StockStatus) -> JsonVal {
  match s {
    Available => JString("available")
    Consumed => JString("consumed")
    Scrapped => JString("scrapped")
  }
}

///|
fn decode_stock_status(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.StockStatus, ProtocolError] {
  match decode_string(v, path) {
    Ok("available") => Ok(Available)
    Ok("consumed") => Ok(Consumed)
    Ok("scrapped") => Ok(Scrapped)
    Ok(other) =>
      Err(
        make_proto_err(
          InvalidEnumValue,
          path,
          "available | consumed | scrapped",
          other,
          "Invalid stock status enum value.",
        ),
      )
    Err(e) => Err(e)
  }
}

///|
// --- Core Phase 1 Struct Codecs ---

fn encode_board(b : @panelsaw.Board) -> JsonVal {
  JObject([("width", encode_i32(b.width)), ("height", encode_i32(b.height))])
}

///|
fn decode_board(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.Board, ProtocolError] {
  let fs = match expect_object_fields(v, ["width", "height"], path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let w = match
    req_field(fs, "width", path).bind(fn(x) { decode_i32(x, "\{path}.width") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let h = match
    req_field(fs, "height", path).bind(fn(x) { decode_i32(x, "\{path}.height") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  Ok({ width: w, height: h, })
}

///|
fn encode_rect(r : @panelsaw.Rect) -> JsonVal {
  JObject([
    ("x", encode_i32(r.x)),
    ("y", encode_i32(r.y)),
    ("width", encode_i32(r.width)),
    ("height", encode_i32(r.height)),
  ])
}

///|
fn decode_rect(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.Rect, ProtocolError] {
  let fs = match expect_object_fields(v, ["x", "y", "width", "height"], path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let x = match
    req_field(fs, "x", path).bind(fn(a) { decode_i32(a, "\{path}.x") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let y = match
    req_field(fs, "y", path).bind(fn(a) { decode_i32(a, "\{path}.y") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let w = match
    req_field(fs, "width", path).bind(fn(a) { decode_i32(a, "\{path}.width") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let h = match
    req_field(fs, "height", path).bind(fn(a) { decode_i32(a, "\{path}.height") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  Ok({ x, y, width: w, height: h, })
}

///|
fn encode_part(p : @panelsaw.Part) -> JsonVal {
  JObject([
    ("id", JString(p.id)),
    ("width", encode_i32(p.width)),
    ("height", encode_i32(p.height)),
    ("allow_rotate", JBool(p.allow_rotate)),
  ])
}

///|
fn decode_part(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.Part, ProtocolError] {
  let fs = match
    expect_object_fields(v, ["id", "width", "height", "allow_rotate"], path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let id = match
    req_field(fs, "id", path).bind(fn(a) { decode_string(a, "\{path}.id") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let w = match
    req_field(fs, "width", path).bind(fn(a) { decode_i32(a, "\{path}.width") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let h = match
    req_field(fs, "height", path).bind(fn(a) { decode_i32(a, "\{path}.height") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let rot = match obj_get(fs, "allow_rotate") {
    None => false
    Some(rv) =>
      match decode_bool(rv, "\{path}.allow_rotate") {
        Ok(b) => b
        Err(e) => return Err(e)
      }
  }
  Ok({ id, width: w, height: h, allow_rotate: rot, })
}

///|
fn encode_rules(r : @panelsaw.CutRules) -> JsonVal {
  JObject([
    ("kerf", encode_i32(r.kerf)),
    ("trim_left", encode_i32(r.trim_left)),
    ("trim_right", encode_i32(r.trim_right)),
    ("trim_top", encode_i32(r.trim_top)),
    ("trim_bottom", encode_i32(r.trim_bottom)),
    ("max_stages", encode_i32(r.max_stages)),
  ])
}

///|
fn decode_rules(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.CutRules, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "kerf", "trim_left", "trim_right", "trim_top", "trim_bottom", "max_stages",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let kerf = match
    req_field(fs, "kerf", path).bind(fn(a) { decode_i32(a, "\{path}.kerf") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let tl = match obj_get(fs, "trim_left") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.trim_left") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let tr = match obj_get(fs, "trim_right") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.trim_right") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let tt = match obj_get(fs, "trim_top") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.trim_top") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let tb = match obj_get(fs, "trim_bottom") {
    None => 0
    Some(x) =>
      match decode_i32(x, "\{path}.trim_bottom") {
        Ok(n) => n
        Err(e) => return Err(e)
      }
  }
  let ms = match
    req_field(fs, "max_stages", path).bind(fn(a) {
      decode_i32(a, "\{path}.max_stages")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  Ok({
    kerf,
    trim_left: tl,
    trim_right: tr,
    trim_top: tt,
    trim_bottom: tb,
    max_stages: ms,
  })
}

///|
fn encode_cut(c : @panelsaw.Cut) -> JsonVal {
  JObject([
    ("step", encode_i32(c.step)),
    ("parent_id", encode_i32(c.parent_id)),
    ("direction", encode_cut_direction(c.direction)),
    ("position", encode_i32(c.position)),
    ("kerf", encode_i32(c.kerf)),
    ("first_child_id", encode_i32(c.first_child_id)),
    ("second_child_id", encode_i32(c.second_child_id)),
    ("stage", encode_i32(c.stage)),
  ])
}

///|
fn decode_cut(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.Cut, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "step", "parent_id", "direction", "position", "kerf", "first_child_id", "second_child_id",
        "stage",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let step = match
    req_field(fs, "step", path).bind(fn(a) { decode_i32(a, "\{path}.step") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let parent_id = match
    req_field(fs, "parent_id", path).bind(fn(a) {
      decode_i32(a, "\{path}.parent_id")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let direction = match
    req_field(fs, "direction", path).bind(fn(a) {
      decode_cut_direction(a, "\{path}.direction")
    }) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  let position = match
    req_field(fs, "position", path).bind(fn(a) {
      decode_i32(a, "\{path}.position")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let kerf = match
    req_field(fs, "kerf", path).bind(fn(a) { decode_i32(a, "\{path}.kerf") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let c1 = match
    req_field(fs, "first_child_id", path).bind(fn(a) {
      decode_i32(a, "\{path}.first_child_id")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let c2 = match
    req_field(fs, "second_child_id", path).bind(fn(a) {
      decode_i32(a, "\{path}.second_child_id")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let stage = match
    req_field(fs, "stage", path).bind(fn(a) { decode_i32(a, "\{path}.stage") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  Ok({
    step,
    parent_id,
    direction,
    position,
    kerf,
    first_child_id: c1,
    second_child_id: c2,
    stage,
  })
}

///|
fn encode_cut_node(n : @panelsaw.CutNode) -> JsonVal {
  let (kind_str, cut_step, part_id, rotated) = match n.kind {
    Internal(s) => ("internal", encode_i32(s), JNull, JNull)
    FinishedPart(pid, rot) => ("finished_part", JNull, JString(pid), JBool(rot))
    Remnant => ("remnant", JNull, JNull, JNull)
  }
  JObject([
    ("id", encode_i32(n.id)),
    (
      "parent_id",
      match n.parent_id {
        Some(p) => encode_i32(p)
        None => JNull
      },
    ),
    ("rect", encode_rect(n.rect)),
    ("kind", JString(kind_str)),
    ("cut_step", cut_step),
    ("part_id", part_id),
    ("rotated", rotated),
    (
      "left_child_id",
      match n.left_child_id {
        Some(c) => encode_i32(c)
        None => JNull
      },
    ),
    (
      "right_child_id",
      match n.right_child_id {
        Some(c) => encode_i32(c)
        None => JNull
      },
    ),
  ])
}

///|
fn decode_cut_node(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.CutNode, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "id", "parent_id", "rect", "kind", "cut_step", "part_id", "rotated", "left_child_id",
        "right_child_id",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let id = match
    req_field(fs, "id", path).bind(fn(a) { decode_i32(a, "\{path}.id") }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let parent_id = match decode_opt_i32(fs, "parent_id", path) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let rect = match
    req_field(fs, "rect", path).bind(fn(a) { decode_rect(a, "\{path}.rect") }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let kind_str = match
    req_field(fs, "kind", path).bind(fn(a) { decode_string(a, "\{path}.kind") }) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let kind : @panelsaw.CutNodeKind = match kind_str {
    "internal" => {
      let s = match
        req_field(fs, "cut_step", path).bind(fn(a) {
          decode_i32(a, "\{path}.cut_step")
        }) {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      Internal(s)
    }
    "finished_part" => {
      let pid = match
        req_field(fs, "part_id", path).bind(fn(a) {
          decode_string(a, "\{path}.part_id")
        }) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let rot = match
        req_field(fs, "rotated", path).bind(fn(a) {
          decode_bool(a, "\{path}.rotated")
        }) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      FinishedPart(pid, rot)
    }
    "remnant" => Remnant
    other =>
      return Err(
        make_proto_err(
          InvalidEnumValue,
          "\{path}.kind",
          "internal | finished_part | remnant",
          other,
          "Invalid CutNode kind.",
        ),
      )
  }
  let inactive = match kind {
    Internal(_) => ["part_id", "rotated"]
    FinishedPart(_, _) => ["cut_step"]
    Remnant => ["cut_step", "part_id", "rotated"]
  }
  if inactive_field_error(fs, inactive, kind_str, path) is Some(e) {
    return Err(e)
  }
  let lc = match decode_opt_i32(fs, "left_child_id", path) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  let rc = match decode_opt_i32(fs, "right_child_id", path) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  Ok({ id, parent_id, rect, kind, left_child_id: lc, right_child_id: rc, })
}

///|
fn encode_cut_tree(t : @panelsaw.CutTree) -> JsonVal {
  JObject([
    ("root_id", encode_i32(t.root_id)),
    ("nodes", JArray(t.nodes.map(encode_cut_node))),
  ])
}

///|
fn decode_cut_tree(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.CutTree, ProtocolError] {
  let fs = match expect_object_fields(v, ["root_id", "nodes"], path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let root_id = match
    req_field(fs, "root_id", path).bind(fn(a) {
      decode_i32(a, "\{path}.root_id")
    }) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let arr = match
    req_field(fs, "nodes", path).bind(fn(a) { decode_array(a, "\{path}.nodes") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let nodes : Array[@panelsaw.CutNode] = []
  for i = 0; i < arr.length(); i = i + 1 {
    match decode_cut_node(arr[i], "\{path}.nodes[\{i}]") {
      Ok(n) => nodes.push(n)
      Err(e) => return Err(e)
    }
  }
  Ok({ root_id, nodes, })
}

///|
fn encode_plan_stats(s : @panelsaw.PlanStats) -> JsonVal {
  JObject([
    ("board_area", encode_i64_string(s.board_area)),
    ("usable_area", encode_i64_string(s.usable_area)),
    ("trim_loss", encode_i64_string(s.trim_loss)),
    ("parts_area", encode_i64_string(s.parts_area)),
    ("kerf_loss", encode_i64_string(s.kerf_loss)),
    ("remnant_area", encode_i64_string(s.remnant_area)),
    ("cut_count", encode_i32(s.cut_count)),
    ("stages_used", encode_i32(s.stages_used)),
    ("placed_part_count", encode_i32(s.placed_part_count)),
    ("remnant_count", encode_i32(s.remnant_count)),
  ])
}

///|
fn decode_plan_stats(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.PlanStats, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "board_area", "usable_area", "trim_loss", "parts_area", "kerf_loss", "remnant_area",
        "cut_count", "stages_used", "placed_part_count", "remnant_count",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let ba = match
    req_field(fs, "board_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.board_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let ua = match
    req_field(fs, "usable_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.usable_area")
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
  let pa = match
    req_field(fs, "parts_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.parts_area")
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
  let ra = match
    req_field(fs, "remnant_area", path).bind(fn(a) {
      decode_i64_exact(a, "\{path}.remnant_area")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let cc = match
    req_field(fs, "cut_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.cut_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let su = match
    req_field(fs, "stages_used", path).bind(fn(a) {
      decode_i32(a, "\{path}.stages_used")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let pc = match
    req_field(fs, "placed_part_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.placed_part_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let rc = match
    req_field(fs, "remnant_count", path).bind(fn(a) {
      decode_i32(a, "\{path}.remnant_count")
    }) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  Ok({
    board_area: ba,
    usable_area: ua,
    trim_loss: tl,
    parts_area: pa,
    kerf_loss: kl,
    remnant_area: ra,
    cut_count: cc,
    stages_used: su,
    placed_part_count: pc,
    remnant_count: rc,
  })
}

///|
fn encode_validation_issue(iss : @panelsaw.ValidationIssue) -> JsonVal {
  JObject([
    ("code", JString(@debug.to_string(iss.code))),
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
    (
      "parent_id",
      match iss.parent_id {
        Some(n) => encode_i32(n)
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
    ("expected", JString(iss.expected)),
    ("actual", JString(iss.actual)),
    ("message", JString(iss.message)),
  ])
}

///|
pub fn encode_validation_result(res : @panelsaw.ValidationResult) -> JsonVal {
  JObject([
    ("is_valid", JBool(res.is_valid)),
    ("area_balance_error", encode_i64_string(res.area_balance_error)),
    ("issues", JArray(res.issues.map(encode_validation_issue))),
    (
      "recomputed_stats",
      match res.recomputed_stats {
        Some(st) => encode_plan_stats(st)
        None => JNull
      },
    ),
  ])
}

///|
fn encode_cut_plan_body(p : @panelsaw.CutPlan) -> JsonVal {
  JObject([
    ("board", encode_board(p.board)),
    ("rules", encode_rules(p.rules)),
    ("strategy", encode_plan_strategy(p.strategy)),
    ("status", encode_plan_status(p.status)),
    ("cuts", JArray(p.cuts.map(encode_cut))),
    ("tree", encode_cut_tree(p.tree)),
    ("unplaced_part_ids", JArray(p.unplaced_part_ids.map(fn(s) { JString(s) }))),
    ("stats", encode_plan_stats(p.stats)),
  ])
}

///|
fn decode_cut_plan_body(
  v : JsonVal,
  path : String,
) -> Result[@panelsaw.CutPlan, ProtocolError] {
  let fs = match
    expect_object_fields(
      v,
      [
        "board", "rules", "strategy", "status", "cuts", "tree", "unplaced_part_ids",
        "stats",
      ],
      path,
    ) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let board = match
    req_field(fs, "board", path).bind(fn(a) { decode_board(a, "\{path}.board") }) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  let rules = match
    req_field(fs, "rules", path).bind(fn(a) { decode_rules(a, "\{path}.rules") }) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  let strategy = match
    req_field(fs, "strategy", path).bind(fn(a) {
      decode_plan_strategy(a, "\{path}.strategy")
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
  let cuts_arr = match
    req_field(fs, "cuts", path).bind(fn(a) { decode_array(a, "\{path}.cuts") }) {
    Ok(xs) => xs
    Err(e) => return Err(e)
  }
  let cuts : Array[@panelsaw.Cut] = []
  for i = 0; i < cuts_arr.length(); i = i + 1 {
    match decode_cut(cuts_arr[i], "\{path}.cuts[\{i}]") {
      Ok(c) => cuts.push(c)
      Err(e) => return Err(e)
    }
  }
  let tree = match
    req_field(fs, "tree", path).bind(fn(a) {
      decode_cut_tree(a, "\{path}.tree")
    }) {
    Ok(t) => t
    Err(e) => return Err(e)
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
  let stats = match
    req_field(fs, "stats", path).bind(fn(a) {
      decode_plan_stats(a, "\{path}.stats")
    }) {
    Ok(st) => st
    Err(e) => return Err(e)
  }
  Ok({
    board,
    rules,
    strategy,
    status,
    cuts,
    tree,
    unplaced_part_ids: unplaced,
    stats,
    input_issues: [],
  })
}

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

///|
fn make_ext_issue(
  code : @panelsaw.BatchValidationCode,
  batch_id : String?,
  stock_id : String?,
  expected : String,
  actual : String,
  message : String,
) -> @panelsaw.BatchValidationIssue {
  {
    code,
    batch_id,
    stock_id,
    board_id: None,
    part_id: None,
    step: None,
    node_id: None,
    expected,
    actual,
    message,
  }
}

///|
/// Independently validate a cross-batch ledger against an external authoritative
/// `CrossBatchOrderDoc`. Never invokes the planner.
/// Verifies initial inventory, batch count/order/IDs, added new boards, parts,
/// rotation flags, material/thickness/grain, cut rules, recovery rules, and
/// remnant retrim rules, then replays the ledger against the external order via
/// `@panelsaw.validate_multi_batch_sequence`.
pub fn validate_ledger_against_order(
  order_doc : CrossBatchOrderDoc,
  ledger_init : @panelsaw.Inventory,
  ledger_batches : Array[@panelsaw.BatchRecord],
) -> @panelsaw.BatchValidationResult {
  let issues : Array[@panelsaw.BatchValidationIssue] = []

  // 1. Verify initial inventory matches external authoritative order
  if order_doc.initial_inventory.items.length() != ledger_init.items.length() {
    issues.push(
      make_ext_issue(
        StockStateMismatch,
        None,
        None,
        "initial_inventory count = \{order_doc.initial_inventory.items.length()}",
        "ledger initial_inventory count = \{ledger_init.items.length()}",
        "Ledger initial inventory count does not match external order.",
      ),
    )
  } else {
    for i = 0; i < order_doc.initial_inventory.items.length(); i = i + 1 {
      let exp = order_doc.initial_inventory.items[i]
      let act = ledger_init.items[i]
      if exp != act {
        issues.push(
          make_ext_issue(
            StockStateMismatch,
            None,
            Some(exp.id),
            "stock[\{i}] id=\{exp.id} \{exp.width}x\{exp.height} \{exp.material} \{exp.thickness}mm",
            "stock[\{i}] id=\{act.id} \{act.width}x\{act.height} \{act.material} \{act.thickness}mm",
            "Ledger initial inventory item does not match external authoritative order.",
          ),
        )
      }
    }
  }

  // 2. Verify batch count, sequence order, batch IDs, added boards, rules, recovery, parts
  if order_doc.batches.length() != ledger_batches.length() {
    issues.push(
      make_ext_issue(
        InvalidBatchInput,
        None,
        None,
        "batch count = \{order_doc.batches.length()}",
        "ledger batch count = \{ledger_batches.length()}",
        "Ledger batch count does not match external authoritative order.",
      ),
    )
  }
  let pair_len = if order_doc.batches.length() < ledger_batches.length() {
    order_doc.batches.length()
  } else {
    ledger_batches.length()
  }
  let auth_recs : Array[@panelsaw.BatchRecord] = []
  for i = 0; i < pair_len; i = i + 1 {
    let eb = order_doc.batches[i]
    let lb = ledger_batches[i]
    let bid = eb.order.batch_id
    if eb.order.batch_id != lb.order.batch_id {
      issues.push(
        make_ext_issue(
          InvalidBatchInput,
          Some(bid),
          None,
          "batch[\{i}] id = \{eb.order.batch_id}",
          "ledger batch[\{i}] id = \{lb.order.batch_id}",
          "Ledger batch ID or sequence order does not match external order.",
        ),
      )
    }
    if eb.added_new_boards != lb.added_new_boards {
      issues.push(
        make_ext_issue(
          StockStateMismatch,
          Some(bid),
          None,
          "added_new_boards count = \{eb.added_new_boards.length()}",
          "ledger added_new_boards count = \{lb.added_new_boards.length()}",
          "Ledger added_new_boards does not match external order.",
        ),
      )
    }
    if eb.order.rules != lb.order.rules {
      issues.push(
        make_ext_issue(
          EffectiveRulesMismatch,
          Some(bid),
          None,
          "kerf=\{eb.order.rules.kerf} trim=(\{eb.order.rules.trim_left},\{eb.order.rules.trim_right},\{eb.order.rules.trim_top},\{eb.order.rules.trim_bottom}) max_stages=\{eb.order.rules.max_stages}",
          "kerf=\{lb.order.rules.kerf} trim=(\{lb.order.rules.trim_left},\{lb.order.rules.trim_right},\{lb.order.rules.trim_top},\{lb.order.rules.trim_bottom}) max_stages=\{lb.order.rules.max_stages}",
          "Ledger cut rules do not match external order.",
        ),
      )
    }
    if eb.order.remnant_trim != lb.order.remnant_trim {
      issues.push(
        make_ext_issue(
          EffectiveRulesMismatch,
          Some(bid),
          None,
          "external remnant_trim",
          "ledger remnant_trim mismatch",
          "Ledger remnant_trim policy does not match external order.",
        ),
      )
    }
    if eb.order.recovery != lb.order.recovery {
      issues.push(
        make_ext_issue(
          InvalidRecoveryRules,
          Some(bid),
          None,
          "min_w=\{eb.order.recovery.min_width} min_h=\{eb.order.recovery.min_height} min_area=\{eb.order.recovery.min_area} swap=\{eb.order.recovery.allow_swap_dimensions}",
          "min_w=\{lb.order.recovery.min_width} min_h=\{lb.order.recovery.min_height} min_area=\{lb.order.recovery.min_area} swap=\{lb.order.recovery.allow_swap_dimensions}",
          "Ledger recovery rules do not match external order.",
        ),
      )
    }
    if eb.order.parts != lb.order.parts {
      issues.push(
        make_ext_issue(
          InvalidBatchInput,
          Some(bid),
          None,
          "external parts count=\{eb.order.parts.length()}",
          "ledger parts count=\{lb.order.parts.length()} (mismatch in id/size/rotation/material/thickness/grain)",
          "Ledger batch parts do not match external authoritative order.",
        ),
      )
    }
    // Always replay using the external authoritative order and added_new_boards
    auth_recs.push({
      added_new_boards: eb.added_new_boards,
      order: eb.order,
      plan: lb.plan,
      closing_inventory: lb.closing_inventory,
    })
  }

  // 3. Independent replay against external authoritative initial_inventory & orders
  let replay_res = @panelsaw.validate_multi_batch_sequence(
    order_doc.initial_inventory,
    auth_recs,
  )
  for iss in replay_res.issues {
    issues.push(iss)
  }
  {
    is_valid: issues.length() == 0 && replay_res.is_valid,
    issues,
    recomputed_stats: if issues.length() == 0 {
      replay_res.recomputed_stats
    } else {
      None
    },
    area_balance_error: replay_res.area_balance_error,
  }
}

///|
/// Per-batch summary inside a cross-batch strategy comparison entry.
pub(all) struct CrossBatchStepMetric {
  batch_id : String
  status : @panelsaw.PlanStatus
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  delivered_parts_area : Int64
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  recovered_remnant_area : Int64
  total_cuts : Int32
  single_batch_utilization_bps : Int64?
}

///|
/// Cumulative cross-batch strategy comparison row.
pub(all) struct CrossBatchStrategyRow {
  rank : Int32
  strategy_id : String
  stock_strategy : @panelsaw.StockSelectionStrategy
  cut_strategy : @panelsaw.PlanStrategy
  delivered_part_count : Int32
  unplaced_part_count : Int32
  consumed_new_board_count : Int32
  consumed_new_board_area : Int64
  delivered_parts_area : Int64
  consumed_remnant_count : Int32
  consumed_remnant_area : Int64
  processed_material_area : Int64
  external_input_material_area : Int64
  cross_batch_utilization_bps : Int64?
  kerf_loss : Int64
  trim_loss : Int64
  scrap_area : Int64
  total_cuts : Int32
  is_valid : Bool
  area_balance_error : Int64
  planned_batch_count : Int32
  executed_batch_count : Int32
  aborted : Bool
  failed_batch_id : String?
  skipped_batch_ids : Array[String]
  abort_reason : String?
  batches : Array[CrossBatchStepMetric]
}

///|
/// Full cross-batch multi-strategy comparison result.
pub(all) struct CrossBatchComparisonResult {
  batch_count : Int32
  best_strategy_id : String?
  rows : Array[CrossBatchStrategyRow]
}

///|
fn strategy_label(
  ss : @panelsaw.StockSelectionStrategy,
  cs : @panelsaw.PlanStrategy,
) -> String {
  let s_str = match ss {
    NewStockFirst => "NewStockFirst"
    RemnantFirst => "RemnantFirst"
    BestFit => "BestFit"
  }
  let c_str = match cs {
    VerticalFirst => "VerticalFirst"
    HorizontalFirst => "HorizontalFirst"
  }
  "\{s_str}+\{c_str}"
}

///|
/// A valid cumulative area may fit while its product with 10,000 does not.
/// Keep the checked arithmetic API unchanged and compute such report ratios
/// by comparing delivered against ceil(candidate * total / 10,000).
fn report_utilization_bps(delivered : Int64, total : Int64) -> Int64? {
  if total <= 0L ||
    delivered < 0L ||
    delivered > total ||
    total > @panelsaw.MAX_SAFE_AREA {
    return None
  }
  if @panelsaw.checked_util_bps(delivered, total) is Some(bps) {
    return Some(bps)
  }
  let scale = 10_000L
  let quotient = total / scale
  let remainder = total % scale
  let mut low = 0L
  let mut high = scale
  while low < high {
    let mid = (low + high + 1L) / 2L
    // The whole threshold is at most total. The remainder product is below 10^8.
    let threshold = mid * quotient + (mid * remainder + scale - 1L) / scale
    if delivered >= threshold {
      low = mid
    } else {
      high = mid - 1L
    }
  }
  Some(low)
}

///|
/// Independently run NewStockFirst, RemnantFirst, and BestFit on identical
/// clones of `doc.initial_inventory` across the full multi-batch sequence.
/// Intermediate recycled remnants are NEVER double-counted in
/// `external_input_material_area` when computing `cross_batch_utilization`.
pub fn compare_cross_batch_strategies(
  doc : CrossBatchOrderDoc,
  cut_strategy : @panelsaw.PlanStrategy,
) -> CrossBatchComparisonResult {
  let reserved_future_ids : Array[String] = []
  for b in doc.batches {
    for stock in b.added_new_boards {
      reserved_future_ids.push(stock.id)
    }
  }
  let seen_batches : Map[String, Bool] = Map([])
  for b in doc.batches {
    if seen_batches.contains(b.order.batch_id) {
      return {
        batch_count: doc.batches.length(),
        best_strategy_id: None,
        rows: [],
      }
    }
    seen_batches[b.order.batch_id] = true
  }
  let stock_strategies : Array[@panelsaw.StockSelectionStrategy] = [
    NewStockFirst,
    RemnantFirst,
    BestFit,
  ]

  let unsorted : Array[CrossBatchStrategyRow] = []
  let scores : Array[@panelsaw.BusinessScore] = []

  for ss in stock_strategies {
    // Strictly isolated clone for each strategy
    let working = doc.initial_inventory.clone()
    let recs : Array[@panelsaw.BatchRecord] = []
    let step_metrics : Array[CrossBatchStepMetric] = []

    let mut tot_delivered_cnt = 0
    let mut tot_unplaced_cnt = 0
    let mut tot_new_cnt = 0
    let mut tot_new_area = 0L
    let mut tot_rem_cnt = 0
    let mut tot_rem_area = 0L
    let mut tot_parts_area = 0L
    let mut tot_kerf = 0L
    let mut tot_trim = 0L
    let mut tot_scrap = 0L
    let mut tot_cuts = 0
    let mut ext_input_area = 0L
    // New boards are counted on consumption. Only remnants present at
    // the start of this window can contribute additional external area.
    let opening_remnants : Map[String, Int64] = Map([])
    for item in doc.initial_inventory.items {
      if item.kind == ReusableRemnant && item.status == Available {
        opening_remnants[item.id] = @panelsaw.stock_area(item)
      }
    }
    let mut aborted = false
    let mut failed_batch_id : String? = None
    let skipped_batch_ids : Array[String] = []
    let mut abort_reason : String? = None

    for b_idx = 0; b_idx < doc.batches.length(); b_idx = b_idx + 1 {
      let b = doc.batches[b_idx]
      let (plan, closing) = @panelsaw.plan_batch_with_additions(
        working,
        b.added_new_boards,
        b.order,
        ss,
        cut_strategy,
        reserved_future_ids~,
      )
      let st = plan.stats
      tot_delivered_cnt = tot_delivered_cnt + st.delivered_part_count
      tot_unplaced_cnt = tot_unplaced_cnt + st.unplaced_part_count
      tot_new_cnt = tot_new_cnt + st.consumed_new_board_count
      tot_new_area = tot_new_area + st.consumed_new_board_area
      tot_rem_cnt = tot_rem_cnt + st.consumed_remnant_count
      tot_rem_area = tot_rem_area + st.consumed_remnant_area
      tot_parts_area = tot_parts_area + st.delivered_parts_area
      tot_kerf = tot_kerf + st.kerf_loss
      tot_trim = tot_trim + st.trim_loss
      tot_scrap = tot_scrap + st.scrap_area
      tot_cuts = tot_cuts + st.total_cuts

      let batch_proc = st.consumed_new_board_area + st.consumed_remnant_area
      step_metrics.push({
        batch_id: b.order.batch_id,
        status: plan.status,
        delivered_part_count: st.delivered_part_count,
        unplaced_part_count: st.unplaced_part_count,
        consumed_new_board_count: st.consumed_new_board_count,
        consumed_new_board_area: st.consumed_new_board_area,
        consumed_remnant_count: st.consumed_remnant_count,
        consumed_remnant_area: st.consumed_remnant_area,
        delivered_parts_area: st.delivered_parts_area,
        kerf_loss: st.kerf_loss,
        trim_loss: st.trim_loss,
        scrap_area: st.scrap_area,
        recovered_remnant_area: st.recovered_remnant_area,
        total_cuts: st.total_cuts,
        single_batch_utilization_bps: report_utilization_bps(
          st.delivered_parts_area,
          batch_proc,
        ),
      })

      let commit_res = working.commit_batch(
        b.added_new_boards,
        b.order,
        plan,
        closing,
      )
      if commit_res.is_valid {
        ext_input_area = ext_input_area + st.consumed_new_board_area
        for asgn in plan.assignments {
          if opening_remnants.get(asgn.stock_id) is Some(area) {
            ext_input_area = ext_input_area + area
            opening_remnants.remove(asgn.stock_id)
          }
        }
      }
      recs.push({
        added_new_boards: b.added_new_boards,
        order: b.order,
        plan,
        closing_inventory: closing,
      })
      if !commit_res.is_valid ||
        plan.status == NoPlanFound ||
        plan.status == InvalidInput {
        aborted = true
        failed_batch_id = Some(b.order.batch_id)
        abort_reason = Some(
          if plan.status == InvalidInput {
            match plan.input_issues.get(0) {
              Some(issue) if issue.code == HistoryCapacityUnresolved =>
                "HistoryCapacityUnresolved: batch \{b.order.batch_id} needs more stock lineage to verify capacity within the search budget. Infeasibility is unproven."
              Some(issue) if issue.code == ParentChildrenAreaExceeded =>
                "ParentChildrenAreaExceeded: batch \{b.order.batch_id} has a proven inventory capacity conflict."
              Some(issue) if issue.code == RemnantExceedsParent =>
                "RemnantExceedsParent: batch \{b.order.batch_id} violates parent stock dimensions."
              _ => "Batch \{b.order.batch_id} has invalid input."
            }
          } else if plan.status == NoPlanFound {
            "Batch \{b.order.batch_id} found no feasible cutting plan for current stock; remaining batches skipped."
          } else {
            "Batch \{b.order.batch_id} failed independent validation commit; remaining batches skipped."
          },
        )
        for rem_idx = b_idx + 1
            rem_idx < doc.batches.length()
            rem_idx = rem_idx + 1 {
          skipped_batch_ids.push(doc.batches[rem_idx].order.batch_id)
        }
        break
      }
    }

    let seq_val = @panelsaw.validate_multi_batch_sequence(
      doc.initial_inventory,
      recs,
    )
    let sid = strategy_label(ss, cut_strategy)
    let proc_area = tot_new_area + tot_rem_area
    unsorted.push({
      rank: 0,
      strategy_id: sid,
      stock_strategy: ss,
      cut_strategy,
      delivered_part_count: tot_delivered_cnt,
      unplaced_part_count: tot_unplaced_cnt,
      consumed_new_board_count: tot_new_cnt,
      consumed_new_board_area: tot_new_area,
      delivered_parts_area: tot_parts_area,
      consumed_remnant_count: tot_rem_cnt,
      consumed_remnant_area: tot_rem_area,
      processed_material_area: proc_area,
      external_input_material_area: ext_input_area,
      cross_batch_utilization_bps: report_utilization_bps(
        tot_parts_area, ext_input_area,
      ),
      kerf_loss: tot_kerf,
      trim_loss: tot_trim,
      scrap_area: tot_scrap,
      total_cuts: tot_cuts,
      is_valid: seq_val.is_valid,
      area_balance_error: seq_val.area_balance_error,
      planned_batch_count: doc.batches.length(),
      executed_batch_count: step_metrics.length(),
      aborted,
      failed_batch_id,
      skipped_batch_ids,
      abort_reason,
      batches: step_metrics,
    })
    scores.push({
      delivered_part_count: tot_delivered_cnt,
      consumed_new_board_area: tot_new_area,
      scrap_area: tot_scrap,
      kerf_loss: tot_kerf,
      total_cuts: tot_cuts,
    })
  }

  // Deterministic ranking using accepted BusinessScore + valid-first + strategy_id tie-break
  let order : Array[Int32] = []
  for i = 0; i < unsorted.length(); i = i + 1 {
    order.push(i)
  }
  for i = 0; i < order.length(); i = i + 1 {
    let mut best = i
    for j = i + 1; j < order.length(); j = j + 1 {
      let a = order[best]
      let b = order[j]
      let ra = unsorted[a]
      let rb = unsorted[b]
      let better = if rb.is_valid && !ra.is_valid {
        true
      } else if !rb.is_valid && ra.is_valid {
        false
      } else {
        let cmp_s = @panelsaw.compare_business_scores(scores[b], scores[a])
        if cmp_s < 0 {
          true
        } else if cmp_s > 0 {
          false
        } else {
          rb.strategy_id < ra.strategy_id
        }
      }
      if better {
        best = j
      }
    }
    if best != i {
      let tmp = order[i]
      order[i] = order[best]
      order[best] = tmp
    }
  }

  let ranked : Array[CrossBatchStrategyRow] = []
  for r = 0; r < order.length(); r = r + 1 {
    let row = unsorted[order[r]]
    ranked.push({ ..row, rank: r + 1, })
  }
  let best_id : String? = if ranked.length() > 0 &&
    ranked[0].is_valid &&
    !ranked[0].aborted &&
    ranked[0].delivered_part_count > 0 {
    Some(ranked[0].strategy_id)
  } else {
    None
  }
  {
    batch_count: doc.batches.length(),
    best_strategy_id: best_id,
    rows: ranked,
  }
}

///|
/// Encode a CrossBatchComparisonResult (`kind = "cross_batch_strategy_comparison"`).
pub fn encode_cross_batch_strategy_comparison(
  cmp : CrossBatchComparisonResult,
) -> JsonVal {
  let rows_json = cmp.rows.map(fn(r) {
    let b_json = r.batches.map(fn(bm) {
      JObject([
        ("batch_id", JString(bm.batch_id)),
        ("status", encode_plan_status(bm.status)),
        ("delivered_part_count", encode_i32(bm.delivered_part_count)),
        ("unplaced_part_count", encode_i32(bm.unplaced_part_count)),
        ("consumed_new_board_count", encode_i32(bm.consumed_new_board_count)),
        (
          "consumed_new_board_area",
          encode_i64_string(bm.consumed_new_board_area),
        ),
        ("consumed_remnant_count", encode_i32(bm.consumed_remnant_count)),
        ("consumed_remnant_area", encode_i64_string(bm.consumed_remnant_area)),
        ("delivered_parts_area", encode_i64_string(bm.delivered_parts_area)),
        ("kerf_loss", encode_i64_string(bm.kerf_loss)),
        ("trim_loss", encode_i64_string(bm.trim_loss)),
        ("scrap_area", encode_i64_string(bm.scrap_area)),
        ("recovered_remnant_area", encode_i64_string(bm.recovered_remnant_area)),
        ("total_cuts", encode_i32(bm.total_cuts)),
        (
          "single_batch_utilization",
          encode_opt_ratio_bps(bm.single_batch_utilization_bps),
        ),
      ])
    })
    JObject([
      ("rank", encode_i32(r.rank)),
      ("strategy_id", JString(r.strategy_id)),
      ("stock_strategy", encode_stock_strategy(r.stock_strategy)),
      ("cut_strategy", encode_plan_strategy(r.cut_strategy)),
      ("delivered_part_count", encode_i32(r.delivered_part_count)),
      ("unplaced_part_count", encode_i32(r.unplaced_part_count)),
      ("consumed_new_board_count", encode_i32(r.consumed_new_board_count)),
      ("consumed_new_board_area", encode_i64_string(r.consumed_new_board_area)),
      ("delivered_parts_area", encode_i64_string(r.delivered_parts_area)),
      ("consumed_remnant_count", encode_i32(r.consumed_remnant_count)),
      ("consumed_remnant_area", encode_i64_string(r.consumed_remnant_area)),
      ("processed_material_area", encode_i64_string(r.processed_material_area)),
      (
        "external_input_material_area",
        encode_i64_string(r.external_input_material_area),
      ),
      (
        "cross_batch_utilization",
        encode_opt_ratio_bps(r.cross_batch_utilization_bps),
      ),
      ("kerf_loss", encode_i64_string(r.kerf_loss)),
      ("trim_loss", encode_i64_string(r.trim_loss)),
      ("scrap_area", encode_i64_string(r.scrap_area)),
      ("total_cuts", encode_i32(r.total_cuts)),
      ("is_valid", JBool(r.is_valid)),
      ("area_balance_error", encode_i64_string(r.area_balance_error)),
      ("planned_batch_count", encode_i32(r.planned_batch_count)),
      ("executed_batch_count", encode_i32(r.executed_batch_count)),
      ("aborted", JBool(r.aborted)),
      (
        "failed_batch_id",
        match r.failed_batch_id {
          Some(s) => JString(s)
          None => JNull
        },
      ),
      (
        "skipped_batch_ids",
        JArray(r.skipped_batch_ids.map(fn(s) { JString(s) })),
      ),
      (
        "abort_reason",
        match r.abort_reason {
          Some(s) => JString(s)
          None => JNull
        },
      ),
      ("batches", JArray(b_json)),
    ])
  })
  let best_id : JsonVal = match cmp.best_strategy_id {
    Some(s) => JString(s)
    None => JNull
  }
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cross_batch_strategy_comparison")),
    ("batch_count", encode_i32(cmp.batch_count)),
    ("best_strategy_id", best_id),
    (
      "ranking_rule",
      JString(
        "valid-first (sequence), BusinessScore(delivered desc, new_board_area asc, scrap asc, kerf asc, cuts asc), strategy_id asc (MoonBit string order)",
      ),
    ),
    ("strategies", JArray(rows_json)),
  ])
}

///|
/// Format basis points [0..10000] as a clean decimal ratio string (e.g. 7523 -> "0.7523")
/// or JNull when None (denominator == 0).
fn encode_opt_ratio_bps(bps : Int64?) -> JsonVal {
  match bps {
    None => JNull
    Some(v) => {
      let whole = v / 10000L
      let frac = v % 10000L
      let f_str = if frac < 10L {
        "000\{frac}"
      } else if frac < 100L {
        "00\{frac}"
      } else if frac < 1000L {
        "0\{frac}"
      } else {
        "\{frac}"
      }
      JString("\{whole}.\{f_str}")
    }
  }
}

///|
/// Compute quantitative metrics rows for a single-batch StrategyComparisonResult.
/// - single_batch_utilization = delivered_parts_area / (consumed_new_board_area + consumed_remnant_area)
/// - remnant_reuse_rate = consumed_opening_remnant_area / opening_available_remnant_area
///   (strictly excludes remnants newly produced in the same batch from the numerator)
pub fn build_comparison_metrics(
  opening_inventory : @panelsaw.Inventory,
  cmp : @panelsaw.StrategyComparisonResult,
) -> Array[StrategyMetricsRow] {
  let opening_rem_ids : Map[String, Int64] = Map([])
  let mut opening_rem_total = 0L
  for item in opening_inventory.items {
    if item.kind == ReusableRemnant && item.status == Available {
      let a = @panelsaw.stock_area(item)
      opening_rem_ids[item.id] = a
      opening_rem_total = opening_rem_total + a
    }
  }

  let rows : Array[StrategyMetricsRow] = []
  for rank_idx = 0
      rank_idx < cmp.ranked_indices.length()
      rank_idx = rank_idx + 1 {
    let idx = cmp.ranked_indices[rank_idx]
    let entry = cmp.entries[idx]
    let st = entry.plan.stats
    let processed = st.consumed_new_board_area + st.consumed_remnant_area
    let single_util = report_utilization_bps(st.delivered_parts_area, processed)

    // Sum ONLY opening available remnants actually consumed in this batch
    let mut consumed_opening_rem = 0L
    for asgn in entry.plan.assignments {
      match opening_rem_ids.get(asgn.stock_id) {
        Some(a) => consumed_opening_rem = consumed_opening_rem + a
        None => ()
      }
    }
    let reuse_rate = if opening_rem_total > 0L {
      report_utilization_bps(consumed_opening_rem, opening_rem_total)
    } else {
      None
    }

    rows.push({
      strategy_id: entry.strategy_id,
      stock_strategy: entry.stock_strategy,
      cut_strategy: entry.cut_strategy,
      rank: rank_idx + 1,
      delivered_part_count: st.delivered_part_count,
      unplaced_part_count: st.unplaced_part_count,
      consumed_new_board_count: st.consumed_new_board_count,
      consumed_new_board_area: st.consumed_new_board_area,
      delivered_parts_area: st.delivered_parts_area,
      processed_material_area: processed,
      external_input_material_area: st.consumed_new_board_area +
      consumed_opening_rem,
      single_batch_utilization_bps: single_util,
      cross_batch_utilization_bps: report_utilization_bps(
        st.delivered_parts_area,
        st.consumed_new_board_area + consumed_opening_rem,
      ),
      kerf_loss: st.kerf_loss,
      trim_loss: st.trim_loss,
      scrap_area: st.scrap_area,
      total_cuts: st.total_cuts,
      consumed_remnant_count: st.consumed_remnant_count,
      consumed_remnant_area: st.consumed_remnant_area,
      opening_available_remnant_area: opening_rem_total,
      consumed_opening_remnant_area: consumed_opening_rem,
      remnant_reuse_rate_bps: reuse_rate,
      is_valid: entry.validation.is_valid,
      area_balance_error: entry.validation.area_balance_error,
    })
  }
  rows
}

///|
/// Encode a StrategyComparisonResult + quantitative metrics (`kind = "strategy_comparison"`).
pub fn encode_strategy_comparison(
  opening_inventory : @panelsaw.Inventory,
  cmp : @panelsaw.StrategyComparisonResult,
) -> JsonVal {
  let rows = build_comparison_metrics(opening_inventory, cmp)
  let rows_json = rows.map(fn(r) {
    JObject([
      ("rank", encode_i32(r.rank)),
      ("strategy_id", JString(r.strategy_id)),
      ("stock_strategy", encode_stock_strategy(r.stock_strategy)),
      ("cut_strategy", encode_plan_strategy(r.cut_strategy)),
      ("delivered_part_count", encode_i32(r.delivered_part_count)),
      ("unplaced_part_count", encode_i32(r.unplaced_part_count)),
      ("consumed_new_board_count", encode_i32(r.consumed_new_board_count)),
      ("consumed_new_board_area", encode_i64_string(r.consumed_new_board_area)),
      ("delivered_parts_area", encode_i64_string(r.delivered_parts_area)),
      ("processed_material_area", encode_i64_string(r.processed_material_area)),
      (
        "external_input_material_area",
        encode_i64_string(r.external_input_material_area),
      ),
      (
        "single_batch_utilization",
        encode_opt_ratio_bps(r.single_batch_utilization_bps),
      ),
      (
        "cross_batch_utilization",
        encode_opt_ratio_bps(r.cross_batch_utilization_bps),
      ),
      ("kerf_loss", encode_i64_string(r.kerf_loss)),
      ("trim_loss", encode_i64_string(r.trim_loss)),
      ("scrap_area", encode_i64_string(r.scrap_area)),
      ("total_cuts", encode_i32(r.total_cuts)),
      ("consumed_remnant_count", encode_i32(r.consumed_remnant_count)),
      ("consumed_remnant_area", encode_i64_string(r.consumed_remnant_area)),
      (
        "opening_available_remnant_area",
        encode_i64_string(r.opening_available_remnant_area),
      ),
      (
        "consumed_opening_remnant_area",
        encode_i64_string(r.consumed_opening_remnant_area),
      ),
      ("remnant_reuse_rate", encode_opt_ratio_bps(r.remnant_reuse_rate_bps)),
      ("is_valid", JBool(r.is_valid)),
      ("area_balance_error", encode_i64_string(r.area_balance_error)),
    ])
  })
  let best_id : JsonVal = match cmp.best_index {
    Some(i) => JString(cmp.entries[i].strategy_id)
    None => JNull
  }
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("strategy_comparison")),
    ("batch_id", JString(cmp.batch_id)),
    ("best_strategy_id", best_id),
    (
      "ranking_rule",
      JString(
        "valid-first (complete or partial), BusinessScore(delivered desc, new_board_area asc, scrap asc, kerf asc, cuts asc), strategy_id asc (MoonBit string order)",
      ),
    ),
    ("strategies", JArray(rows_json)),
  ])
}

///|
// --- Replay JSON Encoders ---

fn encode_replay_panel(p : @replay.ReplayPanel) -> JsonVal {
  let (role_str, part_id, rotated, remnant_id) = match p.role {
    Active => ("active", JNull, JNull, JNull)
    FinishedPart(pid, rot) => ("finished_part", JString(pid), JBool(rot), JNull)
    ReusableRemnant(rid) => ("reusable_remnant", JNull, JNull, JString(rid))
    Scrap => ("scrap", JNull, JNull, JNull)
    UnclassifiedRemnant => ("unclassified_remnant", JNull, JNull, JNull)
  }
  JObject([
    ("node_id", encode_i32(p.node_id)),
    ("rect", encode_rect(p.rect)),
    ("area", encode_i64_string(p.area)),
    ("role", JString(role_str)),
    ("part_id", part_id),
    ("rotated", rotated),
    ("remnant_id", remnant_id),
  ])
}

///|
fn encode_replay_step(st : @replay.ReplayStep) -> JsonVal {
  JObject([
    ("step", encode_i32(st.step)),
    ("stage", encode_i32(st.stage)),
    ("direction", encode_cut_direction(st.direction)),
    ("position", encode_i32(st.position)),
    ("kerf", encode_i32(st.kerf)),
    ("parent_id", encode_i32(st.parent_id)),
    ("parent_rect", encode_rect(st.parent_rect)),
    ("first_child_id", encode_i32(st.first_child_id)),
    ("first_child_rect", encode_rect(st.first_child_rect)),
    ("second_child_id", encode_i32(st.second_child_id)),
    ("second_child_rect", encode_rect(st.second_child_rect)),
    ("kerf_rect", encode_rect(st.kerf_rect)),
    ("step_kerf_loss", encode_i64_string(st.step_kerf_loss)),
    ("cumulative_kerf_loss", encode_i64_string(st.cumulative_kerf_loss)),
    ("active_panel_count", encode_i32(st.active_panel_count)),
    ("active_area", encode_i64_string(st.active_area)),
    ("step_area_balance_error", encode_i64_string(st.step_area_balance_error)),
  ])
}

///|
fn encode_cut_replay_body(rep : @replay.CutReplay) -> JsonVal {
  JObject([
    (
      "stock_id",
      match rep.stock_id {
        Some(s) => JString(s)
        None => JNull
      },
    ),
    ("board", encode_board(rep.board)),
    ("rules", encode_rules(rep.rules)),
    (
      "usable_rect",
      match rep.usable_rect {
        Some(u) => encode_rect(u)
        None => JNull
      },
    ),
    ("board_area", encode_i64_string(rep.board_area)),
    ("trim_loss", encode_i64_string(rep.trim_loss)),
    ("is_valid", JBool(rep.is_valid)),
    ("validation", encode_validation_result(rep.validation)),
    ("steps", JArray(rep.steps.map(encode_replay_step))),
    ("final_leaves", JArray(rep.final_leaves.map(encode_replay_panel))),
  ])
}

///|
/// Encode a single-board CutReplay document (`kind = "cut_replay"`).
pub fn encode_single_board_replay(rep : @replay.CutReplay) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cut_replay")),
    ("scope", JString("single_board")),
    ("replay", encode_cut_replay_body(rep)),
  ])
}

///|
/// Encode a multi-board MultiBoardReplay document (`kind = "cut_replay"`).
pub fn encode_multi_board_replay(rep : @replay.MultiBoardReplay) -> JsonVal {
  JObject([
    ("schema_version", encode_i32(SCHEMA_VERSION)),
    ("kind", JString("cut_replay")),
    ("scope", JString("multi_board")),
    ("batch_id", JString(rep.batch_id)),
    ("is_valid", JBool(rep.is_valid)),
    ("validation", encode_batch_validation_result(rep.validation)),
    ("board_replays", JArray(rep.board_replays.map(encode_cut_replay_body))),
  ])
}
