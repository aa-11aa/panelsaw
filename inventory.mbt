///|
/// Safe upper bound for non-negative cumulative area sums (mm^2), safely below Int64::max_value.
pub const MAX_SAFE_AREA : Int64 = 9_000_000_000_000_000_000L

///|
/// Overflow-safe addition for non-negative Int64 area accumulators.
/// Returns None if either operand is negative or the sum exceeds MAX_SAFE_AREA.
pub fn checked_add_i64(a : Int64, b : Int64) -> Int64? {
  if a < 0L || b < 0L || a > MAX_SAFE_AREA || b > MAX_SAFE_AREA {
    return None
  }
  if a > MAX_SAFE_AREA - b {
    return None
  }
  Some(a + b)
}

///|
/// Overflow-safe summation over an array of non-negative Int64 values.
pub fn checked_add_many_i64(values : Array[Int64]) -> Int64? {
  let mut acc = 0L
  for v in values {
    match checked_add_i64(acc, v) {
      Some(next) => acc = next
      None => return None
    }
  }
  Some(acc)
}

///|
/// Overflow-safe multiplication for non-negative Int64 quantities.
/// Returns None if either operand is negative or the product exceeds MAX_SAFE_AREA.
pub fn checked_mul_i64(a : Int64, b : Int64) -> Int64? {
  if a < 0L || b < 0L || a > MAX_SAFE_AREA || b > MAX_SAFE_AREA {
    return None
  }
  if a == 0L || b == 0L {
    return Some(0L)
  }
  if a > MAX_SAFE_AREA / b {
    return None
  }
  Some(a * b)
}

///|
/// Overflow-safe integer utilization in basis points [0, 10_000]: floor(delivered * 10_000 / total).
/// Returns None on negative inputs, non-positive total, delivered > total, or intermediate overflow.
pub fn checked_util_bps(delivered : Int64, total : Int64) -> Int64? {
  if delivered < 0L || total <= 0L || delivered > total {
    return None
  }
  match checked_mul_i64(delivered, 10_000L) {
    Some(scaled) => Some(scaled / total)
    None => None
  }
}

///|
/// Exact area of a StockItem in mm^2 (promoted to Int64 before multiplication).
pub fn stock_area(item : StockItem) -> Int64 {
  item.width.to_int64() * item.height.to_int64()
}

///|
// The incoming rows are sorted by descending width. As the second width
// increases, the set of eligible first widths grows monotonically. Keep
// two tallest distinct rows so a stock item never conflicts with itself.
fn sibling_axis_conflict(
  rows : Array[StockItem],
  parent : StockItem,
) -> (String, String)? {
  let mut cursor = 0
  let mut tallest = -1
  let mut second = -1
  for i = rows.length() - 1; i >= 0; i = i - 1 {
    while cursor < rows.length() &&
          rows[cursor].width.to_int64() + rows[i].width.to_int64() >
          parent.width.to_int64() {
      if tallest < 0 || rows[cursor].height > rows[tallest].height {
        second = tallest
        tallest = cursor
      } else if second < 0 || rows[cursor].height > rows[second].height {
        second = cursor
      }
      cursor = cursor + 1
    }
    let other = if tallest == i { second } else { tallest }
    if other >= 0 &&
      rows[other].height.to_int64() + rows[i].height.to_int64() >
      parent.height.to_int64() {
      return Some((rows[i].id, rows[other].id))
    }
  }
  None
}

///|
fn sibling_width_order(children : Array[StockItem]) -> Array[StockItem] {
  let rows = children.copy()
  rows.sort_by(fn(a, b) {
    if a.width == b.width {
      a.id.compare(b.id)
    } else {
      b.width.compare(a.width)
    }
  })
  rows
}

///|
priv enum HistoryCapacity {
  Fits
  Impossible
  Unresolved
}

///|
fn joint_history_fits(
  groups : Array[(Int64, Array[Int32])],
  capacities : Array[Int64],
  index : Int32,
  budget : Array[Int32],
) -> HistoryCapacity {
  if index == groups.length() {
    return Fits
  }
  if budget[0] <= 0 {
    return Unresolved
  }
  budget[0] = budget[0] - 1
  let (area, candidates) = groups[index]
  for candidate in candidates {
    if capacities[candidate] >= area {
      capacities[candidate] = capacities[candidate] - area
      let fits = joint_history_fits(groups, capacities, index + 1, budget)
      capacities[candidate] = capacities[candidate] + area
      match fits {
        Fits => return Fits
        Unresolved => return Unresolved
        Impossible => ()
      }
    }
  }
  Impossible
}

///|
// Necessary count bound for each sampled size threshold, using the union
// of eligible slots for the groups at least that large. Count is saturated
// at the demand, so very large residual areas cannot overflow the sum.
fn history_threshold_conflict(
  groups : Array[(Int64, Array[Int32])],
  capacities : Array[Int64],
) -> Bool {
  let eligible : Map[Int32, Bool] = Map([])
  let mut checks = 0
  for index, group in groups {
    let (area, candidates) = group
    for slot in candidates {
      eligible[slot] = true
    }
    if area <= 0L ||
      (index + 1 < groups.length() && groups[index + 1].0 == area) {
      continue
    }
    if checks >= 128 {
      continue
    }
    checks = checks + 1
    let demand = (index + 1).to_int64()
    let mut slots = 0L
    for slot, _ in eligible {
      let count = capacities[slot] / area
      if count >= demand - slots {
        slots = demand
        break
      }
      slots = slots + count
    }
    if slots < demand {
      return true
    }
  }
  false
}

///|
fn greedy_history_fits(
  groups : Array[(Int64, Array[Int32])],
  capacities : Array[Int64],
  spread~ : Bool = false,
) -> Bool {
  // Every pass must place all groups without exceeding any eligible slot.
  let remaining = capacities.copy()
  for (area, candidates) in groups {
    let mut best = -1
    for candidate in candidates {
      if remaining[candidate] >= area &&
        (
          best < 0 ||
          (spread && remaining[candidate] > remaining[best]) ||
          (!spread && remaining[candidate] < remaining[best])
        ) {
        best = candidate
      }
    }
    if best < 0 {
      return false
    }
    remaining[best] = remaining[best] - area
  }
  true
}

///|
// A tight packing of the first few groups can strand a later one. Retry
// from untouched capacities, preferring the slot with most room instead.
fn constructive_history_fits(
  groups : Array[(Int64, Array[Int32])],
  capacities : Array[Int64],
) -> Bool {
  if greedy_history_fits(groups, capacities) ||
    greedy_history_fits(groups, capacities, spread=true) {
    return true
  }
  // Both choices can strand a smaller group that has only one eligible
  // slot. Reserve those groups first, preserving order within each set.
  // Keep empty candidate lists: they must still cause placement to fail.
  let reserved = groups.filter(g => g.1.length() == 1)
  if reserved.is_empty() || reserved.length() == groups.length() {
    return false
  }
  for group in groups {
    if group.1.length() != 1 {
      reserved.push(group)
    }
  }
  greedy_history_fits(reserved, capacities)
}

///|
fn ordered_history_groups(
  named_groups : Array[(String, Int64, Array[Int32])],
) -> Array[(Int64, Array[Int32])] {
  named_groups.sort_by(fn(a, b) {
    if a.1 != b.1 {
      b.1.compare(a.1)
    } else if a.2.length() != b.2.length() {
      a.2.length().compare(b.2.length())
    } else {
      a.0.compare(b.0)
    }
  })
  named_groups.map(fn(entry) { (entry.1, entry.2) })
}

///|
fn check_joint_history_capacity(
  groups : Array[(Int64, Array[Int32])],
  capacities : Array[Int64],
) -> HistoryCapacity {
  if history_threshold_conflict(groups, capacities) {
    return Impossible
  }
  if constructive_history_fits(groups, capacities) {
    return Fits
  }
  if groups.length() > 20 {
    return Unresolved
  }
  joint_history_fits(groups, capacities, 0, [10000])
}

///|
priv struct HistoricalFootprint {
  id : String
  area : Int64
  width : Int32
  height : Int32
  carrier_area : Int64
  carrier_width : Int32
  carrier_height : Int32
  carriers : Array[(Int64, Int32, Int32)]
  slot : Int32?
  slots : Array[Int32]
}

///|
// Along a lineage both fixed-axis dimensions are non-increasing. After
// sorting by increasing width (then height), a strictly decreasing height
// subsequence is therefore disjoint, even when the parent links are missing.
// Prefix maxima in a Fenwick tree give the heaviest such subsequence.
fn historical_antichain_exceeds(
  rows : Array[StockItem],
  capacity : Int64,
) -> Bool {
  if rows.length() < 2 || capacity < 0L {
    return false
  }
  let sorted = rows.copy()
  sorted.sort_by(fn(a, b) {
    if a.width == b.width {
      a.height.compare(b.height)
    } else {
      a.width.compare(b.width)
    }
  })
  let heights = sorted.map(fn(row) { row.height })
  heights.sort_by(fn(a, b) { b.compare(a) })
  let rank : Map[Int32, Int32] = Map([])
  for i, h in heights {
    rank[h] = i + 1
  }
  let best = Array::make(rows.length() + 1, 0L)
  for row in sorted {
    let area = stock_area(row)
    if area <= 0L {
      continue
    }
    let pos = rank[row.height]
    let mut prefix = 0L
    let mut i = pos - 1
    while i > 0 {
      prefix = prefix.max(best[i])
      i = i - (i & -i)
    }
    if area > capacity - prefix {
      return true
    }
    let next = prefix + area
    i = pos
    while i < best.length() {
      best[i] = best[i].max(next)
      i = i + (i & -i)
    }
  }
  false
}

