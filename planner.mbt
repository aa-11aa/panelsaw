///|
/// Check whether a target span fits into an available span with exact match (0 cuts)
/// or a legal guillotine cut leaving a strictly positive remnant after kerf.
fn can_fit_span(target : Int32, available : Int32, kerf : Int32) -> Bool {
  if target <= 0 || available <= 0 || target > available {
    return false
  }
  if target == available {
    return true
  }
  target.to_int64() + kerf.to_int64() < available.to_int64()
}

///|
/// Remaining span after placing `target` into `available` with `kerf`.
/// Assumes `can_fit_span(target, available, kerf)` is true.
fn remaining_after_fit(
  target : Int32,
  available : Int32,
  kerf : Int32,
) -> Int32 {
  if target == available {
    0
  } else {
    available - target - kerf
  }
}

///|
/// Internal representation of a planned part cell inside a strip.
priv struct PlannedCell {
  part_id : String
  rotated : Bool
  primary_span : Int32
  secondary_span : Int32
  mut node_id : Int32
}

///|
/// Internal representation of a planned Stage-1 strip.
priv struct PlannedStrip {
  primary_span : Int32
  mut remaining_secondary : Int32
  cells : Array[PlannedCell]
  mut node_id : Int32
  mut rect : Rect
}

///|
fn PlannedStrip::place(
  self : PlannedStrip,
  id : String,
  orientation : (Int32, Int32, Bool),
  kerf : Int32,
) -> Unit {
  let (primary, secondary, rotated) = orientation
  self.cells.push({
    part_id: id,
    rotated,
    primary_span: primary,
    secondary_span: secondary,
    node_id: -1,
  })
  self.remaining_secondary = remaining_after_fit(
    secondary,
    self.remaining_secondary,
    kerf,
  )
}

///|
/// Sort a copy of parts deterministically for Strategy A (VerticalFirst):
/// width descending, then height descending, then id ascending.
fn sort_parts_vertical_first(parts : Array[Part]) -> Array[Part] {
  let sorted = parts.copy()
  sorted.sort_by(fn(a, b) {
    if a.width != b.width {
      b.width.compare(a.width)
    } else if a.height != b.height {
      b.height.compare(a.height)
    } else {
      a.id.compare(b.id)
    }
  })
  sorted
}

///|
/// Sort a copy of parts deterministically for Strategy B (HorizontalFirst):
/// height descending, then width descending, then id ascending.
fn sort_parts_horizontal_first(parts : Array[Part]) -> Array[Part] {
  let sorted = parts.copy()
  sorted.sort_by(fn(a, b) {
    if a.height != b.height {
      b.height.compare(a.height)
    } else if a.width != b.width {
      b.width.compare(a.width)
    } else {
      a.id.compare(b.id)
    }
  })
  sorted
}

///|
/// Candidate orientations for a part in (primary_span, secondary_span, rotated) coordinates.
/// For VerticalFirst: primary = width, secondary = height.
/// For HorizontalFirst: primary = height, secondary = width.
fn candidate_orientations(
  part : Part,
  strategy : PlanStrategy,
) -> Array[(Int32, Int32, Bool)] {
  let cands : Array[(Int32, Int32, Bool)] = []
  match strategy {
    VerticalFirst => {
      cands.push((part.width, part.height, false))
      if part.allow_rotate && part.width != part.height {
        cands.push((part.height, part.width, true))
      }
    }
    HorizontalFirst => {
      cands.push((part.height, part.width, false))
      if part.allow_rotate && part.width != part.height {
        cands.push((part.width, part.height, true))
      }
    }
  }
  cands
}

///|
/// Internal planner builder state (completely separate from the independent validator).
priv struct PlannerBuilder {
  nodes : Array[CutNode]
  cuts : Array[Cut]
  mut next_node_id : Int32
  mut last_dir : CutDirection?
  mut cur_stage : Int32
  mut kerf_loss : Int64
}

///|
fn PlannerBuilder::new(usable : Rect) -> PlannerBuilder {
  let root : CutNode = {
    id: 0,
    parent_id: None,
    rect: usable,
    kind: Remnant,
    left_child_id: None,
    right_child_id: None,
  }
  {
    nodes: [root],
    cuts: [],
    next_node_id: 1,
    last_dir: None,
    cur_stage: 0,
    kerf_loss: 0L,
  }
}

