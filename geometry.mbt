///|
/// Exact area of a rectangle in mm^2, promoting to Int64 before multiplication.
pub fn rect_area(r : Rect) -> Int64 {
  r.width.to_int64() * r.height.to_int64()
}

///|
/// Exact area of a raw stock board in mm^2, promoting to Int64 before multiplication.
pub fn board_area(b : Board) -> Int64 {
  b.width.to_int64() * b.height.to_int64()
}

///|
/// Exact area of a requested part in mm^2, promoting to Int64 before multiplication.
pub fn part_area(p : Part) -> Int64 {
  p.width.to_int64() * p.height.to_int64()
}

///|
/// Check whether two half-open integer rectangles strictly overlap (positive intersection area).
/// Uses Int64 coordinates to prevent overflow on arbitrary inputs.
pub fn rects_overlap(a : Rect, b : Rect) -> Bool {
  let ax1 = a.x.to_int64()
  let ay1 = a.y.to_int64()
  let ax2 = ax1 + a.width.to_int64()
  let ay2 = ay1 + a.height.to_int64()
  let bx1 = b.x.to_int64()
  let by1 = b.y.to_int64()
  let bx2 = bx1 + b.width.to_int64()
  let by2 = by1 + b.height.to_int64()
  ax1 < bx2 && bx1 < ax2 && ay1 < by2 && by1 < ay2
}

///|
/// Check whether half-open rectangle `inner` is completely contained inside `outer`.
/// Uses Int64 coordinates to prevent overflow on arbitrary inputs.
pub fn rect_contains(outer : Rect, inner : Rect) -> Bool {
  let ox1 = outer.x.to_int64()
  let oy1 = outer.y.to_int64()
  let ox2 = ox1 + outer.width.to_int64()
  let oy2 = oy1 + outer.height.to_int64()
  let ix1 = inner.x.to_int64()
  let iy1 = inner.y.to_int64()
  let ix2 = ix1 + inner.width.to_int64()
  let iy2 = iy1 + inner.height.to_int64()
  inner.width > 0 &&
  inner.height > 0 &&
  ix1 >= ox1 &&
  iy1 >= oy1 &&
  ix2 <= ox2 &&
  iy2 <= oy2
}

///|
/// Compute the usable (post-trim) rectangle from a validated board and rules.
/// Returns None if trim removes the entire board or causes non-positive usable dimensions.
pub fn compute_usable_rect(board : Board, rules : CutRules) -> Rect? {
  if board.width <= 0 ||
    board.height <= 0 ||
    board.width > MAX_DIMENSION ||
    board.height > MAX_DIMENSION {
    return None
  }
  if rules.trim_left < 0 ||
    rules.trim_right < 0 ||
    rules.trim_top < 0 ||
    rules.trim_bottom < 0 ||
    rules.trim_left > MAX_TRIM ||
    rules.trim_right > MAX_TRIM ||
    rules.trim_top > MAX_TRIM ||
    rules.trim_bottom > MAX_TRIM {
    return None
  }
  let uw = board.width.to_int64() -
    rules.trim_left.to_int64() -
    rules.trim_right.to_int64()
  let uh = board.height.to_int64() -
    rules.trim_top.to_int64() -
    rules.trim_bottom.to_int64()
  if uw <= 0L || uh <= 0L {
    return None
  }
  Some({
    x: rules.trim_left,
    y: rules.trim_top,
    width: uw.to_int(),
    height: uh.to_int(),
  })
}

///|
/// Compute exact four-side trim loss in mm^2 without double-counting corners.
/// trim_loss = board_area - usable_area.
pub fn compute_trim_loss(board : Board, usable : Rect) -> Int64 {
  board_area(board) - rect_area(usable)
}

///|
/// Validate board dimensions against positivity and safe integer upper bounds.
pub fn validate_board(board : Board) -> Array[ValidationIssue] {
  let issues : Array[ValidationIssue] = []
  if board.width <= 0 {
    issues.push(
      make_issue(
        InvalidBoardDimension,
        "width > 0",
        "width = \{board.width}",
        "Board width must be a positive integer (mm).",
      ),
    )
  } else if board.width > MAX_DIMENSION {
    issues.push(
      make_issue(
        DimensionOverflow,
        "width <= \{MAX_DIMENSION}",
        "width = \{board.width}",
        "Board width exceeds safe integer limit.",
      ),
    )
  }
  if board.height <= 0 {
    issues.push(
      make_issue(
        InvalidBoardDimension,
        "height > 0",
        "height = \{board.height}",
        "Board height must be a positive integer (mm).",
      ),
    )
  } else if board.height > MAX_DIMENSION {
    issues.push(
      make_issue(
        DimensionOverflow,
        "height <= \{MAX_DIMENSION}",
        "height = \{board.height}",
        "Board height exceeds safe integer limit.",
      ),
    )
  }
  issues
}

