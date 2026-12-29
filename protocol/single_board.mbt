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