///|
fn PlannerBuilder::split_node(
  self : PlannerBuilder,
  parent_id : Int32,
  direction : CutDirection,
  position : Int32,
  kerf : Int32,
) -> (Int32, Rect, Int32, Rect) {
  let parent = self.nodes[parent_id]
  let c1_id = self.next_node_id
  let c2_id = self.next_node_id + 1
  self.next_node_id = self.next_node_id + 2

  let (r1, r2, cut_kerf_area) = match direction {
    Vertical => {
      let left : Rect = {
        x: parent.rect.x,
        y: parent.rect.y,
        width: position,
        height: parent.rect.height,
      }
      let right : Rect = {
        x: parent.rect.x + position + kerf,
        y: parent.rect.y,
        width: parent.rect.width - position - kerf,
        height: parent.rect.height,
      }
      (left, right, kerf.to_int64() * parent.rect.height.to_int64())
    }
    Horizontal => {
      let top : Rect = {
        x: parent.rect.x,
        y: parent.rect.y,
        width: parent.rect.width,
        height: position,
      }
      let bottom : Rect = {
        x: parent.rect.x,
        y: parent.rect.y + position + kerf,
        width: parent.rect.width,
        height: parent.rect.height - position - kerf,
      }
      (top, bottom, kerf.to_int64() * parent.rect.width.to_int64())
    }
  }

  let stage = match self.last_dir {
    None => 1
    Some(prev) =>
      if prev == direction {
        self.cur_stage
      } else {
        self.cur_stage + 1
      }
  }
  self.last_dir = Some(direction)
  self.cur_stage = stage
  let step = self.cuts.length() + 1

  self.cuts.push({
    step,
    parent_id,
    direction,
    position,
    kerf,
    first_child_id: c1_id,
    second_child_id: c2_id,
    stage,
  })
  self.kerf_loss = self.kerf_loss + cut_kerf_area

  self.nodes[parent_id] = {
    id: parent.id,
    parent_id: parent.parent_id,
    rect: parent.rect,
    kind: Internal(step),
    left_child_id: Some(c1_id),
    right_child_id: Some(c2_id),
  }
  self.nodes.push({
    id: c1_id,
    parent_id: Some(parent_id),
    rect: r1,
    kind: Remnant,
    left_child_id: None,
    right_child_id: None,
  })
  self.nodes.push({
    id: c2_id,
    parent_id: Some(parent_id),
    rect: r2,
    kind: Remnant,
    left_child_id: None,
    right_child_id: None,
  })
  (c1_id, r1, c2_id, r2)
}

///|
fn PlannerBuilder::mark_finished(
  self : PlannerBuilder,
  node_id : Int32,
  part_id : String,
  rotated : Bool,
) -> Unit {
  let n = self.nodes[node_id]
  self.nodes[node_id] = {
    id: n.id,
    parent_id: n.parent_id,
    rect: n.rect,
    kind: FinishedPart(part_id, rotated),
    left_child_id: None,
    right_child_id: None,
  }
}

///|
/// Select the narrowest legal trim, then the smallest remaining secondary span.
/// The caller decides whether the direction change fits the stage budget.
fn try_trimmed_placement(
  strips : Array[PlannedStrip],
  part_id : String,
  candidates : Array[(Int32, Int32, Bool)],
  kerf : Int32,
) -> Bool {
  let mut best : (PlannedStrip, Int32, Int32, Bool)? = None
  let mut best_waste = MAX_DIMENSION + 1
  let mut best_remaining = MAX_DIMENSION + 1
  for strip in strips {
    for candidate in candidates {
      let (primary, secondary, rotated) = candidate
      if primary < strip.primary_span &&
        can_fit_span(primary, strip.primary_span, kerf) &&
        can_fit_span(secondary, strip.remaining_secondary, kerf) {
        let waste = strip.primary_span - primary
        let remaining = remaining_after_fit(
          secondary,
          strip.remaining_secondary,
          kerf,
        )
        if waste < best_waste ||
          (waste == best_waste && remaining < best_remaining) {
          best = Some((strip, primary, secondary, rotated))
          best_waste = waste
          best_remaining = remaining
        }
      }
    }
  }
  guard best is Some((strip, primary, secondary, rotated)) else { return false }
  strip.place(part_id, (primary, secondary, rotated), kerf)
  true
}

