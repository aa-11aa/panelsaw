///|
const CLI_VERSION : String = "panelsaw 0.1.7 (protocol v1)"

///|
fn cli_help_text() -> String {
  let text =
    #|PanelSaw CLI — Staged Guillotine Panel Cutting Planner & Independent Replay Validator
    #|
    #|Usage:
    #|  moon run --target js cmd/panelsaw -- <command> [options]
    #|
    #|Commands:
    #|  --help, -h         Show this help message
    #|  --version, -v      Show CLI and protocol version
    #|  check              Pre-check an order JSON file (single_board_order, multi_board_order, cross_batch_order)
    #|  plan               Generate a cutting plan and independent validation from an order JSON
    #|  validate           Independently validate an external plan JSON against an external order JSON
    #|  compare            Run deterministic 3-strategy comparison on a multi_board_order or cross_batch_order JSON
    #|  svg                Export a verified standalone SVG layout (or INVALID diagnostic SVG)
    #|  replay             Export step-by-step cut replay JSON for web/stepper playback
    #|  batch              Execute a cross_batch_order, or validate a ledger (--plan alone = internal; --input + --plan = external authoritative)
    #|
    #|Options:
    #|  Specify each option at most once. Use validate to check an external plan.
    #|  Use an explicit path such as ./--force for filenames that look like options.
    #|  --input <path>                Input order or batch JSON file
    #|  --plan <path>                 External plan or ledger JSON file (for validate/svg/replay/batch)
    #|  --output <path>               Output file path (omitted -> writes to stdout)
    #|  --stock-strategy <name>       new-first | remnant-first | best-fit (default: remnant-first)
    #|  --cut-strategy <name>         vertical-first | horizontal-first (default: vertical-first)
    #|  --force                       Allow overwriting an existing output file
    #|  --compact                     Emit compact (no-whitespace) JSON for plan outputs
    #|
    #|Exit Codes:
    #|  0  Command succeeded (complete plan, valid check/validation, or export complete)
    #|  1  CLI argument error, file I/O error, overwrite blocked, same-path guard, or JSON protocol error
    #|  2  Valid request, but plan is Partial/NoPlanFound or independent validation failed
    #|
    #|Examples:
    #|  moon run --target js cmd/panelsaw -- check --input examples/case_a_3stage_order.json
    #|  moon run --target js cmd/panelsaw -- plan --input examples/case_a_3stage_order.json --cut-strategy vertical-first --output out/plan_a.json
    #|  moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json
    #|  moon run --target js cmd/panelsaw -- compare --input examples/case_c_compare_order.json --output out/compare_c.json
    #|  moon run --target js cmd/panelsaw -- svg --input examples/case_a_3stage_order.json --plan out/plan_a.json --output out/case_a.svg
    #|  moon run --target js cmd/panelsaw -- replay --input examples/case_a_3stage_order.json --plan out/plan_a.json --output out/case_a_replay.json
    #|  moon run --target js cmd/panelsaw -- batch --input examples/case_b_cross_order.json --output out/case_b_ledger.json
    #|
  text
}

///|
fn collect_input_paths(opts : CliOpts) -> Array[String] {
  let paths : Array[String] = []
  match opts.input {
    Some(p) => paths.push(p)
    None => ()
  }
  match opts.plan {
    Some(p) => paths.push(p)
    None => ()
  }
  paths
}

///|
fn read_text_safe(path : String) -> Result[String, String] {
  let raw = js_read_file_text(path)
  if raw.has_prefix("OK:") {
    Ok(raw.unsafe_substring(start=3, end=raw.length()))
  } else if raw.has_prefix("ERR:") {
    let code = raw.unsafe_substring(start=4, end=raw.length())
    match code {
      "INVALID_UTF8" =>
        Err(
          "INVALID_UTF8: input file contains invalid UTF-8 byte sequence (no silent replacement allowed)",
        )
      "UTF8_BOM_NOT_ALLOWED" =>
        Err(
          "UTF8_BOM_NOT_ALLOWED: UTF-8 BOM (EF BB BF) is not allowed in PanelSaw JSON input",
        )
      "FILE_TOO_LARGE" =>
        Err("FILE_TOO_LARGE: input file exceeds 4194304 raw bytes limit")
      other => Err(other)
    }
  } else {
    Err("IO_ERROR")
  }
}

