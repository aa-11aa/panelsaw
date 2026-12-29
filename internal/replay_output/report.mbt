///|
/// A bare replay only describes the cuts. At export time the CLI and the
/// workbench still have the plan whose missing IDs the validator checked.
/// Never report fulfillment for an invalid plan, even if its own status
/// or the validation object in the input says it is complete.
fn with_delivery(
  document : @protocol.JsonVal,
  delivered : Int32?,
  missing : Array[String],
) -> @protocol.JsonVal {
  let delivery : @protocol.JsonVal = match delivered {
    None => JNull
    Some(count) =>
      JObject([
        (
          "status",
          JString(if missing.is_empty() { "complete" } else { "partial" }),
        ),
        ("delivered_part_count", JNumber(count.to_string())),
        (
          "requested_part_count",
          JNumber((count + missing.length()).to_string()),
        ),
        ("unplaced_part_ids", JArray(missing.map(fn(id) { JString(id) }))),
      ])
  }
  // Both encoders above the transport layer return a fresh object.
  match document {
    JObject(fields) => fields.push(("delivery", delivery))
    _ => ()
  }
  document
}

///|
pub fn single(
  rep : @replay.CutReplay,
  plan : @panelsaw.CutPlan,
) -> @protocol.JsonVal {
  let count = match rep.validation.recomputed_stats {
    Some(stats) if rep.is_valid && rep.validation.is_valid =>
      Some(stats.placed_part_count)
    _ => None
  }
  with_delivery(
    @protocol.encode_single_board_replay(rep),
    count,
    plan.unplaced_part_ids,
  )
}

///|
pub fn multi(
  rep : @replay.MultiBoardReplay,
  plan : @panelsaw.MultiBoardPlan,
) -> @protocol.JsonVal {
  // The batch owns the shortfall. Each assignment may itself be complete.
  let count = match rep.validation.recomputed_stats {
    Some(stats) if rep.is_valid && rep.validation.is_valid =>
      Some(stats.delivered_part_count)
    _ => None
  }
  with_delivery(
    @protocol.encode_multi_board_replay(rep),
    count,
    plan.unplaced_part_ids,
  )
}
