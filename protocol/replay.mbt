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
