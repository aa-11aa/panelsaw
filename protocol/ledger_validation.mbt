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
/// Report the first differing wire field. IDs and dimensions alone can be
/// identical for records from two different batches. JSON quoting preserves
/// the difference between an absent parent and a literal ID such as "null".
fn stock_difference(
  path : String,
  expected : @panelsaw.StockItem,
  actual : @panelsaw.StockItem,
) -> (String, String) {
  let lhs = encode_stock_item(expected)
  let rhs = encode_stock_item(actual)
  match (lhs, rhs) {
    (JObject(a), JObject(b)) if a.length() == b.length() =>
      for i, kv in a {
        let (key, before) = kv
        let (field, after) = b[i]
        if key == field && before != after {
          return (
            "\{path}.\{key} = \{stringify_json(before, pretty=false)}",
            "\{path}.\{key} = \{stringify_json(after, pretty=false)}",
          )
        }
      }
    _ => ()
  }
  (
    "\{path} = \{stringify_json(lhs, pretty=false)}",
    "\{path} = \{stringify_json(rhs, pretty=false)}",
  )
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
        let (expected, actual) = stock_difference(
          "initial_inventory[\{i}]",
          exp,
          act,
        )
        issues.push(
          make_ext_issue(
            StockStateMismatch,
            None,
            Some(exp.id),
            expected,
            actual,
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
    if eb.added_new_boards.length() != lb.added_new_boards.length() {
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
    } else {
      for j, board in eb.added_new_boards {
        let recorded = lb.added_new_boards[j]
        if board != recorded {
          let (expected, actual) = stock_difference(
            "added_new_boards[\{j}]",
            board,
            recorded,
          )
          issues.push(
            make_ext_issue(
              StockStateMismatch,
              Some(bid),
              Some(board.id),
              expected,
              actual,
              "Ledger added board does not match external order.",
            ),
          )
          break
        }
      }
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
