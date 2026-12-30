///|
// Fixed-axis spans for rectangles known to be mutually disjoint. Keep both
// orders so an orphan sibling set is sorted only once for all candidate hosts.
priv struct StockProjection {
  by_width : Array[StockItem]
  by_height : Array[StockItem]
}

///|
fn StockProjection::new(items : Array[StockItem]) -> StockProjection {
  let by_height = items.copy()
  by_height.sort_by(fn(a, b) { b.height.compare(a.height) })
  { by_width: sibling_width_order(items), by_height, }
}

///|
// For any width threshold w a horizontal line can meet at most floor(W/w)
// rectangles of width >= w. Integrating over the other axis bounds their
// total heights. The reverse sweep also counts every wider row that must
// overlap a narrow row horizontally: those rows must stack with it.
fn minimum_cross_span(
  rows : Array[StockItem],
  span : Int32,
  transpose~ : Bool,
) -> Int64 {
  let along = fn(r : StockItem) { if transpose { r.height } else { r.width } }
  let across = fn(r : StockItem) { if transpose { r.width } else { r.height } }
  let mut total = 0L
  let mut lower = 0L
  let mut shortest = 0L
  for i, row in rows {
    let size = along(row)
    if size <= 0 || size > span || across(row) <= 0 {
      return -1L
    }
    let lanes = (span / size).to_int64()
    let length = across(row).to_int64()
    total += length
    lower = lower.max(length).max((total + lanes - 1L) / lanes)
    // Sort the height intervals by start. At most lanes overlap at a
    // time, so assigning each to a free lane partitions the prefix into
    // lanes of disjoint intervals. One must hold ceil(count/lanes) rows.
    shortest = if i == 0 { length } else { shortest.min(length) }
    lower = lower.max(shortest * ((i.to_int64() + lanes) / lanes))
  }
  let mut cursor = 0
  let mut stacked = 0L
  for i = rows.length() - 1; i >= 0; i = i - 1 {
    let size = along(rows[i])
    if size > span / 2 {
      break
    }
    while cursor < i && along(rows[cursor]) > span - size {
      stacked += across(rows[cursor]).to_int64()
      cursor += 1
    }
    lower = lower.max(stacked + across(rows[i]).to_int64())
  }
  lower
}

///|
fn StockProjection::bounds(
  self : StockProjection,
  host : StockItem,
) -> (Int32, Int32)? {
  let w = minimum_cross_span(self.by_height, host.height, transpose=true)
  let h = minimum_cross_span(self.by_width, host.width, transpose=false)
  if w < 0L || h < 0L || w > host.width.to_int64() || h > host.height.to_int64() {
    None
  } else {
    Some((w.to_int(), h.to_int()))
  }
}

///|
// A missing immediate parent is distinct both from the recorded ancestor
// and from its child. With one child, even at zero kerf, an integer-sized
// parent must extend it by at least one unit along one of the two axes.
fn missing_parent_fits(
  group : StockProjection,
  area : Int64,
  node : StockItem,
  remaining : Int64,
  known : Array[StockItem],
) -> Bool {
  guard group.bounds(node) is Some((w, h)) else { return false }
  fn fits(width : Int32, height : Int32) -> Bool {
    if (width == node.width && height == node.height) ||
      (width.to_int64() * height.to_int64()).max(area) > remaining {
      return false
    }
    for child in known {
      if width.to_int64() + child.width.to_int64() > node.width.to_int64() &&
        height.to_int64() + child.height.to_int64() > node.height.to_int64() {
        return false
      }
    }
    true
  }
  if group.by_width.length() == 1 {
    (w < node.width && fits(w + 1, h)) || (h < node.height && fits(w, h + 1))
  } else {
    fits(w, h)
  }
}

///|
// Two distinct missing parents either separate, or one contains the other.
// In the nested case the outer available leaf and the inner parent separate
// inside a box strictly smaller than the host. Extra unrecorded cuts can
// only increase these lower bounds.
fn missing_pair_fits(
  a : StockItem,
  b : StockItem,
  host : StockItem,
  remaining : Int64,
) -> Bool {
  let growth = [(0, 0), (1, 0), (0, 1)]
  for (ax, ay) in growth {
    for (bx, by) in growth {
      let expanded = ax + ay + bx + by
      if expanded == 0 {
        continue
      }
      let aw = a.width + ax
      let ah = a.height + ay
      let bw = b.width + bx
      let bh = b.height + by
      let boxes = [(aw + bw, ah.max(bh)), (aw.max(bw), ah + bh)]
      for (width, height) in boxes {
        if width > host.width || height > host.height {
          continue
        }
        if expanded == 2 {
          // Disjoint parents may fill the entire host.
          if aw.to_int64() * ah.to_int64() + bw.to_int64() * bh.to_int64() <=
            remaining {
            return true
          }
        } else if (width < host.width || height < host.height) &&
          width.to_int64() * height.to_int64() <= remaining {
          return true
        }
      }
    }
  }
  false
}

