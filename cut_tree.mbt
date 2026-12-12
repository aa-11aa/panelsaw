///|
/// Look up a node by ID in a CutTree.
pub fn CutTree::find_node(self : CutTree, id : Int32) -> CutNode? {
  for node in self.nodes {
    if node.id == id {
      return Some(node)
    }
  }
  None
}

///|
/// Return all leaf nodes classified as finished parts.
pub fn CutTree::finished_part_nodes(self : CutTree) -> Array[CutNode] {
  let out : Array[CutNode] = []
  for node in self.nodes {
    match node.kind {
      FinishedPart(_, _) => out.push(node)
      _ => ()
    }
  }
  out
}

///|
/// Return all leaf nodes classified as remnants.
pub fn CutTree::remnant_nodes(self : CutTree) -> Array[CutNode] {
  let out : Array[CutNode] = []
  for node in self.nodes {
    match node.kind {
      Remnant => out.push(node)
      _ => ()
    }
  }
  out
}

///|
/// Return all internal (cut) nodes in the tree.
pub fn CutTree::internal_nodes(self : CutTree) -> Array[CutNode] {
  let out : Array[CutNode] = []
  for node in self.nodes {
    match node.kind {
      Internal(_) => out.push(node)
      _ => ()
    }
  }
  out
}

///|
/// Construct a single-root remnant CutTree for a usable rectangle (0 cuts).
pub fn CutTree::single_remnant(usable : Rect) -> CutTree {
  {
    root_id: 0,
    nodes: [
      {
        id: 0,
        parent_id: None,
        rect: usable,
        kind: Remnant,
        left_child_id: None,
        right_child_id: None,
      },
    ],
  }
}

///|
/// Construct an empty CutTree (used only for InvalidInput plans).
pub fn CutTree::empty() -> CutTree {
  { root_id: 0, nodes: [], }
}

///|
/// Format a concise human-readable summary of a CutPlan.
pub fn format_plan_summary(plan : CutPlan) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "Board: \{plan.board.width}x\{plan.board.height} mm | Strategy: \{format_strategy(plan.strategy)} | Status: \{format_status(plan.status)}\n",
  )
  buf.write_string(
    "Rules: kerf=\{plan.rules.kerf} mm, trim=(L:\{plan.rules.trim_left}, R:\{plan.rules.trim_right}, T:\{plan.rules.trim_top}, B:\{plan.rules.trim_bottom}), max_stages=\{plan.rules.max_stages}\n",
  )
  buf.write_string(
    "Stats: board=\{plan.stats.board_area} mm^2, trim=\{plan.stats.trim_loss} mm^2, parts=\{plan.stats.parts_area} mm^2, kerf=\{plan.stats.kerf_loss} mm^2, remnant=\{plan.stats.remnant_area} mm^2\n",
  )
  let sum = plan.stats.trim_loss +
    plan.stats.parts_area +
    plan.stats.kerf_loss +
    plan.stats.remnant_area
  let diff = plan.stats.board_area - sum
  buf.write_string(
    "Cuts: \{plan.stats.cut_count} | Stages used: \{plan.stats.stages_used} | Placed: \{plan.stats.placed_part_count} | Remnants: \{plan.stats.remnant_count} | Area balance diff: \{diff} mm^2\n",
  )
  if plan.cuts.length() > 0 {
    buf.write_string("Cut sequence:\n")
    for c in plan.cuts {
      buf.write_string(
        "  #\{c.step} [Stage \{c.stage}] \{format_dir(c.direction)} parent=\{c.parent_id} pos=\{c.position} kerf=\{c.kerf} -> (\{c.first_child_id}, \{c.second_child_id})\n",
      )
    }
  }
  let finished = plan.tree.finished_part_nodes()
  if finished.length() > 0 {
    buf.write_string("Finished parts:\n")
    for n in finished {
      match n.kind {
        FinishedPart(pid, rot) =>
          buf.write_string(
            "  node=\{n.id} part=\{pid} rotated=\{rot} rect=(\{n.rect.x},\{n.rect.y},\{n.rect.width}x\{n.rect.height})\n",
          )
        _ => ()
      }
    }
  }
  let remnants = plan.tree.remnant_nodes()
  if remnants.length() > 0 {
    buf.write_string("Remnants:\n")
    for n in remnants {
      buf.write_string(
        "  node=\{n.id} rect=(\{n.rect.x},\{n.rect.y},\{n.rect.width}x\{n.rect.height})\n",
      )
    }
  }
  if plan.unplaced_part_ids.length() > 0 {
    buf.write_string(
      "Unplaced parts: \{format_strings(plan.unplaced_part_ids)}\n",
    )
  }
  buf.to_string()
}
