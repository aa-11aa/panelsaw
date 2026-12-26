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