///|
// Sweep t downward. A group occupies the interval carrier < t <= size.
// Every two simultaneously active groups are unable to contain one another.
// Removal events precede additions at equal t because the lower end is open.
fn historical_threshold_capacity(
  groups : Array[HistoricalFootprint],
  capacities : Array[Int64],
  limit : Int64,
  dimension : (HistoricalFootprint) -> (Int64, Int64),
  search_budget : Array[Int32],
  assignment_budget : Array[Int64],
  inspect_slots : Bool,
) -> HistoryCapacity {
  let events : Array[(Int64, Bool, Int32)] = []
  for index, group in groups {
    let (size, carrier) = dimension(group)
    if group.area > 0L && size > carrier {
      events.push((size, true, index))
      events.push((carrier, false, index))
    }
  }
  events.sort_by(fn(a, b) {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else if a.1 != b.1 {
      if a.1 {
        1
      } else {
        -1
      }
    } else {
      a.2.compare(b.2)
    }
  })
  let active : Map[Int32, Bool] = Map([])
  let slot_refs : Map[Int32, Int32] = Map([])
  let mut area = 0L
  let mut slot_area = 0L
  let mut slot_overflow = false
  let mut active_edges = 0L
  let mut unresolved = false
  let mut added = false
  for event_index, event in events {
    let (threshold, start, index) = event
    let group = groups[index]
    if start {
      if group.area > limit - area {
        return Impossible
      }
      area = area + group.area
      active_edges = active_edges + group.slots.length().to_int64()
      active[index] = true
      added = true
    } else {
      area = area - group.area
      active_edges = active_edges - group.slots.length().to_int64()
      active.remove(index)
    }
    if !inspect_slots {
      continue
    }
    for slot in group.slots {
      let count = slot_refs.get(slot).unwrap_or(0)
      if start {
        if count == 0 && !slot_overflow {
          match checked_add_i64(slot_area, capacities[slot]) {
            Some(next) => slot_area = next
            None => slot_overflow = true
          }
        }
        slot_refs[slot] = count + 1
      } else if count == 1 {
        if !slot_overflow {
          slot_area = slot_area - capacities[slot]
        }
        slot_refs.remove(slot)
      } else {
        slot_refs[slot] = count - 1
      }
    }
    if event_index + 1 < events.length() &&
      events[event_index + 1].0 == threshold {
      continue
    }
    if added && !slot_overflow && area > slot_area {
      return Impossible
    }
    // An upcoming addition only extends this set. Check the larger set
    // before the next removal instead of repeating the assignment work.
    if event_index + 1 < events.length() && events[event_index + 1].1 {
      continue
    }
    if added && active.length() > 1 && slot_refs.length() > 1 {
      let active_count = active.length().to_int64()
      // Bound repeated reconstruction and slot scans across all three
      // sweeps. The linear union bound above still runs at every threshold.
      let work = active_edges +
        16L * active_count +
        slot_refs.length().to_int64() * active_count.min(128L)
      if work > assignment_budget[0] {
        unresolved = true
        added = false
        continue
      }
      assignment_budget[0] = assignment_budget[0] - work
      let jobs : Array[(Int64, Array[Int32])] = []
      for i, _ in active {
        let candidate = groups[i]
        jobs.push((candidate.area, candidate.slots))
      }
      jobs.sort_by(fn(a, b) { b.0.compare(a.0) })
      if history_threshold_conflict(jobs, capacities) {
        return Impossible
      }
      if !constructive_history_fits(jobs, capacities) {
        if active.length() > 20 || slot_refs.length() > 128 {
          unresolved = true
        } else {
          match joint_history_fits(jobs, capacities.copy(), 0, search_budget) {
            Impossible => return Impossible
            Unresolved => unresolved = true
            Fits => ()
          }
        }
      }
    }
    added = false
  }
  if unresolved {
    Unresolved
  } else {
    Fits
  }
}

///|
fn historical_thresholds(
  groups : Array[HistoricalFootprint],
  capacities : Array[Int64],
  limit : Int64,
  inspect_slots : Bool,
) -> HistoryCapacity {
  let dimensions : Array[(HistoricalFootprint) -> (Int64, Int64)] = [
    fn(g) { (g.area, g.carrier_area) },
    fn(g) { (g.width.to_int64(), g.carrier_width.to_int64()) },
    fn(g) { (g.height.to_int64(), g.carrier_height.to_int64()) },
  ]
  let budget = [10000]
  let assignment_budget = [8000000L]
  let mut unresolved = false
  for dimension in dimensions {
    match
      historical_threshold_capacity(
        groups, capacities, limit, dimension, budget, assignment_budget, inspect_slots,
      ) {
      Impossible => return Impossible
      Unresolved => unresolved = true
      Fits => ()
    }
  }
  // A scalar sweep can prove exclusion on one axis, but passing its
  // endpoint says nothing about simultaneous fit. At a joint threshold,
  // exclude a group from the disjoint sum only if ONE consumed child can
  // carry the whole threshold. Use the same slot-capacity checker.
  if groups.length() > 1 {
    let mut probes = 0
    let mut work = 0L
    let mut minimum = groups[0]
    for g in groups {
      work = work +
        1L +
        g.carriers.length().to_int64() +
        g.slots.length().to_int64()
      minimum = {
        ..minimum,
        area: minimum.area.min(g.area),
        width: minimum.width.min(g.width),
        height: minimum.height.min(g.height),
      }
    }
    let seen : Map[(Int64, Int32, Int32), Bool] = Map([])
    for anchor in [minimum] + groups {
      let key = (anchor.area, anchor.width, anchor.height)
      if seen.contains(key) {
        continue
      }
      if probes >= 32 || work > 1000000L / (probes + 1).to_int64() {
        break
      }
      seen[key] = true
      probes = probes + 1
      let joint = fn(g : HistoricalFootprint) {
        if g.area >= anchor.area &&
          g.width >= anchor.width &&
          g.height >= anchor.height &&
          !g.can_carry(anchor.area, anchor.width, anchor.height) {
          (1L, 0L)
        } else {
          (0L, 0L)
        }
      }
      match
        historical_threshold_capacity(
          groups, capacities, limit, joint, budget, assignment_budget, inspect_slots,
        ) {
        Impossible => return Impossible
        Unresolved => unresolved = true
        Fits => ()
      }
    }
  }
  if unresolved {
    Unresolved
  } else {
    Fits
  }
}

///|
fn historical_scope_thresholds(
  groups : Array[HistoricalFootprint],
  capacities : Array[Int64],
  root_area : Int64,
) -> HistoryCapacity {
  if root_area <= 0L {
    return Fits // malformed dimensions are diagnosed by stock validation
  }
  let root_result = historical_thresholds(groups, capacities, root_area, true)
  if root_result is Impossible {
    return Impossible
  }
  let by_slot : Map[Int32, Array[HistoricalFootprint]] = Map([])
  for group in groups {
    if group.slot is Some(slot) {
      match by_slot.get(slot) {
        Some(items) => items.push(group)
        None => by_slot[slot] = [group]
      }
    }
  }
  for slot, items in by_slot {
    if historical_thresholds(items, capacities, capacities[slot], false)
      is Impossible {
      return Impossible
    }
  }
  root_result
}

///|
fn HistoricalFootprint::can_carry(
  self : HistoricalFootprint,
  area : Int64,
  width : Int32,
  height : Int32,
) -> Bool {
  if area > self.carrier_area ||
    width > self.carrier_width ||
    height > self.carrier_height {
    return false
  }
  for (a, w, h) in self.carriers {
    if area <= a && width <= w && height <= h {
      return true
    }
  }
  false
}

///|
fn HistoricalFootprint::may_nest(
  self : HistoricalFootprint,
  other : HistoricalFootprint,
) -> Bool {
  self.can_carry(other.area, other.width, other.height) ||
  other.can_carry(self.area, self.width, self.height)
}

///|
// Build a witnessed disjoint set. The envelope combines maxima of possible
// carriers and minima of occupied footprints, only to prove exclusion:
// a possible match falls back to pair checks, never to an assumed overlap.
fn historical_collection_conflict(
  groups : Array[HistoricalFootprint],
  leaves : Array[(StockItem, String?, Int32?)],
  limit : Int64,
  pair_budget : Array[Int32],
) -> (String, String)? {
  if groups.is_empty() || limit < 0L {
    return None
  }
  let selected : Array[HistoricalFootprint] = []
  let selected_ids : Map[String, Bool] = Map([])
  let mut envelope = groups[0]
  let mut remaining = limit
  for candidate in groups {
    let mut disjoint = true
    if !selected.is_empty() &&
      (
        (
          candidate.area <= envelope.carrier_area &&
          candidate.width <= envelope.carrier_width &&
          candidate.height <= envelope.carrier_height
        ) ||
        candidate.can_carry(envelope.area, envelope.width, envelope.height)
      ) {
      for prior in selected {
        let cost = 1 + prior.carriers.length() + candidate.carriers.length()
        if pair_budget[0] < cost {
          disjoint = false
          break
        }
        pair_budget[0] = pair_budget[0] - cost
        if prior.may_nest(candidate) {
          disjoint = false
          break
        }
      }
    }
    if !disjoint {
      continue
    }
    if candidate.area > remaining {
      return Some((envelope.id, candidate.id))
    }
    remaining = remaining - candidate.area
    selected.push(candidate)
    selected_ids[candidate.id] = true
    envelope = {
      ..envelope,
      area: envelope.area.min(candidate.area),
      width: envelope.width.min(candidate.width),
      height: envelope.height.min(candidate.height),
      carrier_area: envelope.carrier_area.max(candidate.carrier_area),
      carrier_width: envelope.carrier_width.max(candidate.carrier_width),
      carrier_height: envelope.carrier_height.max(candidate.carrier_height),
    }
  }
  for (leaf, owner, _) in leaves {
    let area = stock_area(leaf)
    if area <= 0L || (owner is Some(pid) && selected_ids.contains(pid)) {
      continue
    }
    let mut disjoint = true
    if area <= envelope.carrier_area &&
      leaf.width <= envelope.carrier_width &&
      leaf.height <= envelope.carrier_height {
      for prior in selected {
        let cost = 1 + prior.carriers.length()
        if pair_budget[0] < cost {
          disjoint = false
          break
        }
        pair_budget[0] = pair_budget[0] - cost
        if prior.can_carry(area, leaf.width, leaf.height) {
          disjoint = false
          break
        }
      }
    }
    if disjoint {
      if area > remaining {
        return Some((envelope.id, leaf.id))
      }
      remaining = remaining - area
    }
  }
  None
}

