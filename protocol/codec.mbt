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