///|
fn write_output_safe(
  output_path : String?,
  input_paths : Array[String],
  force : Bool,
  content : String,
) -> Result[Int32, String] {
  match output_path {
    None => {
      let add_newline = !content.has_suffix("\n")
      let written_bytes = js_utf8_byte_length(content) +
        (if add_newline { 1 } else { 0 })
      js_stdout_write(content)
      if add_newline {
        js_stdout_write("\n")
      }
      Ok(written_bytes)
    }
    Some(out_p) => {
      for inp in input_paths {
        if js_same_path(inp, out_p) {
          return Err(
            "Output path cannot point to the same file as an input path.",
          )
        }
      }
      if !force && js_file_exists(out_p) {
        return Err("Output file already exists (pass --force to overwrite).")
      }
      let res = js_write_file_text(out_p, content)
      if res == "OK" {
        Ok(js_utf8_byte_length(content))
      } else {
        Err("Failed to write output file (\{res}).")
      }
    }
  }
}

///|
fn fail_stderr(msg : String, code : Int32) -> Unit {
  js_stderr_write("error: \{msg}\n")
  js_set_exit_code(code)
}

///|
fn fail_proto(err : @protocol.ProtocolError) -> Unit {
  js_stderr_write(
    @protocol.stringify_json(@protocol.encode_protocol_error(err)) + "\n",
  )
  js_set_exit_code(1)
}

///|
priv struct CliOpts {
  mut input : String?
  mut plan : String?
  mut output : String?
  mut stock_strategy : @lib.StockSelectionStrategy
  mut cut_strategy : @lib.PlanStrategy
  mut force : Bool
  mut compact : Bool
}

///|
fn parse_opts(args : Array[String]) -> Result[CliOpts, String] {
  guard args is [command, ..] else { return Err("Missing command") }
  let opts : CliOpts = {
    input: None,
    plan: None,
    output: None,
    stock_strategy: RemnantFirst,
    cut_strategy: VerticalFirst,
    force: false,
    compact: false,
  }
  let seen : Map[String, Bool] = Map([])
  let mut i = 1
  while i < args.length() {
    let flag = args[i]
    if seen.contains(flag) {
      return Err("Duplicate option '\{flag}'")
    }
    seen[flag] = true
    let missing_value = i + 1 >= args.length() ||
      args[i + 1] == "" ||
      args[i + 1].has_prefix("--") ||
      args[i + 1] == "-h" ||
      args[i + 1] == "-v"
    if flag == "--force" {
      opts.force = true
      i = i + 1
    } else if flag == "--compact" {
      opts.compact = true
      i = i + 1
    } else if flag == "--input" {
      if missing_value {
        return Err("Missing value for --input")
      }
      opts.input = Some(args[i + 1])
      i = i + 2
    } else if flag == "--plan" {
      match command {
        "validate" | "svg" | "replay" | "batch" => ()
        _ =>
          return Err(
            "'\{command}' does not accept --plan. Use validate for a plan or batch for a ledger.",
          )
      }
      if missing_value {
        return Err("Missing value for --plan")
      }
      opts.plan = Some(args[i + 1])
      i = i + 2
    } else if flag == "--output" {
      if missing_value {
        return Err("Missing value for --output")
      }
      opts.output = Some(args[i + 1])
      i = i + 2
    } else if flag == "--stock-strategy" {
      if missing_value {
        return Err("Missing value for --stock-strategy")
      }
      match args[i + 1] {
        "new-first" => opts.stock_strategy = NewStockFirst
        "remnant-first" => opts.stock_strategy = RemnantFirst
        "best-fit" => opts.stock_strategy = BestFit
        other =>
          return Err(
            "Invalid --stock-strategy '\{other}' (expected new-first | remnant-first | best-fit)",
          )
      }
      i = i + 2
    } else if flag == "--cut-strategy" {
      if missing_value {
        return Err("Missing value for --cut-strategy")
      }
      match args[i + 1] {
        "vertical-first" => opts.cut_strategy = VerticalFirst
        "horizontal-first" => opts.cut_strategy = HorizontalFirst
        other =>
          return Err(
            "Invalid --cut-strategy '\{other}' (expected vertical-first | horizontal-first)",
          )
      }
      i = i + 2
    } else {
      return Err("Unknown option '\{flag}'")
    }
  }
  Ok(opts)
}