///|
// For two missing parents, overlap requires the lower parent's group to
// descend from one consumed child of the higher parent. Independent maxima
// deliberately overestimate which descendants a group could contain.
fn historical_footprint_conflict(
  groups : Array[HistoricalFootprint],
  consumed : Array[HistoricalFootprint],
  leaves : Array[(StockItem, String?, Int32?)],
  capacities : Array[Int64],
  root_area : Int64,
) -> (String, String)? {
  let order = fn(a : HistoricalFootprint, b : HistoricalFootprint) {
    if a.area == b.area {
      a.id.compare(b.id)
    } else {
      b.area.compare(a.area)
    }
  }
  groups.sort_by(order)
  consumed.sort_by(order)
  let pair_budget = [100000]
  for candidates in [groups, groups.rev()] {
    match
      historical_collection_conflict(candidates, leaves, root_area, pair_budget) {
      Some(conflict) => return Some(conflict)
      None => ()
    }
  }
  let slot_groups : Map[Int32, Array[HistoricalFootprint]] = Map([])
  let slot_leaves : Map[Int32, Array[(StockItem, String?, Int32?)]] = Map([])
  for a in groups {
    if a.slot is Some(slot) {
      match slot_groups.get(slot) {
        Some(items) => items.push(a)
        None => slot_groups[slot] = [a]
      }
    }
  }
  for row in leaves {
    if row.2 is Some(slot) && slot_groups.contains(slot) {
      match slot_leaves.get(slot) {
        Some(items) => items.push(row)
        None => slot_leaves[slot] = [row]
      }
    }
  }
  for slot, capacity in capacities {
    if slot_groups.get(slot) is Some(items) {
      let live = slot_leaves.get(slot).unwrap_or([])
      for candidates in [items, items.rev()] {
        match
          historical_collection_conflict(
            candidates, live, capacity, pair_budget,
          ) {
          Some(conflict) => return Some(conflict)
          None => ()
        }
      }
    }
  }
  // Extra lower bounds are deliberately limited to the largest anchors.
  // The already-required linear and joint live-capacity checks still run.
  for anchors in [groups, consumed] {
    for i = 0; i < anchors.length() && i < 128; i = i + 1 {
      let a = anchors[i]
      let mut remaining_root = root_area - a.area
      let mut remaining_slot = match a.slot {
        Some(s) => capacities[s] - a.area
        None => root_area
      }
      for (leaf, own_group, slot) in leaves {
        let area = stock_area(leaf)
        if a.carriers.length() > 1 {
          if pair_budget[0] < a.carriers.length() {
            break
          }
          pair_budget[0] = pair_budget[0] - a.carriers.length()
        }
        if own_group == Some(a.id) ||
          area <= 0L ||
          a.can_carry(area, leaf.width, leaf.height) {
          continue
        }
        if area > remaining_root {
          return Some((a.id, leaf.id))
        }
        remaining_root = remaining_root - area
        if a.slot is Some(_) && a.slot == slot {
          if area > remaining_slot {
            return Some((a.id, leaf.id))
          }
          remaining_slot = remaining_slot - area
        }
      }
    }
  }
  for i = 0; i < groups.length() && i < 128; i = i + 1 {
    let a = groups[i]
    for j = i + 1; j < groups.length(); j = j + 1 {
      let b = groups[j]
      if a.carriers.length() > 1 || b.carriers.length() > 1 {
        let cost = a.carriers.length() + b.carriers.length()
        if pair_budget[0] < cost {
          continue
        }
        pair_budget[0] = pair_budget[0] - cost
      }
      if a.may_nest(b) {
        continue
      }
      let limit = match a.slot {
        Some(s) if a.slot == b.slot => capacities[s]
        _ => root_area
      }
      if b.area > limit - a.area {
        return Some((a.id, b.id))
      }
    }
  }
  None
}

///|
/// Construct a new raw stock board item ready to be added to inventory.
pub fn StockItem::new_board(
  id : String,
  width : Int32,
  height : Int32,
  material : String,
  thickness : Int32,
  grain~ : GrainDirection = NoGrain,
  source_batch_id~ : String = "INITIAL",
) -> StockItem {
  {
    id,
    kind: NewBoard,
    origin_board_id: id,
    source_batch_id,
    source_node_id: None,
    parent_stock_id: None,
    width,
    height,
    material,
    thickness,
    grain,
    status: Available,
    is_trimmed: false,
  }
}

///|
/// Construct a reusable remnant item produced from a parent stock item's cut tree leaf.
pub fn StockItem::new_remnant(
  id : String,
  parent : StockItem,
  source_batch_id : String,
  source_node_id : Int32,
  width : Int32,
  height : Int32,
) -> StockItem {
  {
    id,
    kind: ReusableRemnant,
    origin_board_id: parent.origin_board_id,
    source_batch_id,
    source_node_id: Some(source_node_id),
    parent_stock_id: Some(parent.id),
    width,
    height,
    material: parent.material,
    thickness: parent.thickness,
    grain: parent.grain,
    status: Available,
    is_trimmed: true,
  }
}

///|
/// Validate RecoveryRules parameters (all thresholds must be non-negative and within bounds).
pub fn validate_recovery_rules(
  rules : RecoveryRules,
  batch_id~ : String? = None,
) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  if rules.min_width < 0 || rules.min_width > MAX_DIMENSION {
    issues.push(
      make_batch_issue(
        InvalidRecoveryRules,
        "0 <= min_width <= \{MAX_DIMENSION}",
        "min_width = \{rules.min_width}",
        "Recovery min_width must be between 0 and MAX_DIMENSION.",
        batch_id~,
      ),
    )
  }
  if rules.min_height < 0 || rules.min_height > MAX_DIMENSION {
    issues.push(
      make_batch_issue(
        InvalidRecoveryRules,
        "0 <= min_height <= \{MAX_DIMENSION}",
        "min_height = \{rules.min_height}",
        "Recovery min_height must be between 0 and MAX_DIMENSION.",
        batch_id~,
      ),
    )
  }
  if rules.min_area < 0L || rules.min_area > MAX_SAFE_AREA {
    issues.push(
      make_batch_issue(
        InvalidRecoveryRules,
        "0 <= min_area <= \{MAX_SAFE_AREA}",
        "min_area = \{rules.min_area}",
        "Recovery min_area must be non-negative and within safe Int64 bounds.",
        batch_id~,
      ),
    )
  }
  issues
}

///|
/// Classify a leaf remnant rectangle as reusable (true) or unrecoverable scrap (false).
///
/// Rules:
/// - All enabled thresholds (> 0) must be satisfied simultaneously using `>=`.
/// - When `rules.allow_swap_dimensions == false`, width is checked strictly against `min_width`
///   and height strictly against `min_height` (no swapping allowed).
/// - When `rules.allow_swap_dimensions == true` and `grain == NoGrain`, swapping width and
///   height is permitted for threshold comparison; directional grain always forbids swapping.
pub fn classify_remnant(
  rect : Rect,
  grain : GrainDirection,
  rules : RecoveryRules,
) -> Bool {
  if rect.width <= 0 || rect.height <= 0 {
    return false
  }
  let area = rect_area(rect)
  if rules.min_area > 0L && area < rules.min_area {
    return false
  }
  let direct_ok = (rules.min_width == 0 || rect.width >= rules.min_width) &&
    (rules.min_height == 0 || rect.height >= rules.min_height)
  if direct_ok {
    return true
  }
  if rules.allow_swap_dimensions && grain == NoGrain {
    (rules.min_width == 0 || rect.height >= rules.min_width) &&
    (rules.min_height == 0 || rect.width >= rules.min_height)
  } else {
    false
  }
}

///|
/// Check whether placing a part with `part_grain` onto stock with `stock_grain` using
/// `rotated` (90-degree rotation) respects grain alignment constraints.
pub fn grain_rotation_valid(
  stock_grain : GrainDirection,
  part_grain : GrainDirection,
  rotated : Bool,
) -> Bool {
  match (stock_grain, part_grain) {
    (NoGrain, _) | (_, NoGrain) => true
    (HorizontalGrain, HorizontalGrain) | (VerticalGrain, VerticalGrain) =>
      !rotated
    (HorizontalGrain, VerticalGrain) | (VerticalGrain, HorizontalGrain) =>
      rotated
  }
}

///|
/// Compute the effective CutRules for a given stock item within a batch order.
/// New boards use `order.rules` directly. Already-trimmed remnants do NOT re-deduct
/// original four-side trim unless `order.remnant_trim` is explicitly `ExplicitRetrim`.
pub fn effective_rules_for_stock(
  stock : StockItem,
  order : BatchOrder,
) -> CutRules {
  match stock.kind {
    NewBoard => order.rules
    ReusableRemnant =>
      match order.remnant_trim {
        NoRetrim =>
          {
            kerf: order.rules.kerf,
            trim_left: 0,
            trim_right: 0,
            trim_top: 0,
            trim_bottom: 0,
            max_stages: order.rules.max_stages,
          }
        ExplicitRetrim(l, r, t, b) =>
          {
            kerf: order.rules.kerf,
            trim_left: l,
            trim_right: r,
            trim_top: t,
            trim_bottom: b,
            max_stages: order.rules.max_stages,
          }
      }
  }
}

///|
/// Unambiguous length-prefixed encoding of an arbitrary string: "<length>:<raw>".
/// Because the exact UTF-16 code-unit length precedes `:`, no character inside `s`
/// (including `:`, `|`, `,`, `;`, whitespace, or Unicode/CJK) can cause a delimiter collision.
pub fn encode_len_prefixed(s : String) -> String {
  "\{s.length()}:\{s}"
}

///|
/// Unambiguous length-prefixed encoding of an ordered tuple of strings.
pub fn encode_tuple_key(parts : Array[String]) -> String {
  let buf = StringBuilder()
  buf.write_string("\{parts.length()}[")
  for p in parts {
    buf.write_string("\{p.length()}:\{p};")
  }
  buf.write_string("]")
  buf.to_string()
}

///|
/// Check whether a Unicode scalar value has the Unicode `White_Space` property
/// (PropList.txt: U+0009..U+000D, U+0020, U+0085, U+00A0, U+1680,
/// U+2000..U+200A, U+2028, U+2029, U+202F, U+205F, U+3000).
fn is_unicode_whitespace(c : Char) -> Bool {
  let cp = c.to_int()
  (cp >= 0x0009 && cp <= 0x000D) ||
  cp == 0x0020 ||
  cp == 0x0085 ||
  cp == 0x00A0 ||
  cp == 0x1680 ||
  (cp >= 0x2000 && cp <= 0x200A) ||
  cp == 0x2028 ||
  cp == 0x2029 ||
  cp == 0x202F ||
  cp == 0x205F ||
  cp == 0x3000
}

///|
/// Check whether a string is empty or consists solely of Unicode `White_Space` characters.
/// Never trims or modifies valid identifiers.
fn is_blank(s : String) -> Bool {
  if s.length() == 0 {
    return true
  }
  for c in s {
    if !is_unicode_whitespace(c) {
      return false
    }
  }
  true
}