///|
/// A strip holding n pieces uses n-1 internal kerfs. Charge one kerf to
/// each piece, then remove the last one when checking a strip's outside cut.
/// Keeping the first piece on the left removes symmetric assignments.
fn split_fixed_spans(
  lengths : Array[Int32],
  room : Int32,
  kerf : Int32,
) -> Array[Bool]? {
  let capacity = room + kerf
  let mut total = 0
  for span in lengths {
    total += span + kerf
    // The running sum is bounded by three validated dimensions plus kerfs.
    if span > room || total > 2 * capacity {
      return None
    }
  }
  let reachable = [0]
  let last : Map[Int32, Int32] = Map([])
  let mut budget = 65_536
  for i in 1..<lengths.length() {
    let cost = lengths[i] + kerf
    // Only extend sums from earlier pieces. Each predecessor is written once.
    for j = reachable.length() - 1; j >= 0; j = j - 1 {
      if budget == 0 {
        return None
      }
      budget -= 1
      let right = reachable[j] + cost
      if right > capacity || last.contains(right) {
        continue
      }
      last[right] = i
      if can_fit_span(right - kerf, room, kerf) &&
        can_fit_span(total - right - kerf, room, kerf) {
        let selected = Array::make(lengths.length(), false)
        let mut rest = right
        while rest > 0 {
          let item = last[rest]
          selected[item] = true
          rest -= lengths[item] + kerf
        }
        return Some(selected)
      }
      reachable.push(right)
    }
  }
  None
}

///|
/// Reassign only when a complete split is known. A failed search leaves
/// the original placements and the order of outstanding IDs untouched.
fn repack_pair(
  strips : Array[PlannedStrip],
  parts : Array[Part],
  strategy : PlanStrategy,
  room : Int32,
  kerf : Int32,
) -> Bool {
  guard strips is [a, b] && a.primary_span == b.primary_span else {
    return false
  }
  let lengths = []
  for part in parts {
    let (width, length) = match strategy {
      VerticalFirst => (part.width, part.height)
      HorizontalFirst => (part.height, part.width)
    }
    if part.allow_rotate || width != a.primary_span {
      return false
    }
    lengths.push(length)
  }
  guard split_fixed_spans(lengths, room, kerf) is Some(right) else {
    return false
  }
  for strip in strips {
    strip.cells.clear()
    strip.remaining_secondary = room
  }
  for i, part in parts {
    let strip = if right[i] { b } else { a }
    strip.place(part.id, (strip.primary_span, lengths[i], false), kerf)
  }
  true
}

///|
/// Track successful pair searches across all stock candidates in a sequence.
/// Even a candidate discarded by BestFit can affect which board wins.
priv struct PairSearch {
  enabled : Bool
  mut used : Bool
}

///|
/// Plan staged guillotine cuts for a single board using the chosen deterministic strategy.
pub fn plan_cuts(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
  strategy : PlanStrategy,
) -> CutPlan {
  plan_cuts_with_pairs(board, rules, parts, strategy, {
    enabled: true,
    used: false,
  })
}

///|
fn plan_cuts_with_pairs(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
  strategy : PlanStrategy,
  pairs : PairSearch,
) -> CutPlan {
  let input_issues = validate_problem(board, rules, parts)
  if input_issues.length() > 0 {
    return {
      board,
      rules,
      strategy,
      status: InvalidInput,
      cuts: [],
      tree: CutTree::empty(),
      unplaced_part_ids: parts.map(fn(p) { p.id }),
      stats: empty_stats(),
      input_issues,
    }
  }

  let usable = match compute_usable_rect(board, rules) {
    Some(r) => r
    None =>
      return {
        board,
        rules,
        strategy,
        status: InvalidInput,
        cuts: [],
        tree: CutTree::empty(),
        unplaced_part_ids: parts.map(fn(p) { p.id }),
        stats: empty_stats(),
        input_issues: [
          make_issue(
            EmptyUsableArea,
            "usable width > 0 and usable height > 0",
            "empty",
            "Usable area after trim is empty.",
          ),
        ],
      }
  }

  let sorted_parts = match strategy {
    VerticalFirst => sort_parts_vertical_first(parts)
    HorizontalFirst => sort_parts_horizontal_first(parts)
  }
  let original = plan_sorted(
    board, rules, strategy, usable, sorted_parts, false, pairs,
  )
  // The first orientation fixes the strip span. Try its alternative once,
  // without changing part order, strip direction or permitted cutting stages.
  if original.status == Partial &&
    can_rotate_start(sorted_parts, usable, rules.kerf) {
    let retry = plan_sorted(
      board, rules, strategy, usable, sorted_parts, true, pairs,
    )
    if retry.status == Complete {
      return retry
    }
  }
  original
}