///|
/// Inspect only declared stock. A consumed ID stays reserved, but future
/// planner-generated remnants cannot be inferred by check.
fn check_cross_batch_input(
  doc : @protocol.CrossBatchOrderDoc,
) -> Array[@lib.BatchValidationIssue] {
  let issues : Array[@lib.BatchValidationIssue] = []
  let declared = doc.initial_inventory.clone()
  let seen : Map[String, Bool] = Map([])
  for item in declared.items {
    seen[item.id] = true
  }
  for b in doc.batches {
    let batch_id = Some(b.order.batch_id)
    for issue in @lib.validate_batch_order(b.order) {
      issues.push(issue)
    }
    for board in b.added_new_boards {
      let start = issues.length()
      for issue in @lib.validate_stock_item(board, batch_id~) {
        issues.push(issue)
      }
      if board.kind != @lib.NewBoard || board.status != @lib.Available {
        issues.push(
          @lib.make_batch_issue(
            @lib.StockStateMismatch,
            "NewBoard with Available status",
            "invalid added_new_board state",
            "Added new board must have kind=NewBoard and status=Available.",
            batch_id~,
            stock_id=Some(board.id),
          ),
        )
      }
      if seen.contains(board.id) {
        issues.push(
          @lib.make_batch_issue(
            @lib.DuplicateStockId,
            "unique added new board id",
            board.id,
            "Added new board ID duplicates an existing or previously added stock ID.",
            batch_id~,
            stock_id=Some(board.id),
          ),
        )
      }
      seen[board.id] = true
      if issues.length() == start {
        declared.items.push(board)
      }
    }
  }
  // One global pass also catches a newly declared board colliding with
  // a historical parent or origin that had no corresponding stock row.
  for issue in @lib.validate_inventory_integrity(declared) {
    issues.push(issue)
  }
  issues
}