///|
/// Validate basic invariants and allowed source-field combinations of a single StockItem.
///
/// Allowed field combinations:
/// - Both NewBoard and ReusableRemnant: non-blank `id`, `origin_board_id`, `source_batch_id`,
///   `material`, and positive `width`/`height`/`thickness` <= MAX_DIMENSION.
/// - NewBoard: `parent_stock_id == None`, `source_node_id == None`, `origin_board_id == id`.
/// - ReusableRemnant: `parent_stock_id == Some(pid)` (non-blank, `pid != id`),
///   `source_node_id == Some(nid)` (`nid >= 1`, matching CutTree non-root leaf numbering).
pub fn validate_stock_item(
  item : StockItem,
  batch_id~ : String? = None,
) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  if is_blank(item.id) {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-blank stock id",
        "\"\{item.id}\"",
        "Stock item ID must not be empty or whitespace-only.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if is_blank(item.origin_board_id) {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-blank origin_board_id",
        "\"\{item.origin_board_id}\"",
        "Stock item origin_board_id must not be empty or whitespace-only.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if is_blank(item.source_batch_id) {
    issues.push(
      make_batch_issue(
        InvalidSourceBatch,
        "non-blank source_batch_id",
        "\"\{item.source_batch_id}\"",
        "Stock item source_batch_id must not be empty or whitespace-only.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if is_blank(item.material) {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-blank material",
        "\"\{item.material}\"",
        "Stock item material must not be empty or whitespace-only.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.thickness <= 0 || item.thickness > MAX_DIMENSION {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "0 < thickness <= \{MAX_DIMENSION}",
        "thickness = \{item.thickness}",
        "Stock item thickness must be positive and within safe bounds.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.width <= 0 || item.width > MAX_DIMENSION {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "0 < width <= \{MAX_DIMENSION}",
        "width = \{item.width}",
        "Stock item width must be positive and within safe bounds.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.height <= 0 || item.height > MAX_DIMENSION {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "0 < height <= \{MAX_DIMENSION}",
        "height = \{item.height}",
        "Stock item height must be positive and within safe bounds.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.is_trimmed != (item.kind == ReusableRemnant) {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "NewBoard is_trimmed=false; ReusableRemnant is_trimmed=true",
        "is_trimmed=\{item.is_trimmed}",
        "Stock kind and trimmed state disagree.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  match item.kind {
    NewBoard => {
      if item.parent_stock_id != None {
        issues.push(
          make_batch_issue(
            LineageParentMismatch,
            "parent_stock_id = None for NewBoard",
            "Some",
            "NewBoard must not have a parent_stock_id.",
            batch_id~,
            stock_id=Some(item.id),
          ),
        )
      }
      if item.source_node_id != None {
        issues.push(
          make_batch_issue(
            InvalidSourceNode,
            "source_node_id = None for NewBoard",
            format_opt_int(item.source_node_id),
            "NewBoard must not carry a cut tree source_node_id.",
            batch_id~,
            stock_id=Some(item.id),
          ),
        )
      }
      if item.origin_board_id != item.id {
        issues.push(
          make_batch_issue(
            LineageOriginMismatch,
            "origin_board_id = \{item.id}",
            item.origin_board_id,
            "NewBoard origin_board_id must equal its own stock ID.",
            batch_id~,
            stock_id=Some(item.id),
          ),
        )
      }
    }
    ReusableRemnant => {
      if item.origin_board_id == item.id {
        issues.push(
          make_batch_issue(
            LineageCycleDetected,
            "origin_board_id != self",
            item.origin_board_id,
            "ReusableRemnant origin_board_id is self-referential; the root board and remnant IDs share one stock-ID namespace.",
            batch_id~,
            stock_id=Some(item.id),
          ),
        )
      }
      match item.parent_stock_id {
        None =>
          issues.push(
            make_batch_issue(
              LineageParentMismatch,
              "Some(parent_stock_id) for ReusableRemnant",
              "None",
              "ReusableRemnant must record its parent_stock_id.",
              batch_id~,
              stock_id=Some(item.id),
            ),
          )
        Some(pid) =>
          if is_blank(pid) {
            issues.push(
              make_batch_issue(
                LineageParentMismatch,
                "non-blank parent_stock_id",
                "\"\{pid}\"",
                "ReusableRemnant parent_stock_id must not be empty or whitespace-only.",
                batch_id~,
                stock_id=Some(item.id),
              ),
            )
          } else if pid == item.id {
            issues.push(
              make_batch_issue(
                LineageCycleDetected,
                "parent_stock_id != self",
                pid,
                "ReusableRemnant parent_stock_id is self-referential.",
                batch_id~,
                stock_id=Some(item.id),
              ),
            )
          }
      }
      match item.source_node_id {
        None =>
          issues.push(
            make_batch_issue(
              MissingSourceNode,
              "Some(node_id >= 1) for ReusableRemnant",
              "None",
              "ReusableRemnant must specify its CutTree source_node_id (cannot be None).",
              batch_id~,
              stock_id=Some(item.id),
            ),
          )
        Some(nid) =>
          if nid <= 0 {
            issues.push(
              make_batch_issue(
                InvalidSourceNode,
                "source_node_id >= 1 (CutTree non-root child leaf)",
                "\{nid}",
                "ReusableRemnant source_node_id must be a positive CutTree child node ID.",
                batch_id~,
                stock_id=Some(item.id),
                node_id=Some(nid),
              ),
            )
          }
      }
    }
  }
  issues
}

///|
/// Create an empty in-memory inventory.
pub fn Inventory::new() -> Inventory {
  { items: [], }
}

///|
/// Deep-clone an inventory snapshot so strategy evaluations never pollute each other.
pub fn Inventory::clone(self : Inventory) -> Inventory {
  { items: self.items.copy(), }
}

///|
/// Look up a stock item by ID.
pub fn Inventory::get(self : Inventory, id : String) -> StockItem? {
  for item in self.items {
    if item.id == id {
      return Some(item)
    }
  }
  None
}

///|
/// Return all currently Available stock items in deterministic order.
pub fn Inventory::available_items(self : Inventory) -> Array[StockItem] {
  let out : Array[StockItem] = []
  for item in self.items {
    if item.status == Available {
      out.push(item)
    }
  }
  out
}

///|
/// Compute total area (mm^2) of all Available items using overflow-safe Int64 summation.
pub fn Inventory::available_area(self : Inventory) -> Int64? {
  let mut sum = 0L
  for item in self.items {
    if item.status == Available {
      match checked_add_i64(sum, stock_area(item)) {
        Some(next) => sum = next
        None => return None
      }
    }
  }
  Some(sum)
}

///|
/// Constrain one stock-ID namespace entry to belong to one origin board.
/// This applies to actual stock rows and IDs that appear only as historical
/// references. A missing entity is not a wildcard: decidable role evidence
/// must agree.
fn constrain_stock_origin(
  origin_of : Map[String, String],
  issues : Array[BatchValidationIssue],
  subject_id : String,
  claimed_origin : String,
  evidence : String,
  batch_id~ : String? = None,
) -> Unit {
  match origin_of.get(subject_id) {
    None => origin_of[subject_id] = claimed_origin
    Some(existing) =>
      if existing != claimed_origin {
        issues.push(
          make_batch_issue(
            LineageOriginMismatch,
            "stock ID \{subject_id} belongs to exactly one origin board = \{existing}",
            "constraint from \{evidence} claims origin = \{claimed_origin}",
            "Stock ID is used with conflicting origin-board roles; a missing stock entity does not exempt the provenance constraint.",
            batch_id~,
            stock_id=Some(subject_id),
            board_id=Some(existing),
          ),
        )
      }
  }
}

///|
/// Independently validate global integrity of an Inventory snapshot.
///
/// Checks enforced:
/// 1. Every stock item passes basic field and lineage invariants (`validate_stock_item`).
/// 2. Stock IDs are globally unique (`DuplicateStockId`).
/// 3. `(parent_stock_id, source_batch_id, source_node_id)` is unique across all remnants
///    (`DuplicateRemnantSource`) so two distinct remnant IDs cannot double-claim one leaf.
/// 4. Whenever a remnant's `parent_stock_id` exists in the snapshot:
///    - Parent must be `Consumed` (`ParentStillAvailable` / `ParentScrapped`).
///    - Remnant dimensions and area must not exceed parent (`RemnantExceedsParent`).
///    - Material, thickness, grain, and `origin_board_id` must match parent.
/// 5. Lineage graph is acyclic (`LineageCycleDetected`).
/// 6. Stock-ID provenance is consistent across actual entities and missing
///    historical references: one ID has one origin, origins are self-rooted,
///    parents share their child's origin, and missing-node role contradictions
///    are rejected.
///
/// External historical remnant trust boundary:
/// - A `ReusableRemnant` whose `parent_stock_id` is absent from the snapshot is permitted
///   as an external historical remnant from a prior closed archive, provided its own fields
///   are valid and its `(parent_stock_id, source_batch_id, source_node_id)` source key is
///   unique within the snapshot. If that parent is present or later admitted into the
///   snapshot, all parent-child consistency rules above are strictly enforced.
pub fn validate_inventory_integrity(
  inventory : Inventory,
  batch_id~ : String? = None,
) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  let by_id : Map[String, StockItem] = Map([])

  for item in inventory.items {
    for err in validate_stock_item(item, batch_id~) {
      issues.push(err)
    }
    if by_id.contains(item.id) {
      issues.push(
        make_batch_issue(
          DuplicateStockId,
          "unique stock id in inventory",
          item.id,
          "Inventory contains duplicate stock ID.",
          batch_id~,
          stock_id=Some(item.id),
        ),
      )
    } else {
      by_id[item.id] = item
    }
  }

  // Unified stock-ID provenance constraints over actual entities and historical
  // references that have no entity. Every ID belongs to one origin board:
  // - an actual row's ID belongs to its declared origin (NewBoard -> itself);
  // - every origin_board_id is a root and therefore belongs to itself;
  // - a parent_stock_id must belong to the same origin as its child.
  // This catches missing-node roles such as "B1 is R's root, while R2 claims B1
  // as a B2 descendant", cross-node contradiction cycles, and same-ID
  // root/descendant roles.
  let origin_of : Map[String, String] = Map([])
  for item in inventory.items {
    constrain_stock_origin(
      origin_of,
      issues,
      item.id,
      item.origin_board_id,
      "stock row \{item.id}",
      batch_id~,
    )
    constrain_stock_origin(
      origin_of,
      issues,
      item.origin_board_id,
      item.origin_board_id,
      "origin root declaration on \{item.id}",
      batch_id~,
    )
    match item.parent_stock_id {
      Some(pid) =>
        constrain_stock_origin(
          origin_of,
          issues,
          pid,
          item.origin_board_id,
          "parent_stock_id of \{item.id}",
          batch_id~,
        )
      None => ()
    }
  }

  // Verify lineage acyclicity across all items in the snapshot first (structural invariant).
  for id, _ in by_id {
    let visited : Map[String, Bool] = Map([])
    let mut cur : String? = Some(id)
    while true {
      match cur {
        None => break
        Some(cid) => {
          if visited.contains(cid) {
            issues.push(
              make_batch_issue(
                LineageCycleDetected,
                "acyclic lineage chain",
                "cycle at \{cid}",
                "Cycle detected in inventory parent_stock_id lineage chain.",
                batch_id~,
                stock_id=Some(cid),
              ),
            )
            break
          }
          visited[cid] = true
          match by_id.get(cid) {
            Some(it) => cur = it.parent_stock_id
            None => break
          }
        }
      }
    }
  }

  // Unique (parent_stock_id, source_batch_id, source_node_id) source keys for remnants,
  // tracked via a structural 3-level nested Map (parent_id -> batch_id -> node_id -> stock_id)
  // so no string delimiter concatenation or escaping collision is possible.
  let source_keys : Map[String, Map[String, Map[Int32, String]]] = Map([])
  for item in inventory.items {
    if item.kind == ReusableRemnant {
      match (item.parent_stock_id, item.source_node_id) {
        (Some(pid), Some(nid)) => {
          let by_batch = match source_keys.get(pid) {
            Some(m) => m
            None => {
              let m : Map[String, Map[Int32, String]] = Map([])
              source_keys[pid] = m
              m
            }
          }
          let by_node = match by_batch.get(item.source_batch_id) {
            Some(m) => m
            None => {
              let m : Map[Int32, String] = Map([])
              by_batch[item.source_batch_id] = m
              m
            }
          }
          match by_node.get(nid) {
            Some(first_id) =>
              issues.push(
                make_batch_issue(
                  DuplicateRemnantSource,
                  "unique (parent, batch, node) source per remnant",
                  "remnant \{item.id} duplicates source (\{pid}, \{item.source_batch_id}, node \{nid}) already claimed by \{first_id}",
                  "Two distinct remnants claim the exact same parent, batch, and cut tree leaf node.",
                  batch_id~,
                  stock_id=Some(item.id),
                  board_id=Some(item.origin_board_id),
                  node_id=Some(nid),
                ),
              )
            None => by_node[nid] = item.id
          }
        }
        _ => ()
      }

      match item.parent_stock_id {
        Some(pid) =>
          match by_id.get(pid) {
            Some(parent) => {
              match parent.status {
                Available =>
                  issues.push(
                    make_batch_issue(
                      ParentStillAvailable,
                      "parent \{pid} status = Consumed",
                      "parent \{pid} is still Available while child remnant \{item.id} exists",
                      "Parent stock item is still Available; coexisting child remnant causes area double-counting.",
                      batch_id~,
                      stock_id=Some(item.id),
                      board_id=Some(parent.origin_board_id),
                    ),
                  )
                Scrapped =>
                  issues.push(
                    make_batch_issue(
                      ParentScrapped,
                      "parent \{pid} status = Consumed",
                      "parent \{pid} is Scrapped",
                      "Scrapped parent stock item cannot produce a reusable child remnant.",
                      batch_id~,
                      stock_id=Some(item.id),
                      board_id=Some(parent.origin_board_id),
                    ),
                  )
                Consumed => ()
              }
              if (item.width == parent.width && item.height == parent.height) ||
                item.width > parent.width ||
                item.height > parent.height ||
                stock_area(item) > stock_area(parent) {
                issues.push(
                  make_batch_issue(
                    RemnantExceedsParent,
                    "dimensions within parent \{parent.width}x\{parent.height}, strictly smaller on at least one axis",
                    "remnant \{item.width}x\{item.height}",
                    "A child remnant must shrink on at least one stock axis and cannot exceed its known parent.",
                    batch_id~,
                    stock_id=Some(item.id),
                    board_id=Some(parent.origin_board_id),
                  ),
                )
              }
              if item.material != parent.material {
                issues.push(
                  make_batch_issue(
                    MaterialMismatch,
                    parent.material,
                    item.material,
                    "Child remnant material conflicts with known parent stock item.",
                    batch_id~,
                    stock_id=Some(item.id),
                    board_id=Some(parent.origin_board_id),
                  ),
                )
              }
              if item.thickness != parent.thickness {
                issues.push(
                  make_batch_issue(
                    ThicknessMismatch,
                    "\{parent.thickness}",
                    "\{item.thickness}",
                    "Child remnant thickness conflicts with known parent stock item.",
                    batch_id~,
                    stock_id=Some(item.id),
                    board_id=Some(parent.origin_board_id),
                  ),
                )
              }
              if item.grain != parent.grain {
                issues.push(
                  make_batch_issue(
                    IllegalGrainRotation,
                    format_grain(parent.grain),
                    format_grain(item.grain),
                    "Child remnant grain direction conflicts with known parent stock item.",
                    batch_id~,
                    stock_id=Some(item.id),
                    board_id=Some(parent.origin_board_id),
                  ),
                )
              }
              if item.origin_board_id != parent.origin_board_id {
                issues.push(
                  make_batch_issue(
                    LineageOriginMismatch,
                    parent.origin_board_id,
                    item.origin_board_id,
                    "Child remnant origin_board_id conflicts with known parent stock item.",
                    batch_id~,
                    stock_id=Some(item.id),
                    board_id=Some(parent.origin_board_id),
                  ),
                )
              }
            }
            None =>
              // The immediate parent is absent from the snapshot. If the declared
              // origin board is known, it is an authoritative root: it must be a
              // Consumed NewBoard, and it must agree with the descendant's metadata
              // and bounds. This closes the "missing middle parent" bypass without
              // requiring a complete historical tree.
              match by_id.get(item.origin_board_id) {
                Some(root) =>
                  if root.kind != NewBoard {
                    issues.push(
                      make_batch_issue(
                        LineageOriginMismatch,
                        "known origin_board_id \{root.id} = NewBoard",
                        "known origin_board_id \{root.id} = \{@debug.to_string(root.kind)}",
                        "Known origin_board_id must identify a Consumed NewBoard root.",
                        batch_id~,
                        stock_id=Some(item.id),
                        board_id=Some(root.id),
                      ),
                    )
                  } else {
                    match root.status {
                      Available =>
                        issues.push(
                          make_batch_issue(
                            ParentStillAvailable,
                            "known origin board \{root.id} status = Consumed",
                            "origin board \{root.id} is still Available while descendant remnant \{item.id} exists",
                            "Known origin board is still Available; a descendant remnant from it cannot coexist with the unconsumed root.",
                            batch_id~,
                            stock_id=Some(item.id),
                            board_id=Some(root.id),
                          ),
                        )
                      Scrapped =>
                        issues.push(
                          make_batch_issue(
                            ParentScrapped,
                            "known origin board \{root.id} status = Consumed",
                            "origin board \{root.id} is Scrapped",
                            "Scrapped origin board cannot produce a reusable descendant remnant.",
                            batch_id~,
                            stock_id=Some(item.id),
                            board_id=Some(root.id),
                          ),
                        )
                      Consumed => ()
                    }
                    if (item.width == root.width && item.height == root.height) ||
                      item.width > root.width ||
                      item.height > root.height ||
                      stock_area(item) > stock_area(root) {
                      issues.push(
                        make_batch_issue(
                          RemnantExceedsParent,
                          "descendant dimensions/area <= known origin board \{root.id} \{root.width}x\{root.height}",
                          "remnant \{item.width}x\{item.height}",
                          "A remnant must shrink on at least one axis from its known origin board.",
                          batch_id~,
                          stock_id=Some(item.id),
                          board_id=Some(root.id),
                        ),
                      )
                    }
                    if item.material != root.material {
                      issues.push(
                        make_batch_issue(
                          MaterialMismatch,
                          root.material,
                          item.material,
                          "Descendant remnant material conflicts with known origin board.",
                          batch_id~,
                          stock_id=Some(item.id),
                          board_id=Some(root.id),
                        ),
                      )
                    }
                    if item.thickness != root.thickness {
                      issues.push(
                        make_batch_issue(
                          ThicknessMismatch,
                          "\{root.thickness}",
                          "\{item.thickness}",
                          "Descendant remnant thickness conflicts with known origin board.",
                          batch_id~,
                          stock_id=Some(item.id),
                          board_id=Some(root.id),
                        ),
                      )
                    }
                    if item.grain != root.grain {
                      issues.push(
                        make_batch_issue(
                          IllegalGrainRotation,
                          format_grain(root.grain),
                          format_grain(item.grain),
                          "Descendant remnant grain direction conflicts with known origin board.",
                          batch_id~,
                          stock_id=Some(item.id),
                          board_id=Some(root.id),
                        ),
                      )
                    }
                  }
                None => ()
              }
          }
        None => ()
      }
    }
  }

  // 5. Direct-child cumulative area upper bound and sibling batch consistency per parent.
  //    Aggregates ALL direct child remnants of each parent_stock_id regardless of child status
  //    (Available, Consumed, Scrapped), without double-counting grandchildren.
  //    Verification boundary: cumulative area <= parent_area is a necessary condition for
  //    historical snapshots lacking original cut trees, not a proof of geometric realizability.
  let roots_with_missing_parent : Map[String, Bool] = Map([])
  for item in inventory.items {
    if item.kind == ReusableRemnant {
      match item.parent_stock_id {
        Some(pid) =>
          if !by_id.contains(pid) && by_id.contains(item.origin_board_id) {
            roots_with_missing_parent[item.origin_board_id] = true
          }
        None => ()
      }
    }
  }
  let direct_children : Map[String, Array[StockItem]] = Map([])
  for item in inventory.items {
    if item.kind == ReusableRemnant {
      match item.parent_stock_id {
        Some(pid) =>
          match direct_children.get(pid) {
            Some(list) => list.push(item)
            None => direct_children[pid] = [item]
          }
        None => ()
      }
    }
  }

  for pid, children in direct_children {
    // A single parent stock item can only be consumed once in a single batch;
    // direct siblings claiming different source_batch_id values are contradictory.
    let mut first_batch : String? = None
    let mut first_child_id = ""
    let mut first_origin = ""
    let mut first_origin_child = ""
    let mut first_material = ""
    let mut first_thickness = 0
    let mut first_grain = NoGrain
    let mut have_metadata = false
    let mut cum_area = 0L
    let mut area_overflowed = false
    let child_ids : Array[String] = []

    for child in children {
      child_ids.push(child.id)
      // When the immediate parent is absent, no known parent row can explain the
      // siblings. They are still one stock item's children, so their root/origin
      // and material metadata must agree; differing claimed origins are a
      // decidable contradiction even without the missing intermediate item.
      if !by_id.contains(pid) {
        if !have_metadata {
          first_origin = child.origin_board_id
          first_origin_child = child.id
          first_material = child.material
          first_thickness = child.thickness
          first_grain = child.grain
          have_metadata = true
        } else {
          if child.origin_board_id != first_origin {
            issues.push(
              make_batch_issue(
                LineageOriginMismatch,
                "all direct children of missing parent \{pid} share origin_board_id = \{first_origin} (from \{first_origin_child})",
                "child \{child.id} claims origin_board_id = \{child.origin_board_id}",
                "Direct child remnants of the same missing parent claim different origin boards.",
                batch_id~,
                stock_id=Some(child.id),
                board_id=Some(first_origin),
              ),
            )
          }
          if child.material != first_material {
            issues.push(
              make_batch_issue(
                MaterialMismatch,
                first_material,
                child.material,
                "Direct child remnants of the same missing parent claim conflicting materials.",
                batch_id~,
                stock_id=Some(child.id),
                board_id=Some(first_origin),
              ),
            )
          }
          if child.thickness != first_thickness {
            issues.push(
              make_batch_issue(
                ThicknessMismatch,
                "\{first_thickness}",
                "\{child.thickness}",
                "Direct child remnants of the same missing parent claim conflicting thicknesses.",
                batch_id~,
                stock_id=Some(child.id),
                board_id=Some(first_origin),
              ),
            )
          }
          if child.grain != first_grain {
            issues.push(
              make_batch_issue(
                IllegalGrainRotation,
                format_grain(first_grain),
                format_grain(child.grain),
                "Direct child remnants of the same missing parent claim conflicting grain directions.",
                batch_id~,
                stock_id=Some(child.id),
                board_id=Some(first_origin),
              ),
            )
          }
        }
      }
      if !is_blank(child.source_batch_id) {
        match first_batch {
          None => {
            first_batch = Some(child.source_batch_id)
            first_child_id = child.id
          }
          Some(fb) =>
            if fb != child.source_batch_id {
              issues.push(
                make_batch_issue(
                  ParentBatchConflict,
                  "all direct children of parent \{pid} share source_batch_id = \{fb} (from \{first_child_id})",
                  "child \{child.id} claims source_batch_id = \{child.source_batch_id}",
                  "Direct child remnants of the same parent stock item claim conflicting source batch IDs.",
                  batch_id~,
                  stock_id=Some(child.id),
                  board_id=Some(pid),
                ),
              )
            }
        }
      }
      if !area_overflowed {
        match checked_add_i64(cum_area, stock_area(child)) {
          Some(next) => cum_area = next
          None => {
            area_overflowed = true
            issues.push(
              make_batch_issue(
                ArithmeticOverflow,
                "cumulative direct-child area for parent \{pid} <= \{MAX_SAFE_AREA}",
                "overflow",
                "Cumulative direct-child remnant area overflowed safe Int64 bounds.",
                batch_id~,
                stock_id=Some(pid),
              ),
            )
          }
        }
      }
    }

    if !area_overflowed {
      match by_id.get(pid) {
        Some(parent) => {
          let parent_area = stock_area(parent)
          if cum_area <= parent_area &&
            children.length() > 1 &&
            StockProjection::new(children).bounds(parent) is None {
            let detail = match
              sibling_axis_conflict(sibling_width_order(children), parent) {
              Some((a, b)) =>
                "siblings \{a} and \{b} blocked on both axes under \{pid}"
              None =>
                "direct children exceed a shared span of \{parent.width} x \{parent.height}"
            }
            issues.push(
              make_batch_issue(
                ParentChildrenAreaExceeded,
                "disjoint siblings within the fixed axes of \{pid}",
                detail,
                "Direct siblings exceed a shared span of their parent.",
                batch_id~,
                stock_id=Some(pid),
                board_id=Some(parent.origin_board_id),
              ),
            )
          }
          if cum_area > parent_area {
            issues.push(
              make_batch_issue(
                ParentChildrenAreaExceeded,
                "parent \{pid} area = \{parent_area} mm^2 (cumulative direct-child area <= \{parent_area} mm^2)",
                "cumulative direct-child area = \{cum_area} mm^2 across children \{format_strings(child_ids)}",
                "Cumulative area of direct child remnants exceeds known parent stock area.",
                batch_id~,
                stock_id=Some(pid),
                board_id=Some(parent.origin_board_id),
              ),
            )
          }
        }
        None => ()
      }
    }
  }

  // 6. Immutable provenance metadata belongs to the origin board, not to the
  //    immediate parent chain. All remnant descendants sharing one
  //    origin_board_id must agree on material, thickness and grain even when
  //    their direct parents differ, both parents are missing, or the origin
  //    board itself is outside the snapshot. Dimensions are intentionally not
  //    compared: descendants of one board legitimately have different sizes.
  let origin_children : Map[String, Array[StockItem]] = Map([])
  for item in inventory.items {
    if item.kind == ReusableRemnant {
      match origin_children.get(item.origin_board_id) {
        Some(list) => list.push(item)
        None => origin_children[item.origin_board_id] = [item]
      }
    }
  }
  for origin, children in origin_children {
    let mut first_id = ""
    let mut first_material = ""
    let mut first_thickness = 0
    let mut first_grain = NoGrain
    let mut have_first = false
    for child in children {
      if !have_first {
        first_id = child.id
        first_material = child.material
        first_thickness = child.thickness
        first_grain = child.grain
        have_first = true
      } else {
        if child.material != first_material {
          issues.push(
            make_batch_issue(
              MaterialMismatch,
              "all descendants sharing origin_board_id \{origin} have material = \{first_material} (from \{first_id})",
              "descendant \{child.id} claims material = \{child.material}",
              "Descendants sharing one origin_board_id claim conflicting materials, regardless of different or missing immediate parents.",
              batch_id~,
              stock_id=Some(child.id),
              board_id=Some(origin),
            ),
          )
        }
        if child.thickness != first_thickness {
          issues.push(
            make_batch_issue(
              ThicknessMismatch,
              "all descendants sharing origin_board_id \{origin} have thickness = \{first_thickness} (from \{first_id})",
              "descendant \{child.id} claims thickness = \{child.thickness}",
              "Descendants sharing one origin_board_id claim conflicting thicknesses, regardless of different or missing immediate parents.",
              batch_id~,
              stock_id=Some(child.id),
              board_id=Some(origin),
            ),
          )
        }
        if child.grain != first_grain {
          issues.push(
            make_batch_issue(
              IllegalGrainRotation,
              "all descendants sharing origin_board_id \{origin} have grain = \{format_grain(first_grain)} (from \{first_id})",
              "descendant \{child.id} claims grain = \{format_grain(child.grain)}",
              "Descendants sharing one origin_board_id claim conflicting grain directions, regardless of different or missing immediate parents.",
              batch_id~,
              stock_id=Some(child.id),
              board_id=Some(origin),
            ),
          )
        }
      }
    }
  }

  // 7. Known-root current-available-remnant bound. A missing intermediate parent
  //    cannot be used to hide area over-allocation against a known origin board.
  //    Only Available remnants are summed: a Consumed intermediate and its active
  //    descendant must never both be added to the same current-live total. This
  //    closes missing-link snapshots; when every link is known, the per-parent
  //    direct-child bounds above already imply the same bound by induction.
  for root_id, _ in roots_with_missing_parent {
    match by_id.get(root_id) {
      Some(root) =>
        if root.kind == NewBoard {
          if historical_antichain_exceeds(
              origin_children.get(root_id).unwrap_or([]),
              stock_area(root),
            ) {
            issues.push(
              make_batch_issue(
                ParentChildrenAreaExceeded,
                "axis-incomparable stock fits the origin board area",
                "strict dimension antichain exceeds root capacity",
                "Historical items that cannot be ancestors of one another exceed the origin board area.",
                batch_id~,
                stock_id=Some(root_id),
                board_id=Some(root_id),
              ),
            )
          }
          let mut active_sum = 0L
          let mut active_overflow = false
          let active_ids : Array[String] = []
          let active_items : Array[StockItem] = []
          for item in inventory.items {
            if item.kind == ReusableRemnant &&
              item.status == Available &&
              item.origin_board_id == root_id {
              active_ids.push(item.id)
              active_items.push(item)
              if !active_overflow {
                match checked_add_i64(active_sum, stock_area(item)) {
                  Some(next) => active_sum = next
                  None => {
                    active_overflow = true
                    issues.push(
                      make_batch_issue(
                        ArithmeticOverflow,
                        "current available remnant area for known origin board \{root_id} <= \{MAX_SAFE_AREA}",
                        "overflow",
                        "Cumulative currently available descendant remnant area overflowed safe Int64 bounds.",
                        batch_id~,
                        stock_id=Some(root_id),
                        board_id=Some(root_id),
                      ),
                    )
                  }
                }
              }
            }
          }
          // All live leaves are disjoint, even across distinct missing parents.
          if active_items.length() > 1 &&
            !active_overflow &&
            active_sum <= stock_area(root) &&
            StockProjection::new(active_items).live_conflict(
              root,
              [],
              stock_area(root),
              by_id,
            ) {
            issues.push(
              make_batch_issue(
                ParentChildrenAreaExceeded,
                "all available remnants fit the fixed axes of \{root_id}",
                "available remnants or their required parents exceed a shared span of \{root.width} x \{root.height}",
                "Available stock must be disjoint and must leave room for its missing parents.",
                batch_id~,
                stock_id=Some(root_id),
                board_id=Some(root_id),
              ),
            )
          }
          // A disconnected sibling group requires at least the sum of its
          // direct children. If no consumed root child can contain the group,
          // it occupies material outside every already-known root child.
          let known_children = direct_children.get(root_id).unwrap_or([])
          let mut known_area = 0L
          let mut bound_overflow = false
          for child in known_children {
            match checked_add_i64(known_area, stock_area(child)) {
              Some(next) => known_area = next
              None => bound_overflow = true
            }
          }
          let excluded : Map[String, Bool] = Map([])
          let forced_ancestor : Map[String, String] = Map([])
          let eligible_ancestors : Map[String, Array[Int32]] = Map([])
          let footprints : Array[HistoricalFootprint] = []
          let mut largest_group = 0L
          // Each missing-parent group must descend through one already-known
          // consumed node, occupying space outside that node's direct children.
          let free_nodes : Array[(StockItem, Int64)] = []
          for node in inventory.items {
            if node.status != Consumed || node.origin_board_id != root_id {
              continue
            }
            let mut cur : String? = Some(node.id)
            let visited : Map[String, Bool] = Map([])
            let mut connected = false
            while cur is Some(cid) {
              if cid == root_id {
                connected = true
                break
              }
              if visited.contains(cid) {
                break
              }
              visited[cid] = true
              match by_id.get(cid) {
                Some(parent) => cur = parent.parent_stock_id
                None => break
              }
            }
            if !connected {
              continue
            }
            let mut remaining = stock_area(node)
            for child in direct_children.get(node.id).unwrap_or([]) {
              let area = stock_area(child)
              // Invalid dimensions are diagnosed separately; never perform
              // subtraction with a negative area from a malformed history.
              remaining = if area < 0L || area > remaining {
                0L
              } else {
                remaining - area
              }
            }
            free_nodes.push((node, remaining))
          }
          free_nodes.sort_by(fn(a, b) { a.0.id.compare(b.0.id) })
          for pid, children in direct_children {
            if by_id.contains(pid) ||
              children.length() == 0 ||
              children[0].origin_board_id != root_id {
              continue
            }
            let mut group_area = 0L
            let mut width = 0
            let mut height = 0
            let mut carrier_area = 0L
            let mut carrier_width = 0
            let mut carrier_height = 0
            let carriers : Array[(Int64, Int32, Int32)] = []
            for child in children {
              let area = stock_area(child)
              width = width.max(child.width)
              height = height.max(child.height)
              if child.status == Consumed {
                carriers.push((area, child.width, child.height))
                carrier_area = carrier_area.max(area)
                carrier_width = carrier_width.max(child.width)
                carrier_height = carrier_height.max(child.height)
              }
              match checked_add_i64(group_area, area) {
                Some(next) => group_area = next
                None => bound_overflow = true
              }
            }
            let mut fit_count = 0
            let mut sole_ancestor = ""
            let projection = StockProjection::new(children)
            let sorted_siblings = projection.by_width
            let mut blocked_pair : (String, String, String)? = None
            let eligible : Array[Int32] = []
            for index, entry in free_nodes {
              let (node, remaining) = entry
              // pid is absent and hence distinct from every recorded node.
              // Its children may fill pid, but pid itself must be a strict
              // descendant of whichever connected node provides the slot.
              if group_area > remaining ||
                group_area >= stock_area(node) ||
                (width == node.width && height == node.height) {
                continue
              }
              if sibling_axis_conflict(sorted_siblings, node) is Some((a, b)) {
                if blocked_pair is None {
                  blocked_pair = Some((node.id, a, b))
                }
                continue
              }
              if missing_parent_fits(
                  projection,
                  group_area,
                  node,
                  remaining,
                  direct_children.get(node.id).unwrap_or([]),
                ) {
                fit_count = fit_count + 1
                sole_ancestor = node.id
                eligible.push(index)
              }
            }
            eligible_ancestors[pid] = eligible
            footprints.push({
              id: pid,
              area: group_area,
              width,
              height,
              carrier_area,
              carrier_width,
              carrier_height,
              carriers,
              slots: eligible,
              slot: if fit_count == 1 {
                Some(eligible[0])
              } else {
                None
              },
            })
            if fit_count == 1 {
              forced_ancestor[pid] = sole_ancestor
            }
            if fit_count == 0 {
              let evidence = match blocked_pair {
                Some((node, a, b)) =>
                  "siblings \{a} and \{b} cannot separate on either axis of \{node}; group area = \{group_area} mm^2"
                None => "direct child area lower bound = \{group_area} mm^2"
              }
              issues.push(
                make_batch_issue(
                  ParentChildrenAreaExceeded,
                  "missing parent \{pid} fits a strictly larger connected consumed ancestor of root \{root_id} with separable siblings",
                  evidence,
                  "No connected ancestor meets the missing-parent group's area, axis and strict descent requirements.",
                  batch_id~,
                  stock_id=Some(pid),
                  board_id=Some(root_id),
                ),
              )
            }
            // Every non-root candidate is inside a connected root child.
            // Reuse the same feasibility checks for this exclusion bound.
            if !eligible.any(fn(index) { free_nodes[index].0.id != root_id }) {
              excluded[pid] = true
              if group_area > largest_group {
                largest_group = group_area
              }
            }
          }
          // Different missing-parent groups may be nested through absent
          // generations. Only currently available leaves are mutually
          // exclusive across such groups; never sum historical generations.
          let mut excluded_live = 0L
          let forced_live : Map[String, Int64] = Map([])
          let detached_live : Map[String, Int64] = Map([])
          let live_leaves : Array[(StockItem, String?, Int32?)] = []
          for item in inventory.items {
            if item.kind != ReusableRemnant ||
              item.status != Available ||
              item.origin_board_id != root_id {
              continue
            }
            let mut cur = item.parent_stock_id
            let mut missing_group = None
            let mut leaf_slot = None
            let visited : Map[String, Bool] = Map([])
            while cur is Some(pid) {
              if visited.contains(pid) {
                break
              }
              visited[pid] = true
              if eligible_ancestors.get(pid) is Some(slots) {
                missing_group = Some(pid)
                if slots.length() == 1 {
                  leaf_slot = Some(slots[0])
                }
                match
                  checked_add_i64(
                    detached_live.get(pid).unwrap_or(0L),
                    stock_area(item),
                  ) {
                  Some(next) => detached_live[pid] = next
                  None => bound_overflow = true
                }
              }
              match forced_ancestor.get(pid) {
                Some(ancestor_id) =>
                  match
                    checked_add_i64(
                      forced_live.get(ancestor_id).unwrap_or(0L),
                      stock_area(item),
                    ) {
                    Some(next) => forced_live[ancestor_id] = next
                    None => bound_overflow = true
                  }
                None => ()
              }
              if excluded.contains(pid) {
                match checked_add_i64(excluded_live, stock_area(item)) {
                  Some(next) => excluded_live = next
                  None => bound_overflow = true
                }
                break
              }
              match by_id.get(pid) {
                Some(parent) => cur = parent.parent_stock_id
                None => break
              }
            }
            live_leaves.push((item, missing_group, leaf_slot))
          }
          let named_groups : Array[(String, Int64, Array[Int32])] = []
          for pid, area in detached_live {
            named_groups.push(
              (pid, area, eligible_ancestors.get(pid).unwrap_or([])),
            )
          }
          let groups = ordered_history_groups(named_groups)
          if !bound_overflow {
            let capacities = free_nodes.map(fn(entry) { entry.1 })
            let consumed : Array[HistoricalFootprint] = []
            for item in inventory.items {
              if item.kind != ReusableRemnant ||
                item.status != Consumed ||
                item.origin_board_id != root_id {
                continue
              }
              let slot = match item.parent_stock_id {
                Some(pid) =>
                  match eligible_ancestors.get(pid) {
                    Some(slots) if slots.length() == 1 => Some(slots[0])
                    _ => None
                  }
                None => None
              }
              let area = stock_area(item)
              if area > 0L {
                consumed.push({
                  id: item.id,
                  area,
                  width: item.width,
                  height: item.height,
                  carrier_area: area,
                  carrier_width: item.width,
                  carrier_height: item.height,
                  carriers: [(area, item.width, item.height)],
                  slot,
                  slots: [],
                })
              }
            }
            let live_capacity = check_joint_history_capacity(groups, capacities)
            match
              historical_footprint_conflict(
                footprints,
                consumed,
                live_leaves,
                capacities,
                stock_area(root),
              ) {
              Some((first, second)) =>
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "provably disjoint historical footprints fit connected residual capacity",
                    "incompatible history at \{first} and \{second}",
                    "A set of mutually exclusive historical groups and current leaves exceeds its known capacity.",
                    batch_id~,
                    stock_id=Some(first),
                    board_id=Some(root_id),
                  ),
                )
              None =>
                match
                  historical_scope_thresholds(
                    footprints,
                    capacities,
                    stock_area(root),
                  ) {
                  Fits => ()
                  Impossible =>
                    issues.push(
                      make_batch_issue(
                        ParentChildrenAreaExceeded,
                        "simultaneously non-nesting historical groups fit eligible residual slots",
                        "threshold footprint sum or slot assignment exceeds capacity",
                        "Mutually exclusive historical groups cannot jointly fit their known origin or eligible residual slots.",
                        batch_id~,
                        stock_id=Some(root_id),
                        board_id=Some(root_id),
                      ),
                    )
                  Unresolved if live_capacity is Fits =>
                    issues.push(
                      make_batch_issue(
                        HistoryCapacityUnresolved,
                        "verified residual capacity for simultaneously non-nesting groups",
                        "bounded slot assignment search remained unresolved",
                        "Could not verify historical slot capacity with the available records. This does not establish geometric infeasibility.",
                        batch_id~,
                        stock_id=Some(root_id),
                        board_id=Some(root_id),
                      ),
                    )
                  Unresolved => ()
                }
            }
            match live_capacity {
              Fits if !detached_live.is_empty() &&
                joint_missing_area_conflict(
                  live_leaves, detached_live, free_nodes, eligible_ancestors,
                ) =>
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "live leaves and their missing parents fit the residual slots",
                    "insufficient area for distinct missing-parent margins",
                    "The residual slots cannot hold all live leaves and the required parent margins.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
              Fits if detached_live.length() > 1 &&
                joint_missing_span_conflict(
                  live_leaves, eligible_ancestors, free_nodes,
                ) =>
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "large live remnants fit their eligible slots",
                    "too many distinct missing parents for the available spans",
                    "The eligible slots cannot separate all large live remnants and their missing parents.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
              Fits if eligible_ancestors.length() > 1 &&
                (
                  full_span_slot_conflict(
                    eligible_ancestors,
                    free_nodes,
                    direct_children,
                    transpose=false,
                  ) ||
                  full_span_slot_conflict(
                    eligible_ancestors,
                    free_nodes,
                    direct_children,
                    transpose=true,
                  )
                ) =>
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "full-span groups fit eligible slots with strict parent margins",
                    "no assignment meets the required span bounds",
                    "Full-span remnants leave too little room for their missing parents.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
              Fits => ()
              Impossible =>
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "joint placement of disjoint available missing-parent groups",
                    "necessary capacity bound failed or all assignments exhausted",
                    "Available disconnected groups cannot jointly fit connected ancestor capacities.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
              Unresolved =>
                issues.push(
                  make_batch_issue(
                    HistoryCapacityUnresolved,
                    "verified joint capacity assignment",
                    "bounded search could not establish an assignment",
                    "Historical inventory capacity remains unresolved; provide additional lineage or a smaller verifiable snapshot before using this inventory. This does not prove geometric infeasibility.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
            }
          }
          // Every known descendant of a forced missing-parent group shares
          // its residual slot. Keep unrelated connected items out of this
          // bound: their direct-child areas were already subtracted.
          let forced_rows : Map[String, Array[StockItem]] = Map([])
          for pid, ancestor in forced_ancestor {
            let stack = direct_children.get(pid).unwrap_or([]).copy()
            let visited : Map[String, Bool] = Map([])
            while stack.pop() is Some(row) {
              if visited.contains(row.id) {
                continue
              }
              visited[row.id] = true
              match forced_rows.get(ancestor) {
                Some(rows) => rows.push(row)
                None => forced_rows[ancestor] = [row]
              }
              for child in direct_children.get(row.id).unwrap_or([]) {
                stack.push(child)
              }
            }
          }
          for (node, remaining) in free_nodes {
            let forced = forced_rows.get(node.id).unwrap_or([])
            let available = forced.filter(fn(row) { row.status == Available })
            if !available.is_empty() &&
              (node.id != root_id || !known_children.is_empty()) {
              // Recorded direct children consume separate material. Include
              // them once, never their descendants as additional siblings.
              let direct = direct_children.get(node.id).unwrap_or([])
              for known in direct {
                available.push(known)
              }
              if available.length() > 1 &&
                StockProjection::new(available).live_conflict(
                  node, direct, remaining, by_id,
                ) {
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "forced live remnants fit outside existing children of \{node.id}",
                    "forced stock or its required parents exceed the residual space of the connected ancestor",
                    "The available remnants and known direct children cannot share this slot.",
                    batch_id~,
                    stock_id=Some(node.id),
                    board_id=Some(root_id),
                  ),
                )
              }
            }
            if historical_antichain_exceeds(forced, remaining) {
              issues.push(
                make_batch_issue(
                  ParentChildrenAreaExceeded,
                  "disjoint historical items fit the forced residual slot",
                  "strict dimension antichain exceeds residual capacity",
                  "Mutually incomparable items exceed their shared residual slot.",
                  batch_id~,
                  stock_id=Some(node.id),
                  board_id=Some(root_id),
                ),
              )
            }
            let forced_area = forced_live.get(node.id).unwrap_or(0L)
            if forced_area > remaining {
              issues.push(
                make_batch_issue(
                  ParentChildrenAreaExceeded,
                  "available disconnected descendant area forced into \{node.id} <= \{remaining} mm^2",
                  "forced available area = \{forced_area} mm^2",
                  "Available remnants from missing-parent groups exceed their only possible connected ancestor's remaining area.",
                  batch_id~,
                  stock_id=Some(node.id),
                  board_id=Some(root_id),
                ),
              )
            }
          }
          let outside = if largest_group > excluded_live {
            largest_group
          } else {
            excluded_live
          }
          match checked_add_i64(known_area, outside) {
            Some(lower_bound) =>
              if lower_bound > stock_area(root) {
                issues.push(
                  make_batch_issue(
                    ParentChildrenAreaExceeded,
                    "provably disjoint history under root \{root_id} <= \{stock_area(root)} mm^2",
                    "known direct children \{known_area} + excluded branch lower bound \{outside} = \{lower_bound} mm^2",
                    "Missing-parent branch cannot fit any consumed direct child of the known root and exceeds its remaining area.",
                    batch_id~,
                    stock_id=Some(root_id),
                    board_id=Some(root_id),
                  ),
                )
              }
            None => bound_overflow = true
          }
          if bound_overflow {
            issues.push(
              make_batch_issue(
                ArithmeticOverflow,
                "historical root lower bound <= \{MAX_SAFE_AREA}",
                "overflow",
                "Historical root area lower bound overflowed safe Int64 bounds.",
                batch_id~,
                stock_id=Some(root_id),
                board_id=Some(root_id),
              ),
            )
          }
          if !active_overflow {
            let root_area = stock_area(root)
            if active_sum > root_area {
              issues.push(
                make_batch_issue(
                  ParentChildrenAreaExceeded,
                  "known origin board \{root_id} current available descendant area <= \{root_area} mm^2 (only Available remnants counted; consumed intermediate stock is not double-counted)",
                  "current available descendant area = \{active_sum} mm^2 across \{format_strings(active_ids)}",
                  "Cumulative currently available descendant remnants exceed the known origin board area while an intermediate parent is absent.",
                  batch_id~,
                  stock_id=Some(root_id),
                  board_id=Some(root_id),
                ),
              )
            }
          }
        }
      None => ()
    }
  }

  issues
}