///|
// The union of full-height parents must avoid every recorded direct
// child, and can occupy at most the remaining area divided by height.
fn full_span_room(
  host : StockItem,
  known : Array[StockItem],
  remaining : Int64,
  transpose~ : Bool,
) -> Int64 {
  let along = fn(r : StockItem) { if transpose { r.height } else { r.width } }
  let span = if transpose { host.width } else { host.height }
  if span <= 0 {
    return 0L
  }
  let mut room = along(host).to_int64().min(remaining / span.to_int64())
  for child in known {
    room = room.min(along(host).to_int64() - along(child).to_int64())
  }
  room
}

///|
// Charge a group only for direct children spanning every eligible slot.
// Real placements induce a feasible assignment on each axis independently.
fn full_span_slot_conflict(
  eligible : Map[String, Array[Int32]],
  nodes : Array[(StockItem, Int64)],
  direct : Map[String, Array[StockItem]],
  transpose~ : Bool,
) -> Bool {
  let along = fn(r : StockItem) { if transpose { r.height } else { r.width } }
  let across = fn(r : StockItem) { if transpose { r.width } else { r.height } }
  let selected : Array[(String, Array[StockItem])] = []
  let smallest : Map[Int32, Int32] = Map([])
  // Each forced slot needs the two widest live leaves from distinct
  // parent groups so a carrier never competes with its own sibling.
  let widest = Array::make(nodes.length(), ("", 0L, 0L))
  for pid, slots in eligible {
    if slots.is_empty() {
      continue
    }
    let span = across(nodes[slots[0]].0)
    if span <= 0 || slots.any(i => across(nodes[i].0) != span) {
      continue
    }
    let rows = direct[pid].filter(fn(r) {
      r.status != Scrapped && across(r) == span && along(r) > 0
    })
    if !rows.is_empty() {
      selected.push((pid, rows))
      let mut live = 0L
      for row in rows {
        if row.status == Available {
          live = live.max(along(row).to_int64())
        }
        smallest[span] = smallest
          .get(span)
          .unwrap_or(MAX_DIMENSION)
          .min(along(row))
      }
      if live > 0L && slots is [slot] {
        let (leader, first, second) = widest[slot]
        widest[slot] = if live > first {
          (pid, live, first)
        } else {
          (leader, first, second.max(live))
        }
      }
    }
  }
  if selected.length() < 2 {
    return false
  }
  let capacities = nodes.map(fn(entry) {
    let (node, remaining) = entry
    let known = direct.get(node.id).unwrap_or([])
    let room = full_span_room(node, known, remaining, transpose~)
    let reserve = if known.is_empty() { 2L } else { 1L }
    (room - reserve).max(0L)
  })
  let jobs : Array[(String, Int64, Array[Int32])] = []
  for (pid, rows) in selected {
    let mut count = 0
    let mut weight = 0L
    for row in rows {
      if row.status == Consumed {
        let width = along(row).to_int64()
        let mut used = 0L
        for child in direct.get(row.id).unwrap_or([]) {
          if child.status == Available && across(child) == across(row) {
            used += along(child).to_int64()
          }
        }
        // An inner parent is strictly narrower than this carrier and
        // disjoint from its known live children. It must exceed its leaf.
        let inner = width - used.max(1L)
        if eligible[pid] is [slot] {
          let (leader, first, second) = widest[slot]
          let other = if pid == leader { second } else { first }
          // Only a forced pair can fail both nesting and separation here.
          if other > 0L && inner <= other && width + other > capacities[slot] {
            return true
          }
        }
        if inner > smallest[across(row)].to_int64() {
          continue
        }
      }
      count += 1
      weight += along(row).to_int64()
    }
    if count > 0 {
      // S + max(0, c - M) <= room implies S - M <= room - c.
      // Discount once per multi-leaf group, never once per ancestor.
      jobs.push(
        (pid, if count > 1 { weight - 1L } else { weight }, eligible[pid]),
      )
    }
  }
  if jobs.length() < 2 {
    return false
  }
  // This additional necessary test never rejects on search exhaustion.
  check_joint_history_capacity(ordered_history_groups(jobs), capacities)
  is Impossible
}

