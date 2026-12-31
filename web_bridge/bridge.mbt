///|
/// Browser WebAssembly bridge for PanelSaw (Phase 3B).
/// Uses a simple, universal Int32 UTF-16 code-unit ABI compatible with standard
/// linear-memory WebAssembly (no experimental Wasm-GC flags required).
/// Zero planning, validation, inventory, replay, or SVG logic is reimplemented here;
/// every call delegates directly to the sealed MoonBit core, protocol, replay, and render packages.
let in_buf : Array[UInt16] = []

///|
let out_buf : Array[UInt16] = []

///|
/// Reset input buffer before pushing a new UTF-16 request payload.
#export_name("in_reset")
pub fn in_reset() -> Unit {
  in_buf.clear()
}

///|
/// Push one UTF-16 code unit into the input buffer.
#export_name("in_push_u16")
pub fn in_push_u16(cu : Int32) -> Unit {
  in_buf.push((cu & 0xFFFF).to_uint16())
}

///|
/// Return the length (in UTF-16 code units) of the latest output payload.
#export_name("out_len")
pub fn out_len() -> Int32 {
  out_buf.length()
}

///|
/// Read one UTF-16 code unit from the output buffer.
#export_name("out_get_u16")
pub fn out_get_u16(idx : Int32) -> Int32 {
  if idx < 0 || idx >= out_buf.length() {
    0
  } else {
    out_buf[idx].to_int()
  }
}

///|
fn read_input_string() -> String {
  let sb = StringBuilder(capacity=in_buf.length())
  for i = 0; i < in_buf.length(); i = i + 1 {
    sb.write_char(in_buf[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn write_output_string(s : String) -> Int32 {
  out_buf.clear()
  for i = 0; i < s.length(); i = i + 1 {
    out_buf.push(s.code_unit_at(i))
  }
  out_buf.length()
}

///|
fn err_envelope(code : String, message : String) -> String {
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(false)),
      ("error_code", @protocol.JsonVal::JString(code)),
      ("error_message", @protocol.JsonVal::JString(message)),
    ]),
  )
}

///|
fn proto_err_envelope(e : @protocol.ProtocolError) -> String {
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(false)),
      ("error_code", @protocol.JsonVal::JString("ProtocolError")),
      ("error_message", @protocol.JsonVal::JString(e.message)),
      ("protocol_error", @protocol.encode_protocol_error(e)),
    ]),
  )
}

///|
fn handle_single_plan(src : String, cs : @panelsaw.PlanStrategy) -> String {
  let doc = match @protocol.decode_single_board_order(src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let (plan, val) = @panelsaw.plan_and_validate(
    doc.board,
    doc.rules,
    doc.parts,
    cs,
  )
  let rep = @replay.build_single_board_replay(
    doc.board,
    doc.rules,
    doc.parts,
    plan,
  )
  let svg = @render.render_single_board_svg(
    doc.board,
    doc.rules,
    doc.parts,
    plan,
  )
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      ("plan", @protocol.encode_single_board_plan(plan, validation=Some(val))),
      ("validation", @protocol.encode_single_validation_report(val)),
      ("replay", @replay_output.single(rep, plan)),
      ("svg", @protocol.JsonVal::JString(svg)),
    ]),
  )
}

///|
fn handle_multi_plan(
  src : String,
  ss : @panelsaw.StockSelectionStrategy,
  cs : @panelsaw.PlanStrategy,
) -> String {
  let doc = match @protocol.decode_multi_board_order(src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let (plan, closing) = @panelsaw.plan_batch_with_additions(
    doc.opening_inventory,
    doc.added_new_boards,
    doc.order,
    ss,
    cs,
  )
  let val = @panelsaw.validate_batch_transition(
    doc.opening_inventory,
    doc.added_new_boards,
    doc.order,
    plan,
    closing,
  )
  let mrep = @replay.build_multi_board_replay(
    doc.opening_inventory,
    doc.added_new_boards,
    doc.order,
    plan,
    closing,
  )
  let svg = @render.render_multi_board_svg(
    doc.opening_inventory,
    doc.added_new_boards,
    doc.order,
    plan,
    closing,
  )
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      (
        "plan",
        @protocol.encode_multi_board_plan(plan, closing, validation=Some(val)),
      ),
      (
        "validation",
        @protocol.encode_batch_validation_report("multi_board_plan", val),
      ),
      ("replay", @replay_output.multi(mrep, plan)),
      ("svg", @protocol.JsonVal::JString(svg)),
    ]),
  )
}