///|
/// Add a new raw board to inventory, enforcing uniqueness, valid dimensions, Available status,
/// and global inventory integrity (including preventing conflicts with pre-existing historical remnants).
pub fn Inventory::add_new_board(
  self : Inventory,
  item : StockItem,
) -> Result[Unit, BatchValidationIssue] {
  if item.kind != NewBoard {
    return Err(
      make_batch_issue(
        InvalidStockItem,
        "StockKind::NewBoard",
        "ReusableRemnant",
        "add_new_board only accepts NewBoard items.",
        stock_id=Some(item.id),
      ),
    )
  }
  if item.status != Available {
    return Err(
      make_batch_issue(
        StockStateMismatch,
        "Available",
        "non-Available",
        "New board must enter inventory with Available status.",
        stock_id=Some(item.id),
      ),
    )
  }
  if self.get(item.id) != None {
    return Err(
      make_batch_issue(
        DuplicateStockId,
        "unique stock id",
        item.id,
        "Stock ID already exists in inventory.",
        stock_id=Some(item.id),
      ),
    )
  }
  self.items.push(item)
  let integrity_errs = validate_inventory_integrity(self)
  if integrity_errs.length() > 0 {
    ignore(self.items.pop())
    return Err(integrity_errs[0])
  }
  Ok(())
}