///|
// A group is counted only if one live leaf reaches both half-spans of
// every eligible slot. At most two distinct missing parents can do this:
// a parent containing two such leaves must span one axis and exceed half
// the other, leaving no room for a third. For disjoint parents, one spans
// more than half an axis, forcing the others into the opposite half-band.
// A leaf strictly over both halves cannot share with any counted group.
fn joint_missing_span_conflict(
  leaves : Array[(StockItem, String?, Int32?)],
  eligible : Map[String, Array[Int32]],
  nodes : Array[(StockItem, Int64)],
) -> Bool {
  let largest : Map[String, (Int32, Int32)] = Map([])
  for pid, slots in eligible {
    let mut w = 0
    let mut h = 0
    for slot in slots {
      w = w.max(nodes[slot].0.width)
      h = h.max(nodes[slot].0.height)
    }
    largest[pid] = (w, h)
  }
  // Track only qualifying leaves. Componentwise minima are conservative
  // lower bounds on every such leaf, even when a group has siblings.
  let large : Map[String, (Int32, Int32)] = Map([])
  for (leaf, group, _) in leaves {
    guard group is Some(pid) else { continue }
    let (w, h) = largest[pid]
    if leaf.width >= w - w / 2 && leaf.height >= h - h / 2 {
      let (x, y) = large.get(pid).unwrap_or((leaf.width, leaf.height))
      large[pid] = (x.min(leaf.width), y.min(leaf.height))
    }
  }
  // Check the strict subset separately. A smaller item may have an
  // additional slot that none of the strict groups can actually use.
  let shareable : Map[Int32, Int32] = Map([])
  let strict_slots : Map[Int32, Bool] = Map([])
  let mut strict = 0
  for pid, (x, y) in large {
    let (w, h) = largest[pid]
    let exclusive = x > w / 2 && y > h / 2
    if exclusive {
      strict += 1
    }
    for slot in eligible[pid] {
      let node = nodes[slot].0
      let can_share = x <= node.width / 2 || y <= node.height / 2
      let n = shareable.get(slot).unwrap_or(0)
      shareable[slot] = if can_share { n + 1 } else { n }
      if exclusive {
        strict_slots[slot] = true
      }
    }
  }
  // Each group beyond one per slot needs a pair. A pair uses two
  // nonexclusive groups and one slot where both might share.
  let mut pair_slots = 0
  for _, n in shareable {
    if n >= 2 {
      pair_slots += 1
    }
  }
  let pairs_needed = large.length() - shareable.length()
  strict > strict_slots.length() ||
  pairs_needed > pair_slots ||
  pairs_needed > (large.length() - strict) / 2
}

///|
// At threshold t a group demands min(S, max(0, P - t)). Count only
// slots eligible for at least one group with positive demand. Each slot
// must satisfy both the whole-board and the residual margin bounds.
fn joint_missing_area_conflict(
  leaves : Array[(StockItem, String?, Int32?)],
  totals : Map[String, Int64],
  nodes : Array[(StockItem, Int64)],
  eligible : Map[String, Array[Int32]],
) -> Bool {
  // Events store threshold, slope change and one-sided loss of supply.
  let events : Array[(Int64, Int64, Int64)] = []
  let until = Array::make(nodes.length(), 0L)
  let mut slack = 0L
  for (_, room) in nodes {
    guard checked_add_i64(slack, room) is Some(sum) else { return false }
    slack = sum
  }
  // A parent must cover its group's live area S and strictly exceed
  // every descendant. Take the larger lower bound P, never their sum.
  let parent : Map[String, Int64] = Map([])
  for (leaf, group, _) in leaves {
    guard group is Some(pid) else { continue }
    let area = stock_area(leaf) + leaf.width.min(leaf.height).to_int64()
    parent[pid] = parent.get(pid).unwrap_or(0L).max(area)
  }
  for pid, area in totals {
    if area > slack {
      return true
    }
    slack -= area
    let bound = area.max(parent[pid])
    events.push((bound - area, 1L, 0L))
    events.push((bound, -1L, 0L))
    for slot in eligible[pid] {
      until[slot] = until[slot].max(bound)
    }
  }
  let mut slope = 0L
  for i, (node, room) in nodes {
    let stop = until[i]
    let total = stock_area(node)
    let strip = node.width.min(node.height).to_int64()
    if strip <= 0L || total < room {
      return false
    }
    let rest = total - strip
    // Residual supply is (room-t)+. Ignoring recorded children gives
    // (strip-t)+ + (rest-t)+. If used < strip, the smaller envelope
    // has slopes -1, -2, -1 up to used, strip and rest respectively.
    let mut loss = (room - stop).max(0L)
    if room > rest {
      let used = total - room
      events.push((used.min(stop), -1L, 0L))
      events.push((strip.min(stop), 1L, 0L))
      loss = loss.min((strip - stop).max(0L) + (rest - stop).max(0L))
    }
    // At stop no eligible group still demands this slot. Cancel all
    // later slope changes there and remove its remaining supply once.
    events.push((room.min(rest).min(stop), 1L, loss))
    slope -= 1L
  }
  events.sort_by(fn(a, b) { a.0.compare(b.0) })
  let mut previous = 0L
  for (t, change, loss) in events {
    // Supply and demand both decrease linearly between events. Each
    // decrease, and hence their difference, fits the initial capacity.
    slack += slope * (t - previous)
    if slack < loss {
      return true
    }
    slack -= loss
    slope += change
    previous = t
  }
  false
}

