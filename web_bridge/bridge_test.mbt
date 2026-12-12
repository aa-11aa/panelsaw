///|
fn call_via_u16_abi(op : Int32, input : String) -> String {
  @web_bridge.in_reset()
  for i = 0; i < input.length(); i = i + 1 {
    @web_bridge.in_push_u16(input.code_unit_at(i).to_int())
  }
  let n = @web_bridge.run_op(op)
  let sb = StringBuilder(capacity=n)
  for i = 0; i < n; i = i + 1 {
    sb.write_char(@web_bridge.out_get_u16(i).unsafe_to_char())
  }
  sb.to_string()
}

///|
test "web_bridge: UTF-16 ABI single-board plan, Chinese preservation, and invalid op handling" {
  let req =
    #|{"schema_version":1,"kind":"single_board_order","board":{"width":1000,"height":600},"rules":{"kerf":3,"max_stages":3},"parts":[{"id":"门板P1","width":600,"height":300,"allow_rotate":false},{"id":"P2","width":400,"height":290,"allow_rotate":false},{"id":"P3","width":390,"height":590,"allow_rotate":false}]}
  let out = call_via_u16_abi(1, req)
  assert_true(out.contains("\"ok\": true"))
  assert_true(out.contains("门板P1"))
  assert_true(out.contains("\"stages_used\": 3"))
  assert_true(out.contains("<svg"))

  let bad = call_via_u16_abi(999, "{}")
  assert_true(bad.contains("\"ok\": false"))
  assert_true(bad.contains("UnknownOp"))
}

///|
test "web_bridge: cross-batch early abort when P1 width=3000 reports skipped batches and null recommendation" {
  let req =
    #|{"schema_version":1,"kind":"cross_batch_order","initial_inventory":[{"id":"B-NEW-1","kind":"new_board","origin_board_id":"B-NEW-1","source_batch_id":"INITIAL","source_node_id":null,"parent_stock_id":null,"width":1000,"height":500,"material":"OAK","thickness":18,"grain":"none","status":"available","is_trimmed":false}],"batches":[{"added_new_boards":[],"order":{"batch_id":"XB-1","parts":[{"id":"P1","width":3000,"height":500,"allow_rotate":false,"material":"OAK","thickness":18,"grain":"none"}],"rules":{"kerf":3,"max_stages":2},"remnant_trim":{"mode":"no_retrim"},"recovery":{"min_width":100,"min_height":100,"min_area":"0","allow_swap_dimensions":false}}},{"added_new_boards":[],"order":{"batch_id":"XB-2","parts":[{"id":"P2","width":300,"height":500,"allow_rotate":false,"material":"OAK","thickness":18,"grain":"none"}],"rules":{"kerf":3,"max_stages":2},"remnant_trim":{"mode":"no_retrim"},"recovery":{"min_width":100,"min_height":100,"min_area":"0","allow_swap_dimensions":false}}}]}
  let out = call_via_u16_abi(8, req)
  assert_true(out.contains("\"ok\": true"))
  assert_true(out.contains("\"best_strategy_id\": null"))
  assert_true(out.contains("\"planned_batch_count\": 2"))
  assert_true(out.contains("\"executed_batch_count\": 1"))
  assert_true(out.contains("\"aborted\": true"))
  assert_true(out.contains("\"failed_batch_id\": \"XB-1\""))
  assert_true(out.contains("\"XB-2\""))
}