///|
/// A retry can differ only when both orientations of the first part fit.
fn can_rotate_start(parts : Array[Part], usable : Rect, kerf : Int32) -> Bool {
  guard parts is [first, ..] else { return false }
  first.allow_rotate &&
  first.width != first.height &&
  can_fit_span(first.width, usable.width, kerf) &&
  can_fit_span(first.height, usable.height, kerf) &&
  can_fit_span(first.height, usable.width, kerf) &&
  can_fit_span(first.width, usable.height, kerf)
}

///|
fn plan_sorted(
  board : Board,
  rules : CutRules,
  strategy : PlanStrategy,
  usable : Rect,
  sorted_parts : Array[Part],
  rotate_first : Bool,
  pairs : PairSearch,
) -> CutPlan {
  let (primary_dir, secondary_dir, board_primary, board_secondary) = match
    strategy {
    VerticalFirst => (Vertical, Horizontal, usable.width, usable.height)
    HorizontalFirst => (Horizontal, Vertical, usable.height, usable.width)
  }

  let kerf = rules.kerf
  let allow_stage3 = rules.max_stages == 3
  let strips : Array[PlannedStrip] = []
  let mut remaining_primary = board_primary
  let unplaced : Array[String] = []
  let deferred : Array[Part] = []
  let mut placed_count = 0

  for index, part in sorted_parts {
    let orientations = candidate_orientations(part, strategy)
    let cands = if rotate_first && index == 0 {
      orientations.rev()
    } else {
      orientations
    }

    // 1. Try exact primary-span match in an existing strip (no Stage 3 cut needed),
    //    choosing the strip with minimum remaining secondary span after placement.
    let mut best_exact_strip = -1
    let mut best_exact_rem_sec = MAX_DIMENSION + 1
    let mut best_exact_cand : (Int32, Int32, Bool)? = None

    for si = 0; si < strips.length(); si = si + 1 {
      let strip = strips[si]
      for cand in cands {
        let (p_span, s_span, rot) = cand
        if p_span == strip.primary_span &&
          can_fit_span(s_span, strip.remaining_secondary, kerf) {
          let rem_after = remaining_after_fit(
            s_span,
            strip.remaining_secondary,
            kerf,
          )
          if rem_after < best_exact_rem_sec {
            best_exact_rem_sec = rem_after
            best_exact_strip = si
            best_exact_cand = Some((p_span, s_span, rot))
          }
        }
      }
    }

    if best_exact_strip >= 0 {
      match best_exact_cand {
        Some(orientation) => {
          strips[best_exact_strip].place(part.id, orientation, kerf)
          placed_count = placed_count + 1
          continue
        }
        None => ()
      }
    }

    // 2. Three stages always leave room for a final trimming pass.
    if allow_stage3 && try_trimmed_placement(strips, part.id, cands, kerf) {
      placed_count = placed_count + 1
      continue
    }

    // 3. Otherwise, open a new Stage-1 strip from remaining board primary span.
    let mut opened = false
    for cand in cands {
      let (p_span, s_span, _) = cand
      if can_fit_span(p_span, remaining_primary, kerf) &&
        can_fit_span(s_span, board_secondary, kerf) {
        let strip : PlannedStrip = {
          primary_span: p_span,
          remaining_secondary: board_secondary,
          cells: [],
          node_id: -1,
          rect: usable,
        }
        strip.place(part.id, cand, kerf)
        strips.push(strip)
        remaining_primary = remaining_after_fit(p_span, remaining_primary, kerf)
        placed_count = placed_count + 1
        opened = true
        break
      }
    }

    if !opened {
      if !allow_stage3 && strips is [only] && only.primary_span == board_primary {
        // No strip cut was needed or can be added. Reserve room for all exact
        // matches (including rotated ones) before trying narrower cells.
        deferred.push(part)
      } else {
        unplaced.push(part.id)
      }
    }
  }

  // A full-span strip uses only secondary cuts followed by primary trims.
  for part in deferred {
    let candidates = candidate_orientations(part, strategy)
    if try_trimmed_placement(strips, part.id, candidates, kerf) {
      placed_count = placed_count + 1
    } else {
      unplaced.push(part.id)
    }
  }

  if pairs.enabled &&
    !unplaced.is_empty() &&
    repack_pair(strips, sorted_parts, strategy, board_secondary, kerf) {
    pairs.used = true
    placed_count = sorted_parts.length()
    unplaced.clear()
  }
  let b_area = board_area(board)
  let u_area = rect_area(usable)
  let t_loss = compute_trim_loss(board, usable)

  // No parts could be placed by this strategy.
  if placed_count == 0 {
    return {
      board,
      rules,
      strategy,
      status: NoPlanFound,
      cuts: [],
      tree: CutTree::single_remnant(usable),
      unplaced_part_ids: unplaced,
      stats: {
        board_area: b_area,
        usable_area: u_area,
        trim_loss: t_loss,
        parts_area: 0L,
        kerf_loss: 0L,
        remnant_area: u_area,
        cut_count: 0,
        stages_used: 0,
        placed_part_count: 0,
        remnant_count: 1,
      },
      input_issues: [],
    }
  }

  // Emit real guillotine cuts stage-by-stage: Phase 1 -> Phase 2 -> Phase 3.
  let builder = PlannerBuilder::new(usable)

  // Phase 1: Split usable board into strips along primary_dir.
  let mut cur_board_node = 0
  let mut cur_board_rect = usable
  for strip in strips {
    let cur_p_span = match primary_dir {
      Vertical => cur_board_rect.width
      Horizontal => cur_board_rect.height
    }
    if strip.primary_span == cur_p_span {
      strip.node_id = cur_board_node
      strip.rect = cur_board_rect
    } else {
      let (c1, r1, c2, r2) = builder.split_node(
        cur_board_node,
        primary_dir,
        strip.primary_span,
        kerf,
      )
      strip.node_id = c1
      strip.rect = r1
      cur_board_node = c2
      cur_board_rect = r2
    }
  }

  // Phase 2: Split each strip into row/column cells along secondary_dir.
  for strip in strips {
    let mut cur_strip_node = strip.node_id
    let mut cur_strip_rect = strip.rect
    for cell in strip.cells {
      let cur_s_span = match secondary_dir {
        Vertical => cur_strip_rect.width
        Horizontal => cur_strip_rect.height
      }
      if cell.secondary_span == cur_s_span {
        cell.node_id = cur_strip_node
      } else {
        let (c1, _, c2, r2) = builder.split_node(
          cur_strip_node,
          secondary_dir,
          cell.secondary_span,
          kerf,
        )
        cell.node_id = c1
        cur_strip_node = c2
        cur_strip_rect = r2
      }
    }
  }

  // Phase 3: Trim narrower cells and classify finished leaves. Without any
  // phase-1 cut these trims belong to actual cutting stage 2.
  for strip in strips {
    for cell in strip.cells {
      if cell.primary_span == strip.primary_span {
        builder.mark_finished(cell.node_id, cell.part_id, cell.rotated)
      } else {
        let (c1, _, _, _) = builder.split_node(
          cell.node_id,
          primary_dir,
          cell.primary_span,
          kerf,
        )
        builder.mark_finished(c1, cell.part_id, cell.rotated)
      }
    }
  }

  let mut parts_area_sum = 0L
  let mut remnant_area_sum = 0L
  let mut remnant_cnt = 0
  for n in builder.nodes {
    match n.kind {
      FinishedPart(_, _) => parts_area_sum = parts_area_sum + rect_area(n.rect)
      Remnant => {
        remnant_area_sum = remnant_area_sum + rect_area(n.rect)
        remnant_cnt = remnant_cnt + 1
      }
      Internal(_) => ()
    }
  }

  let status = if unplaced.length() == 0 { Complete } else { Partial }
  let stats : PlanStats = {
    board_area: b_area,
    usable_area: u_area,
    trim_loss: t_loss,
    parts_area: parts_area_sum,
    kerf_loss: builder.kerf_loss,
    remnant_area: remnant_area_sum,
    cut_count: builder.cuts.length(),
    stages_used: builder.cur_stage,
    placed_part_count: placed_count,
    remnant_count: remnant_cnt,
  }

  {
    board,
    rules,
    strategy,
    status,
    cuts: builder.cuts,
    tree: { root_id: 0, nodes: builder.nodes, },
    unplaced_part_ids: unplaced,
    stats,
    input_issues: [],
  }
}

///|
/// Convenience wrapper for Strategy A (VerticalFirst).
pub fn plan_vertical_first(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
) -> CutPlan {
  plan_cuts(board, rules, parts, VerticalFirst)
}

///|
/// Convenience wrapper for Strategy B (HorizontalFirst).
pub fn plan_horizontal_first(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
) -> CutPlan {
  plan_cuts(board, rules, parts, HorizontalFirst)
}