///|
fn handle_multi_compare(src : String, cs : @panelsaw.PlanStrategy) -> String {
  let doc = match @protocol.decode_multi_board_order(src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let cmp = @panelsaw.compare_strategies_with_additions(
    doc.opening_inventory,
    doc.added_new_boards,
    doc.order,
    strategy_pairs=[(NewStockFirst, cs), (RemnantFirst, cs), (BestFit, cs)],
  )
  let details : Array[(String, @protocol.JsonVal)] = []
  for entry in cmp.entries {
    let key = match entry.stock_strategy {
      NewStockFirst => "new-first"
      RemnantFirst => "remnant-first"
      BestFit => "best-fit"
    }
    let (plan, closing) = @panelsaw.plan_batch_with_additions(
      doc.opening_inventory,
      doc.added_new_boards,
      doc.order,
      entry.stock_strategy,
      cs,
    )
    let mrep = @replay.build_multi_board_replay(
      doc.opening_inventory,
      doc.added_new_boards,
      doc.order,
      plan,
      closing,
    )
    let svg = @render.render_multi_board_svg(
      doc.opening_inventory,
      doc.added_new_boards,
      doc.order,
      plan,
      closing,
    )
    details.push(
      (
        key,
        @protocol.JsonVal::JObject([
          (
            "plan",
            @protocol.encode_multi_board_plan(
              plan,
              closing,
              validation=Some(entry.validation),
            ),
          ),
          ("replay", @replay_output.multi(mrep, plan)),
          ("svg", @protocol.JsonVal::JString(svg)),
        ]),
      ),
    )
  }
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      (
        "comparison",
        @protocol.encode_strategy_comparison(doc.opening_inventory, cmp),
      ),
      ("details", @protocol.JsonVal::JObject(details)),
    ]),
  )
}

///|
fn cross_batch_detail(
  doc : @protocol.CrossBatchOrderDoc,
  recs : Array[@panelsaw.BatchRecord],
  seq_val : @panelsaw.BatchValidationResult,
  row : @protocol.CrossBatchStrategyRow,
) -> @protocol.JsonVal {
  let batch_replays : Array[@protocol.JsonVal] = []
  let batch_svgs : Array[@protocol.JsonVal] = []
  let mut opening = doc.initial_inventory
  for b in recs {
    let mrep = @replay.build_multi_board_replay(
      opening,
      b.added_new_boards,
      b.order,
      b.plan,
      b.closing_inventory,
    )
    let svg = @render.render_multi_board_svg(
      opening,
      b.added_new_boards,
      b.order,
      b.plan,
      b.closing_inventory,
    )
    batch_replays.push(@replay_output.multi(mrep, b.plan))
    batch_svgs.push(@protocol.JsonVal::JString(svg))
    opening = b.closing_inventory
  }
  let { aborted, failed_batch_id, skipped_batch_ids, abort_reason, .. } = row
  @protocol.JsonVal::JObject([
    (
      "ledger",
      @protocol.encode_cross_batch_ledger(doc.initial_inventory, recs, seq_val),
    ),
    (
      "validation",
      @protocol.encode_batch_validation_report(
        "cross_batch_ledger",
        seq_val,
        validation_scope="ledger_internal_self_consistency_only",
      ),
    ),
    (
      "planned_batch_count",
      @protocol.JsonVal::JNumber(doc.batches.length().to_string()),
    ),
    (
      "executed_batch_count",
      @protocol.JsonVal::JNumber(recs.length().to_string()),
    ),
    ("aborted", @protocol.JsonVal::JBool(aborted)),
    (
      "failed_batch_id",
      match failed_batch_id {
        Some(s) => @protocol.JsonVal::JString(s)
        None => @protocol.JsonVal::JNull
      },
    ),
    (
      "skipped_batch_ids",
      @protocol.JsonVal::JArray(
        skipped_batch_ids.map(fn(s) { @protocol.JsonVal::JString(s) }),
      ),
    ),
    (
      "abort_reason",
      match abort_reason {
        Some(s) => @protocol.JsonVal::JString(s)
        None => @protocol.JsonVal::JNull
      },
    ),
    ("batch_replays", @protocol.JsonVal::JArray(batch_replays)),
    ("batch_svgs", @protocol.JsonVal::JArray(batch_svgs)),
  ])
}