///|
/// Validate process rules (kerf, four-side trims, max_stages) and usable area on a board.
pub fn validate_rules(
  board : Board,
  rules : CutRules,
) -> Array[ValidationIssue] {
  let issues : Array[ValidationIssue] = []
  if rules.kerf < 0 {
    issues.push(
      make_issue(
        InvalidKerf,
        "kerf >= 0",
        "kerf = \{rules.kerf}",
        "Kerf width must be a non-negative integer (mm).",
      ),
    )
  } else if rules.kerf > MAX_KERF {
    issues.push(
      make_issue(
        DimensionOverflow,
        "kerf <= \{MAX_KERF}",
        "kerf = \{rules.kerf}",
        "Kerf width exceeds safe integer limit.",
      ),
    )
  }
  if rules.trim_left < 0 ||
    rules.trim_right < 0 ||
    rules.trim_top < 0 ||
    rules.trim_bottom < 0 {
    issues.push(
      make_issue(
        InvalidTrim,
        "all trims >= 0",
        "left=\{rules.trim_left}, right=\{rules.trim_right}, top=\{rules.trim_top}, bottom=\{rules.trim_bottom}",
        "All four trim allowances must be non-negative integers (mm).",
      ),
    )
  } else if rules.trim_left > MAX_TRIM ||
    rules.trim_right > MAX_TRIM ||
    rules.trim_top > MAX_TRIM ||
    rules.trim_bottom > MAX_TRIM {
    issues.push(
      make_issue(
        DimensionOverflow,
        "all trims <= \{MAX_TRIM}",
        "left=\{rules.trim_left}, right=\{rules.trim_right}, top=\{rules.trim_top}, bottom=\{rules.trim_bottom}",
        "Trim allowance exceeds safe integer limit.",
      ),
    )
  }
  if rules.max_stages != 2 && rules.max_stages != 3 {
    issues.push(
      make_issue(
        InvalidMaxStages,
        "max_stages in {2, 3}",
        "max_stages = \{rules.max_stages}",
        "Phase 1 supports only 2-stage or 3-stage guillotine cutting.",
      ),
    )
  }
  if board.width > 0 &&
    board.height > 0 &&
    board.width <= MAX_DIMENSION &&
    board.height <= MAX_DIMENSION &&
    rules.trim_left >= 0 &&
    rules.trim_right >= 0 &&
    rules.trim_top >= 0 &&
    rules.trim_bottom >= 0 &&
    rules.trim_left <= MAX_TRIM &&
    rules.trim_right <= MAX_TRIM &&
    rules.trim_top <= MAX_TRIM &&
    rules.trim_bottom <= MAX_TRIM {
    let uw = board.width.to_int64() -
      rules.trim_left.to_int64() -
      rules.trim_right.to_int64()
    let uh = board.height.to_int64() -
      rules.trim_top.to_int64() -
      rules.trim_bottom.to_int64()
    if uw <= 0L || uh <= 0L {
      issues.push(
        make_issue(
          EmptyUsableArea,
          "usable width > 0 and usable height > 0",
          "usable = \{uw} x \{uh}",
          "Usable area after four-side trim must be strictly positive.",
        ),
      )
    }
  }
  issues
}

///|
/// Validate the requested parts list: non-empty, count limit, positive dimensions within bounds,
/// non-empty and unique IDs.
pub fn validate_parts(parts : Array[Part]) -> Array[ValidationIssue] {
  let issues : Array[ValidationIssue] = []
  if parts.length() == 0 {
    issues.push(
      make_issue(
        EmptyPartsList,
        "parts.length() > 0",
        "0",
        "At least one requested part is required.",
      ),
    )
    return issues
  }
  if parts.length() > MAX_PARTS {
    issues.push(
      make_issue(
        TooManyParts,
        "parts.length() <= \{MAX_PARTS}",
        "\{parts.length()}",
        "Number of requested parts exceeds safe Phase 1 limit.",
      ),
    )
    return issues
  }
  let seen : Map[String, Bool] = Map([])
  for part in parts {
    if is_blank(part.id) {
      issues.push(
        make_issue(
          EmptyPartId,
          "non-blank part id",
          "\"\{part.id}\"",
          "Part ID must not be empty or Unicode whitespace-only.",
          part_id=Some(part.id),
        ),
      )
    } else if seen.contains(part.id) {
      issues.push(
        make_issue(
          DuplicatePartId,
          "unique part id",
          part.id,
          "Duplicate part ID in requested parts list.",
          part_id=Some(part.id),
        ),
      )
    } else {
      seen[part.id] = true
    }
    if part.width <= 0 {
      issues.push(
        make_issue(
          InvalidPartDimension,
          "width > 0",
          "width = \{part.width}",
          "Part width must be positive (mm).",
          part_id=Some(part.id),
        ),
      )
    } else if part.width > MAX_DIMENSION {
      issues.push(
        make_issue(
          DimensionOverflow,
          "width <= \{MAX_DIMENSION}",
          "width = \{part.width}",
          "Part width exceeds safe integer limit.",
          part_id=Some(part.id),
        ),
      )
    }
    if part.height <= 0 {
      issues.push(
        make_issue(
          InvalidPartDimension,
          "height > 0",
          "height = \{part.height}",
          "Part height must be positive (mm).",
          part_id=Some(part.id),
        ),
      )
    } else if part.height > MAX_DIMENSION {
      issues.push(
        make_issue(
          DimensionOverflow,
          "height <= \{MAX_DIMENSION}",
          "height = \{part.height}",
          "Part height exceeds safe integer limit.",
          part_id=Some(part.id),
        ),
      )
    }
  }
  issues
}

///|
/// Validate the full planning problem input (board, rules, parts).
pub fn validate_problem(
  board : Board,
  rules : CutRules,
  parts : Array[Part],
) -> Array[ValidationIssue] {
  let issues : Array[ValidationIssue] = []
  for issue in validate_board(board) {
    issues.push(issue)
  }
  for issue in validate_rules(board, rules) {
    issues.push(issue)
  }
  for issue in validate_parts(parts) {
    issues.push(issue)
  }
  issues
}