///|
// Two innermost parents need disjoint margins. With only one, the
// outermost parent must also shrink from the host, costing at least its
// short side. A known direct child may already pay that outer margin.
fn missing_area_conflict(
  leaves : Array[StockItem],
  host : StockItem,
  remaining : Int64,
  outside_paid~ : Bool,
) -> Bool {
  let margins : Map[String, Int32] = Map([])
  let mut free = remaining
  for leaf in leaves {
    guard leaf.parent_stock_id is Some(pid) else { continue }
    free -= stock_area(leaf)
    if free < 0L {
      return true
    }
    margins[pid] = if margins.contains(pid) {
      0
    } else {
      leaf.width.min(leaf.height)
    }
  }
  let mut first = host.width.min(host.height)
  let mut second = first
  for _, margin in margins {
    if margin < first {
      second = first
      first = margin
    } else {
      second = second.min(margin)
    }
  }
  free < first.to_int64() + (if outside_paid { 0L } else { second.to_int64() })
}

///|
// A full-height leaf forces every ancestor here to be full-height too.
// One outermost missing parent leaves a strip outside it; multiple outer
// branches have at least two innermost parents. An innermost parent needs
// a spare strip unless several selected leaves can fill it. A known direct
// child can already account for the outside strip. Never charge per level.
fn full_span_conflict(
  ordered : Array[StockItem],
  leaves : Array[StockItem],
  host : StockItem,
  known : Array[StockItem],
  remaining : Int64,
  transpose~ : Bool,
) -> Bool {
  let along = fn(r : StockItem) { if transpose { r.height } else { r.width } }
  let across = fn(r : StockItem) { if transpose { r.width } else { r.height } }
  let span = across(host)
  let mut extra = if known.is_empty() { 2L } else { 1L }
  let mut total = 0L
  let counts : Map[String, Int32] = Map([])
  for leaf in leaves {
    if across(leaf) != span {
      continue
    }
    guard leaf.parent_stock_id is Some(pid) else { continue }
    // The widest other row is either inside this strict parent or
    // outside it, beside a parent strictly wider than this leaf.
    let other = if ordered[0].id == leaf.id { ordered[1] } else { ordered[0] }
    if along(leaf) + along(other) >= along(host) {
      return true
    }
    total += along(leaf).to_int64()
    let n = counts.get(pid).unwrap_or(0)
    if n == 1 && extra > 0L {
      extra -= 1L
    }
    counts[pid] = n + 1
  }
  if total == 0L {
    return false
  }
  total + extra > full_span_room(host, known, remaining, transpose~)
}

///|
// Rows here are mutually disjoint. Count missing edges only at live
// leaves, on the whole root or in a uniquely forced residual slot.
fn StockProjection::live_conflict(
  self : StockProjection,
  host : StockItem,
  known : Array[StockItem],
  remaining : Int64,
  by_id : Map[String, StockItem],
) -> Bool {
  if self.bounds(host) is None {
    return true
  }
  guard self.by_width.length() >= 2 &&
    host.width <= MAX_DIMENSION &&
    host.height <= MAX_DIMENSION else {
    return false
  }
  let leaves = self.by_width.filter(fn(row) {
    row.status == Available &&
    row.parent_stock_id is Some(pid) &&
    !by_id.contains(pid)
  })
  if leaves.is_empty() {
    return false
  }
  if missing_area_conflict(
      leaves,
      host,
      remaining,
      outside_paid=!known.is_empty(),
    ) ||
    full_span_conflict(
      self.by_width,
      leaves,
      host,
      known,
      remaining,
      transpose=false,
    ) ||
    full_span_conflict(
      self.by_height,
      leaves,
      host,
      known,
      remaining,
      transpose=true,
    ) {
    return true
  }
  // For any separated pair with distinct missing parents, grow each
  // leaf perpendicular to the separation axis. Full-span leaves instead
  // need one unit each along that axis, guaranteed by the checks above.
  if known.is_empty() {
    return false
  }
  // A one-unit expansion at most doubles the area. Only pairs with
  // a leaf above one quarter of the slot can fail the residual area
  // check. There are at most three such leaves, regardless of row count.
  for a in leaves {
    if stock_area(a) <= remaining / 4L {
      continue
    }
    for b in leaves {
      if a.parent_stock_id != b.parent_stock_id &&
        !missing_pair_fits(a, b, host, remaining) {
        return true
      }
    }
  }
  false
}