///|
fn handle_cross_batch_exec(
  src : String,
  ss : @panelsaw.StockSelectionStrategy,
  cs : @panelsaw.PlanStrategy,
) -> String {
  let doc = match @protocol.decode_cross_batch_order(src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let (records, validation, row) = @protocol.execute_cross_batch(doc, ss, cs)
  let detail = cross_batch_detail(doc, records, validation, row)
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      ("execution", detail),
    ]),
  )
}

///|
fn handle_cross_batch_compare(
  src : String,
  cs : @panelsaw.PlanStrategy,
) -> String {
  let doc = match @protocol.decode_cross_batch_order(src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let details : Array[(String, @protocol.JsonVal)] = []
  let cmp = @protocol.compare_cross_batch_with_details(doc, cs, fn(
    records,
    validation,
    row,
  ) {
    let label = match row.stock_strategy {
      NewStockFirst => "new-first"
      RemnantFirst => "remnant-first"
      BestFit => "best-fit"
    }
    details.push((label, cross_batch_detail(doc, records, validation, row)))
  })
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      ("comparison", @protocol.encode_cross_batch_strategy_comparison(cmp)),
      ("details", @protocol.JsonVal::JObject(details)),
    ]),
  )
}

///|
fn handle_validate_single_external(payload : String) -> String {
  // Payload format: <order_json>\u0000<plan_json>
  let mut split_idx = -1
  for i = 0; i < payload.length(); i = i + 1 {
    if payload.code_unit_at(i).to_int() == 0 {
      split_idx = i
      break
    }
  }
  if split_idx < 0 {
    return err_envelope(
      "InvalidPayload", "Expected <order_json>\\u0000<plan_json> payload.",
    )
  }
  let order_src = payload.unsafe_substring(start=0, end=split_idx)
  let plan_src = payload.unsafe_substring(
    start=split_idx + 1,
    end=payload.length(),
  )
  let doc = match @protocol.decode_single_board_order(order_src) {
    Ok(d) => d
    Err(e) => return proto_err_envelope(e)
  }
  let plan = match @protocol.decode_single_board_plan(plan_src) {
    Ok(p) => p
    Err(e) => return proto_err_envelope(e)
  }
  let val = @panelsaw.validate_plan_against(
    doc.board,
    doc.rules,
    doc.parts,
    plan,
  )
  let rep = @replay.build_single_board_replay(
    doc.board,
    doc.rules,
    doc.parts,
    plan,
  )
  let svg = @render.render_single_board_svg(
    doc.board,
    doc.rules,
    doc.parts,
    plan,
  )
  @protocol.stringify_json(
    @protocol.JsonVal::JObject([
      ("ok", @protocol.JsonVal::JBool(true)),
      ("validation", @protocol.encode_single_validation_report(val)),
      ("replay", @replay_output.single(rep, plan)),
      ("svg", @protocol.JsonVal::JString(svg)),
    ]),
  )
}

///|
/// Pure MoonBit dispatcher testable in unit tests and exported directly over Wasm.
pub fn dispatch_op(op : Int32, input : String) -> String {
  match op {
    1 => handle_single_plan(input, VerticalFirst)
    2 => handle_single_plan(input, HorizontalFirst)
    3 => handle_multi_plan(input, NewStockFirst, VerticalFirst)
    4 => handle_multi_plan(input, RemnantFirst, VerticalFirst)
    5 => handle_multi_plan(input, BestFit, VerticalFirst)
    6 => handle_multi_compare(input, VerticalFirst)
    7 => handle_cross_batch_exec(input, RemnantFirst, VerticalFirst)
    8 => handle_cross_batch_compare(input, VerticalFirst)
    9 => handle_validate_single_external(input)
    10 => handle_multi_plan(input, NewStockFirst, HorizontalFirst)
    11 => handle_multi_plan(input, RemnantFirst, HorizontalFirst)
    12 => handle_multi_plan(input, BestFit, HorizontalFirst)
    13 => handle_cross_batch_compare(input, HorizontalFirst)
    14 => handle_multi_compare(input, HorizontalFirst)
    15 => handle_cross_batch_exec(input, NewStockFirst, VerticalFirst)
    16 => handle_cross_batch_exec(input, BestFit, VerticalFirst)
    _ => err_envelope("UnknownOp", "Unsupported web_bridge op code \{op}.")
  }
}

///|
/// Execute the requested operation on the buffered UTF-16 input and store the
/// UTF-16 JSON response in the output buffer, returning its length.
#export_name("run_op")
pub fn run_op(op : Int32) -> Int32 {
  let req = read_input_string()
  let resp = dispatch_op(op, req)
  write_output_string(resp)
}