///|
/// Add a reusable remnant to inventory, rejecting duplicates, scrapped status, parent double-counting,
/// oversized/conflicting parent metadata, duplicate source claims, and lineage cycles.
pub fn Inventory::add_remnant(
  self : Inventory,
  item : StockItem,
) -> Result[Unit, BatchValidationIssue] {
  if item.kind != ReusableRemnant {
    return Err(
      make_batch_issue(
        InvalidStockItem,
        "StockKind::ReusableRemnant",
        "NewBoard",
        "add_remnant only accepts ReusableRemnant items.",
        stock_id=Some(item.id),
      ),
    )
  }
  if item.status == Scrapped {
    return Err(
      make_batch_issue(
        StockScrapped,
        "Available",
        "Scrapped",
        "Scrapped material cannot be admitted into reusable inventory.",
        stock_id=Some(item.id),
      ),
    )
  }
  if item.status != Available {
    return Err(
      make_batch_issue(
        StockStateMismatch,
        "Available",
        "Consumed",
        "Remnant must enter inventory with Available status.",
        stock_id=Some(item.id),
      ),
    )
  }
  if self.get(item.id) != None {
    return Err(
      make_batch_issue(
        DuplicateStockId,
        "unique stock id",
        item.id,
        "Remnant ID already exists in inventory.",
        stock_id=Some(item.id),
      ),
    )
  }
  self.items.push(item)
  let integrity_errs = validate_inventory_integrity(self)
  if integrity_errs.length() > 0 {
    ignore(self.items.pop())
    return Err(integrity_errs[0])
  }
  Ok(())
}

