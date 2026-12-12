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
  // 5. Direct-child cumulative area upper bound and sibling batch consistency per parent.
  //    Aggregates ALL direct child remnants of each parent_stock_id regardless of child status
  //    (Available, Consumed, Scrapped), without double-counting grandchildren.
  //    Verification boundary: cumulative area <= parent_area is a necessary condition for
  //    historical snapshots lacking original cut trees, not a proof of geometric realizability.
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
    let mut cum_area = 0L
    let mut area_overflowed = false
    let child_ids : Array[String] = []

    for child in children {
      child_ids.push(child.id)
      if child.source_batch_id.length() > 0 {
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
/// Validate basic invariants of a single StockItem.
pub fn validate_stock_item(
  item : StockItem,
  batch_id~ : String? = None,
) -> Array[BatchValidationIssue] {
  let issues : Array[BatchValidationIssue] = []
  if item.id.length() == 0 {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-empty stock id",
        "\"\"",
        "Stock item ID must not be empty.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.origin_board_id.length() == 0 {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-empty origin_board_id",
        "\"\"",
        "Stock item origin_board_id must not be empty.",
        batch_id~,
        stock_id=Some(item.id),
      ),
    )
  }
  if item.material.length() == 0 {
    issues.push(
      make_batch_issue(
        InvalidStockItem,
        "non-empty material",
        "\"\"",
        "Stock item material must not be empty.",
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
    ReusableRemnant =>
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
          if pid.length() == 0 || pid == item.id {
            issues.push(
              make_batch_issue(
                LineageCycleDetected,
                "non-empty parent_stock_id != self",
                pid,
                "ReusableRemnant parent_stock_id is empty or self-referential.",
                batch_id~,
                stock_id=Some(item.id),
              ),
            )
          }
      }
  }
  // 5. Direct-child cumulative area upper bound and sibling batch consistency per parent.
  //    Aggregates ALL direct child remnants of each parent_stock_id regardless of child status
  //    (Available, Consumed, Scrapped), without double-counting grandchildren.
  //    Verification boundary: cumulative area <= parent_area is a necessary condition for
  //    historical snapshots lacking original cut trees, not a proof of geometric realizability.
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
    let mut cum_area = 0L
    let mut area_overflowed = false
    let child_ids : Array[String] = []

    for child in children {
      child_ids.push(child.id)
      if child.source_batch_id.length() > 0 {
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
  // and strict parent-child consistency whenever parent exists in the snapshot.
  let source_keys : Map[String, String] = Map([])
  for item in inventory.items {
    if item.kind == ReusableRemnant {
      match (item.parent_stock_id, item.source_node_id) {
        (Some(pid), Some(nid)) => {
          let key = "\{pid}|\{item.source_batch_id}|\{nid}"
          match source_keys.get(key) {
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
            None => source_keys[key] = item.id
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
              if item.width > parent.width ||
                item.height > parent.height ||
                stock_area(item) > stock_area(parent) {
                issues.push(
                  make_batch_issue(
                    RemnantExceedsParent,
                    "dimensions <= parent \{parent.width}x\{parent.height}",
                    "remnant \{item.width}x\{item.height}",
                    "Child remnant dimensions or area exceed its known parent stock item.",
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
            None => ()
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
    let mut cum_area = 0L
    let mut area_overflowed = false
    let child_ids : Array[String] = []

    for child in children {
      child_ids.push(child.id)
      if child.source_batch_id.length() > 0 {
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
/// Trace the full material lineage chain starting from `stock_id` back through parent_stock_id.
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