///|
fn run_check(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr("check requires --input <file>", 1)
      return
    }
  }
  let src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let kind = match @protocol.inspect_document_kind(src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  match kind {
    "single_board_order" =>
      match @protocol.decode_single_board_order(src) {
        Err(e) => fail_proto(e)
        Ok(doc) => {
          let issues = @lib.validate_problem(doc.board, doc.rules, doc.parts)
          let ok = issues.length() == 0
          let report = @protocol.encode_single_validation_report(
            {
              is_valid: ok,
              issues,
              recomputed_stats: None,
              area_balance_error: 0L,
            },
            target_kind="single_board_order",
          )
          match
            write_output_safe(
              opts.output,
              collect_input_paths(opts),
              opts.force,
              @protocol.stringify_json(report),
            ) {
            Ok(_) => js_set_exit_code(if ok { 0 } else { 2 })
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
    "multi_board_order" =>
      match @protocol.decode_multi_board_order(src) {
        Err(e) => fail_proto(e)
        Ok(doc) => {
          let issues : Array[@lib.BatchValidationIssue] = []
          for iss in @lib.validate_inventory_integrity(doc.opening_inventory) {
            issues.push(iss)
          }
          let opening_issue_count = issues.length()
          let working = doc.opening_inventory.clone()
          for nb in doc.added_new_boards {
            for iss in @lib.validate_stock_item(nb) {
              issues.push(iss)
            }
            if nb.kind != @lib.NewBoard || nb.status != @lib.Available {
              issues.push(
                @lib.make_batch_issue(
                  @lib.StockStateMismatch,
                  "NewBoard with Available status",
                  "invalid added_new_board state",
                  "Added new board must have kind=NewBoard and status=Available.",
                  batch_id=Some(doc.order.batch_id),
                  stock_id=Some(nb.id),
                ),
              )
            } else if working.get(nb.id) != None {
              issues.push(
                @lib.make_batch_issue(
                  @lib.DuplicateStockId,
                  "unique added new board id",
                  nb.id,
                  "Added new board ID duplicates an existing or previously added stock ID.",
                  batch_id=Some(doc.order.batch_id),
                  stock_id=Some(nb.id),
                ),
              )
            } else {
              working.items.push(nb)
            }
          }
          // Added boards can make a previously legal external historical remnant
          // conflict with its now-known origin board (e.g. root still Available).
          // Re-check the post-admission snapshot when the opening was valid.
          if opening_issue_count == 0 && doc.added_new_boards.length() > 0 {
            for
              iss in @lib.validate_inventory_integrity(
                working,
                batch_id=Some(doc.order.batch_id),
              ) {
              issues.push(iss)
            }
          }
          for iss in @lib.validate_batch_order(doc.order) {
            issues.push(iss)
          }
          let ok = issues.length() == 0
          let report = @protocol.encode_batch_validation_report(
            "multi_board_order",
            {
              is_valid: ok,
              issues,
              recomputed_stats: None,
              area_balance_error: 0L,
            },
            validation_scope="order_input_only",
          )
          match
            write_output_safe(
              opts.output,
              collect_input_paths(opts),
              opts.force,
              @protocol.stringify_json(report),
            ) {
            Ok(_) => js_set_exit_code(if ok { 0 } else { 2 })
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
    "cross_batch_order" =>
      match @protocol.decode_cross_batch_order(src) {
        Err(e) => fail_proto(e)
        Ok(doc) => {
          let issues = check_cross_batch_input(doc)
          let ok = issues.length() == 0
          let report = @protocol.encode_batch_validation_report(
            "cross_batch_order",
            {
              is_valid: ok,
              issues,
              recomputed_stats: None,
              area_balance_error: 0L,
            },
            validation_scope="order_input_only",
          )
          match
            write_output_safe(
              opts.output,
              collect_input_paths(opts),
              opts.force,
              @protocol.stringify_json(report),
            ) {
            Ok(_) => js_set_exit_code(if ok { 0 } else { 2 })
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
    other =>
      fail_stderr(
        "Unsupported document kind '\{other}' for check (expected single_board_order | multi_board_order | cross_batch_order)",
        1,
      )
  }
}

///|
const PLAN_READ_LIMIT : Int32 = 4_194_304

///|
fn run_plan_json(v : @protocol.JsonVal, compact : Bool) -> String {
  @protocol.stringify_json(v, pretty=!compact)
}

///|
fn warn_if_plan_exceeds_read_limit(
  written_bytes : Int32,
  compact : Bool,
) -> Unit {
  if written_bytes > PLAN_READ_LIMIT {
    let detail = if compact {
      "compact plan output is \{written_bytes} UTF-8 bytes and still exceeds the 4,194,304-byte CLI --plan read limit; the plan was written without truncation but cannot be re-read by this CLI"
    } else {
      "plan output is \{written_bytes} UTF-8 bytes and exceeds the 4,194,304-byte CLI --plan read limit; the plan was written but cannot be re-read by this CLI; use --compact to reduce formatting whitespace"
    }
    js_stderr_write("warning: \{detail}.\n")
  }
}

///|
fn run_plan(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr("plan requires --input <file>", 1)
      return
    }
  }
  let src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let kind = match @protocol.inspect_document_kind(src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  match kind {
    "single_board_order" =>
      match @protocol.decode_single_board_order(src) {
        Err(e) => fail_proto(e)
        Ok(doc) => {
          let (plan, val) = @lib.plan_and_validate(
            doc.board,
            doc.rules,
            doc.parts,
            opts.cut_strategy,
          )
          let out_json = run_plan_json(
            @protocol.encode_single_board_plan(plan, validation=Some(val)),
            opts.compact,
          )
          match
            write_output_safe(
              opts.output,
              collect_input_paths(opts),
              opts.force,
              out_json,
            ) {
            Ok(written_bytes) => {
              warn_if_plan_exceeds_read_limit(written_bytes, opts.compact)
              let code = if plan.status == Complete && val.is_valid {
                0
              } else {
                2
              }
              js_set_exit_code(code)
            }
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
    "multi_board_order" =>
      match @protocol.decode_multi_board_order(src) {
        Err(e) => fail_proto(e)
        Ok(doc) => {
          let (plan, closing) = @lib.plan_batch_with_additions(
            doc.opening_inventory,
            doc.added_new_boards,
            doc.order,
            opts.stock_strategy,
            opts.cut_strategy,
          )
          let val = @lib.validate_batch_transition(
            doc.opening_inventory,
            doc.added_new_boards,
            doc.order,
            plan,
            closing,
          )
          let out_json = run_plan_json(
            @protocol.encode_multi_board_plan(
              plan,
              closing,
              validation=Some(val),
            ),
            opts.compact,
          )
          match
            write_output_safe(
              opts.output,
              collect_input_paths(opts),
              opts.force,
              out_json,
            ) {
            Ok(written_bytes) => {
              warn_if_plan_exceeds_read_limit(written_bytes, opts.compact)
              let code = if plan.status == Complete && val.is_valid {
                0
              } else {
                2
              }
              js_set_exit_code(code)
            }
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
    other =>
      fail_stderr(
        "Unsupported document kind '\{other}' for plan (expected single_board_order | multi_board_order)",
        1,
      )
  }
}

///|
fn run_validate(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr("validate requires --input <order.json>", 1)
      return
    }
  }
  let plan_path = match opts.plan {
    Some(p) => p
    None => {
      fail_stderr("validate requires --plan <plan.json>", 1)
      return
    }
  }
  let order_src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let plan_src = match read_text_safe(plan_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read plan file (\{code})", 1)
      return
    }
  }
  let order_kind = match @protocol.inspect_document_kind(order_src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  match order_kind {
    "single_board_order" => {
      let doc = match @protocol.decode_single_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let plan = match @protocol.decode_single_board_plan(plan_src) {
        Ok(p) => p
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let val = @lib.validate_plan_against(
        doc.board,
        doc.rules,
        doc.parts,
        plan,
      )
      let out_json = @protocol.stringify_json(
        @protocol.encode_single_validation_report(val),
      )
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          out_json,
        ) {
        Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    "multi_board_order" => {
      let doc = match @protocol.decode_multi_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let (plan, closing) = match @protocol.decode_multi_board_plan(plan_src) {
        Ok(pair) => pair
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let val = @lib.validate_batch_transition(
        doc.opening_inventory,
        doc.added_new_boards,
        doc.order,
        plan,
        closing,
      )
      let out_json = @protocol.stringify_json(
        @protocol.encode_batch_validation_report("multi_board_plan", val),
      )
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          out_json,
        ) {
        Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    other =>
      fail_stderr(
        "Unsupported order kind '\{other}' for validate (expected single_board_order | multi_board_order)",
        1,
      )
  }
}

///|
fn run_compare(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr(
        "compare requires --input <multi_board_order.json | cross_batch_order.json>",
        1,
      )
      return
    }
  }
  let src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let kind = match @protocol.inspect_document_kind(src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  let input_paths = collect_input_paths(opts)
  match kind {
    "multi_board_order" => {
      let doc = match @protocol.decode_multi_board_order(src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let cmp = @lib.compare_strategies_with_additions(
        doc.opening_inventory,
        doc.added_new_boards,
        doc.order,
        strategy_pairs=[
          (NewStockFirst, opts.cut_strategy),
          (RemnantFirst, opts.cut_strategy),
          (BestFit, opts.cut_strategy),
        ],
      )
      let out_json = @protocol.stringify_json(
        @protocol.encode_strategy_comparison(doc.opening_inventory, cmp),
      )
      match write_output_safe(opts.output, input_paths, opts.force, out_json) {
        Ok(_) =>
          js_set_exit_code(
            match cmp.best_index {
              Some(_) => 0
              None => 2
            },
          )
        Err(m) => fail_stderr(m, 1)
      }
    }
    "cross_batch_order" => {
      let doc = match @protocol.decode_cross_batch_order(src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let cmp = @protocol.compare_cross_batch_strategies(doc, opts.cut_strategy)
      let out_json = @protocol.stringify_json(
        @protocol.encode_cross_batch_strategy_comparison(cmp),
      )
      match write_output_safe(opts.output, input_paths, opts.force, out_json) {
        Ok(_) =>
          js_set_exit_code(
            match cmp.best_strategy_id {
              Some(_) => 0
              None => 2
            },
          )
        Err(m) => fail_stderr(m, 1)
      }
    }
    other =>
      fail_stderr(
        "Unsupported document kind '\{other}' for compare (expected multi_board_order | cross_batch_order)",
        1,
      )
  }
}

///|
fn run_svg(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr("svg requires --input <order.json>", 1)
      return
    }
  }
  let plan_path = match opts.plan {
    Some(p) => p
    None => {
      fail_stderr("svg requires --plan <plan.json>", 1)
      return
    }
  }
  let order_src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let plan_src = match read_text_safe(plan_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read plan file (\{code})", 1)
      return
    }
  }
  let order_kind = match @protocol.inspect_document_kind(order_src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  match order_kind {
    "single_board_order" => {
      let doc = match @protocol.decode_single_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let plan = match @protocol.decode_single_board_plan(plan_src) {
        Ok(p) => p
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let val = @lib.validate_plan_against(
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
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          svg,
        ) {
        Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    "multi_board_order" => {
      let doc = match @protocol.decode_multi_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let (plan, closing) = match @protocol.decode_multi_board_plan(plan_src) {
        Ok(pair) => pair
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let val = @lib.validate_batch_transition(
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
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          svg,
        ) {
        Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    other =>
      fail_stderr(
        "Unsupported order kind '\{other}' for svg (expected single_board_order | multi_board_order)",
        1,
      )
  }
}

///|
fn run_replay(opts : CliOpts) -> Unit {
  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr("replay requires --input <order.json>", 1)
      return
    }
  }
  let plan_path = match opts.plan {
    Some(p) => p
    None => {
      fail_stderr("replay requires --plan <plan.json>", 1)
      return
    }
  }
  let order_src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let plan_src = match read_text_safe(plan_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read plan file (\{code})", 1)
      return
    }
  }
  let order_kind = match @protocol.inspect_document_kind(order_src) {
    Ok(k) => k
    Err(e) => {
      fail_proto(e)
      return
    }
  }
  match order_kind {
    "single_board_order" => {
      let doc = match @protocol.decode_single_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let plan = match @protocol.decode_single_board_plan(plan_src) {
        Ok(p) => p
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let rep = @replay.build_single_board_replay(
        doc.board,
        doc.rules,
        doc.parts,
        plan,
      )
      let out_json = @protocol.stringify_json(
        @protocol.encode_single_board_replay(rep),
      )
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          out_json,
        ) {
        Ok(_) => js_set_exit_code(if rep.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    "multi_board_order" => {
      let doc = match @protocol.decode_multi_board_order(order_src) {
        Ok(d) => d
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let (plan, closing) = match @protocol.decode_multi_board_plan(plan_src) {
        Ok(pair) => pair
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      let mrep = @replay.build_multi_board_replay(
        doc.opening_inventory,
        doc.added_new_boards,
        doc.order,
        plan,
        closing,
      )
      let out_json = @protocol.stringify_json(
        @protocol.encode_multi_board_replay(mrep),
      )
      match
        write_output_safe(
          opts.output,
          collect_input_paths(opts),
          opts.force,
          out_json,
        ) {
        Ok(_) => js_set_exit_code(if mrep.is_valid { 0 } else { 2 })
        Err(m) => fail_stderr(m, 1)
      }
    }
    other =>
      fail_stderr(
        "Unsupported order kind '\{other}' for replay (expected single_board_order | multi_board_order)",
        1,
      )
  }
}

///|
fn run_batch(opts : CliOpts) -> Unit {
  let input_paths = collect_input_paths(opts)
  // If --plan is provided:
  // - with --input: authoritative external order validation (NEVER ignores --input)
  // - without --input: ledger internal self-consistency check only (explicitly scoped)
  match opts.plan {
    Some(ledger_path) => {
      let ledger_src = match read_text_safe(ledger_path) {
        Ok(s) => s
        Err(code) => {
          fail_stderr("Cannot read ledger file (\{code})", 1)
          return
        }
      }
      let (init_inv, batches) = match
        @protocol.decode_cross_batch_ledger(ledger_src) {
        Ok(pair) => pair
        Err(e) => {
          fail_proto(e)
          return
        }
      }
      match opts.input {
        Some(order_path) => {
          let order_src = match read_text_safe(order_path) {
            Ok(s) => s
            Err(code) => {
              fail_stderr("Cannot read input file (\{code})", 1)
              return
            }
          }
          let order_doc = match @protocol.decode_cross_batch_order(order_src) {
            Ok(d) => d
            Err(e) => {
              fail_proto(e)
              return
            }
          }
          let val = @protocol.validate_ledger_against_order(
            order_doc, init_inv, batches,
          )
          let out_json = @protocol.stringify_json(
            @protocol.encode_batch_validation_report(
              "cross_batch_ledger",
              val,
              validation_scope="external_authoritative_order",
            ),
          )
          match
            write_output_safe(opts.output, input_paths, opts.force, out_json) {
            Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
            Err(m) => fail_stderr(m, 1)
          }
        }
        None => {
          let val = @lib.validate_multi_batch_sequence(init_inv, batches)
          let out_json = @protocol.stringify_json(
            @protocol.encode_batch_validation_report(
              "cross_batch_ledger",
              val,
              validation_scope="ledger_internal_self_consistency_only",
            ),
          )
          match
            write_output_safe(opts.output, input_paths, opts.force, out_json) {
            Ok(_) => js_set_exit_code(if val.is_valid { 0 } else { 2 })
            Err(m) => fail_stderr(m, 1)
          }
        }
      }
      return
    }
    None => ()
  }

  let in_path = match opts.input {
    Some(p) => p
    None => {
      fail_stderr(
        "batch requires --input <batches.json> or --plan <ledger.json>", 1,
      )
      return
    }
  }
  let src = match read_text_safe(in_path) {
    Ok(s) => s
    Err(code) => {
      fail_stderr("Cannot read input file (\{code})", 1)
      return
    }
  }
  let doc = match @protocol.decode_cross_batch_order(src) {
    Ok(d) => d
    Err(e) => {
      fail_proto(e)
      return
    }
  }

  let working = doc.initial_inventory.clone()
  let recs : Array[@lib.BatchRecord] = []
  let reserved_future_ids : Array[String] = []
  for b in doc.batches {
    for stock in b.added_new_boards {
      reserved_future_ids.push(stock.id)
    }
  }
  let mut all_complete = true
  for b in doc.batches {
    let (plan, closing) = @lib.plan_batch_with_additions(
      working,
      b.added_new_boards,
      b.order,
      opts.stock_strategy,
      opts.cut_strategy,
      reserved_future_ids~,
    )
    if plan.status != Complete {
      all_complete = false
    }
    let commit_res = working.commit_batch(
      b.added_new_boards,
      b.order,
      plan,
      closing,
    )
    recs.push({
      added_new_boards: b.added_new_boards,
      order: b.order,
      plan,
      closing_inventory: closing,
    })
    if !commit_res.is_valid {
      all_complete = false
      break
    }
  }
  let seq_val = @lib.validate_multi_batch_sequence(doc.initial_inventory, recs)
  let out_json = @protocol.stringify_json(
    @protocol.encode_cross_batch_ledger(doc.initial_inventory, recs, seq_val),
  )
  match write_output_safe(opts.output, input_paths, opts.force, out_json) {
    Ok(_) =>
      js_set_exit_code(if seq_val.is_valid && all_complete { 0 } else { 2 })
    Err(m) => fail_stderr(m, 1)
  }
}

///|
fn main {
  let argc = js_argv_count()
  let args : Array[String] = []
  for i = 0; i < argc; i = i + 1 {
    args.push(js_argv_get(i))
  }
  if args.length() == 0 {
    js_stdout_write(cli_help_text())
    js_set_exit_code(0)
    return
  }
  let cmd = args[0]
  if cmd == "--help" || cmd == "-h" || cmd == "help" {
    js_stdout_write(cli_help_text())
    js_set_exit_code(0)
    return
  }
  if cmd == "--version" || cmd == "-v" || cmd == "version" {
    js_stdout_write(CLI_VERSION + "\n")
    js_set_exit_code(0)
    return
  }
  let opts = match parse_opts(args) {
    Ok(o) => o
    Err(m) => {
      fail_stderr(m, 1)
      return
    }
  }
  match cmd {
    "check" => run_check(opts)
    "plan" => run_plan(opts)
    "validate" => run_validate(opts)
    "compare" => run_compare(opts)
    "svg" => run_svg(opts)
    "replay" => run_replay(opts)
    "batch" => run_batch(opts)
    other => fail_stderr("Unknown command '\{other}' (run --help for usage)", 1)
  }
}