///|
/// Filter Available stock items compatible with a requested material, thickness, grain,
/// and minimum dimensions (respecting rotation & grain).
pub fn Inventory::filter_compatible(
  self : Inventory,
  material : String,
  thickness : Int32,
  grain : GrainDirection,
  width : Int32,
  height : Int32,
  allow_rotate : Bool,
) -> Array[StockItem] {
  let out : Array[StockItem] = []
  for item in self.items {
    if item.status != Available {
      continue
    }
    if item.material != material || item.thickness != thickness {
      continue
    }
    let unrot_ok = grain_rotation_valid(item.grain, grain, false) &&
      width <= item.width &&
      height <= item.height
    let rot_ok = allow_rotate &&
      grain_rotation_valid(item.grain, grain, true) &&
      height <= item.width &&
      width <= item.height
    if unrot_ok || rot_ok {
      out.push(item)
    }
  }
  out
}

///|
/// Follow the recorded lineage from the stock ID. When a parent is absent,
/// the chain ends at that missing ID, which need not be the origin board.
/// Returns `Ok([stock_id, parent_id, ..., root_id])` or `Err(LineageCycleDetected / StockNotFound)`.
pub fn Inventory::trace_lineage(
  self : Inventory,
  stock_id : String,
) -> Result[Array[String], BatchValidationIssue] {
  let by_id : Map[String, StockItem] = Map([])
  for item in self.items {
    by_id[item.id] = item
  }
  if !by_id.contains(stock_id) {
    return Err(
      make_batch_issue(
        StockNotFound,
        "existing stock id",
        stock_id,
        "Cannot trace lineage for non-existent stock ID.",
        stock_id=Some(stock_id),
      ),
    )
  }
  let chain : Array[String] = []
  let visited : Map[String, Bool] = Map([])
  let mut cur : String? = Some(stock_id)
  while true {
    match cur {
      None => break
      Some(id) => {
        if visited.contains(id) {
          return Err(
            make_batch_issue(
              LineageCycleDetected,
              "acyclic parent lineage chain",
              "cycle revisiting \{id}",
              "Cycle detected in material lineage parent_stock_id chain.",
              stock_id=Some(id),
            ),
          )
        }
        visited[id] = true
        chain.push(id)
        match by_id.get(id) {
          Some(item) => cur = item.parent_stock_id
          None => break
        }
      }
    }
  }
  Ok(chain)
}

///|
/// Atomically commit a batch plan and optional added new boards to this inventory.
/// Runs the full independent cross-batch validator first; if validation fails,
/// `self` is guaranteed to remain completely unchanged (no partial consumption).
pub fn Inventory::commit_batch(
  self : Inventory,
  added_new_boards : Array[StockItem],
  order : BatchOrder,
  plan : MultiBoardPlan,
  closing_inventory : Inventory,
) -> BatchValidationResult {
  let res = validate_batch_transition(
    self, added_new_boards, order, plan, closing_inventory,
  )
  if res.is_valid {
    self.items.clear()
    for item in closing_inventory.items {
      self.items.push(item)
    }
  }
  res
}
