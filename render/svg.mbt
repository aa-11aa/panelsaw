///|
/// XML 1.0 (Fifth Edition) Char production:
/// #x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF].
fn is_xml_1_0_char(c : Char) -> Bool {
  let cp = c.to_int()
  cp == 0x09 ||
  cp == 0x0A ||
  cp == 0x0D ||
  (cp >= 0x20 && cp <= 0xD7FF) ||
  (cp >= 0xE000 && cp <= 0xFFFD) ||
  (cp >= 0x10000 && cp <= 0x10FFFF)
}

///|
/// Make a JSON-valid but XML-1.0-invalid scalar visible as a deterministic
/// escaped code point instead of emitting a document XML parsers reject.
fn write_xml_invalid_escape(buf : StringBuilder, c : Char) -> Unit {
  buf.write_string("\\u{")
  buf.write_string(c.to_int().to_string())
  buf.write_string("}")
}

///|
/// Escape XML special characters so arbitrary part IDs, Chinese labels, and messages
/// produce strictly well-formed standalone SVG/XML without injection.
pub fn escape_xml(s : String) -> String {
  let buf = StringBuilder()
  for c in s {
    if c == '&' {
      buf.write_string("&amp;")
    } else if c == '<' {
      buf.write_string("&lt;")
    } else if c == '>' {
      buf.write_string("&gt;")
    } else if c == '"' {
      buf.write_string("&quot;")
    } else if c == '\'' {
      buf.write_string("&apos;")
    } else if !is_xml_1_0_char(c) {
      write_xml_invalid_escape(buf, c)
    } else {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
/// Truncate a display label safely by character count for tight SVG boxes.
fn truncate_label(s : String, max_chars : Int32) -> String {
  let chars : Array[Char] = []
  for c in s {
    chars.push(c)
    if chars.length() > max_chars {
      break
    }
  }
  if chars.length() <= max_chars {
    return s
  }
  let buf = StringBuilder()
  let keep = if max_chars > 3 { max_chars - 3 } else { max_chars }
  for i = 0; i < keep; i = i + 1 {
    buf.write_char(chars[i])
  }
  if max_chars > 3 {
    buf.write_string("...")
  }
  buf.to_string()
}

///|
/// Format a Double to 2 decimal places deterministically for SVG coordinates.
fn fmt2(v : Double) -> String {
  let scaled = (v * 100.0 + (if v >= 0.0 { 0.5 } else { -0.5 })).to_int64()
  let neg = scaled < 0L
  let abs_s = if neg { -scaled } else { scaled }
  let whole = abs_s / 100L
  let frac = abs_s % 100L
  let f_str = if frac < 10L { "0\{frac}" } else { "\{frac}" }
  if neg {
    "-\{whole}.\{f_str}"
  } else {
    "\{whole}.\{f_str}"
  }
}

///|
/// Render one CutReplay board panel into an SVG `<g>` group at vertical offset `y_offset`,
/// returning the total pixel height consumed by this board section.
fn render_board_section(
  buf : StringBuilder,
  rep : @replay.CutReplay,
  title : String,
  y_offset : Double,
  canvas_w : Double,
  batch_valid~ : Bool = true,
) -> Double {
  let pad_x = 36.0
  let draw_max_w = canvas_w - 2.0 * pad_x
  let draw_max_h = 340.0

  let bw = if rep.board.width > 0 {
    rep.board.width.to_double()
  } else {
    1000.0
  }
  let bh = if rep.board.height > 0 {
    rep.board.height.to_double()
  } else {
    500.0
  }
  let scale_x = draw_max_w / bw
  let scale_y = draw_max_h / bh
  let scale = if scale_x < scale_y { scale_x } else { scale_y }
  let draw_w = bw * scale
  let draw_h = bh * scale
  let origin_x = pad_x + (draw_max_w - draw_w) / 2.0
  let header_h = 54.0
  let board_y = y_offset + header_h

  // Section header
  buf.write_string("  <g class=\"board-section\">\n")
  buf.write_string(
    "    <rect x=\"16\" y=\"\{fmt2(y_offset)}\" width=\"\{fmt2(canvas_w - 32.0)}\" height=\"40\" rx=\"6\" fill=\"#f8fafc\" stroke=\"#cbd5e1\" stroke-width=\"1\"/>\n",
  )
  let (status_text, status_color, status_bg) = if !rep.is_valid {
    ("INVALID / 校验失败", "#b91c1c", "#fee2e2")
  } else if !batch_valid {
    ("单板有效，整批未通过", "#92400e", "#fef3c7")
  } else {
    ("VALID / 校验通过", "#15803d", "#dcfce7")
  }
  buf.write_string(
    "    <text x=\"28\" y=\"\{fmt2(y_offset + 25.0)}\" font-size=\"14\" font-weight=\"bold\" fill=\"#0f172a\">\{escape_xml(title)} — \{rep.board.width} x \{rep.board.height} mm (kerf=\{rep.rules.kerf} mm, max_stages=\{rep.rules.max_stages})</text>\n",
  )
  buf.write_string(
    "    <rect x=\"\{fmt2(canvas_w - 196.0)}\" y=\"\{fmt2(y_offset + 8.0)}\" width=\"168\" height=\"24\" rx=\"4\" fill=\"\{status_bg}\" stroke=\"\{status_color}\" stroke-width=\"1\"/>\n",
  )
  buf.write_string(
    "    <text x=\"\{fmt2(canvas_w - 112.0)}\" y=\"\{fmt2(y_offset + 24.0)}\" text-anchor=\"middle\" font-size=\"12\" font-weight=\"bold\" fill=\"\{status_color}\">\{escape_xml(status_text)}</text>\n",
  )

  // Raw stock board outer rectangle (trim background)
  buf.write_string(
    "    <rect x=\"\{fmt2(origin_x)}\" y=\"\{fmt2(board_y)}\" width=\"\{fmt2(draw_w)}\" height=\"\{fmt2(draw_h)}\" fill=\"#e2e8f0\" stroke=\"#334155\" stroke-width=\"2\"/>\n",
  )

  // Four-side trim bands (exact mm geometry)
  match rep.usable_rect {
    Some(u) => {
      let ux = origin_x + u.x.to_double() * scale
      let uy = board_y + u.y.to_double() * scale
      let uw = u.width.to_double() * scale
      let uh = u.height.to_double() * scale
      if rep.rules.trim_left > 0 ||
        rep.rules.trim_right > 0 ||
        rep.rules.trim_top > 0 ||
        rep.rules.trim_bottom > 0 {
        buf.write_string(
          "    <rect x=\"\{fmt2(ux)}\" y=\"\{fmt2(uy)}\" width=\"\{fmt2(uw)}\" height=\"\{fmt2(uh)}\" fill=\"#ffffff\" stroke=\"#64748b\" stroke-width=\"1\" stroke-dasharray=\"4,2\"/>\n",
        )
      } else {
        buf.write_string(
          "    <rect x=\"\{fmt2(ux)}\" y=\"\{fmt2(uy)}\" width=\"\{fmt2(uw)}\" height=\"\{fmt2(uh)}\" fill=\"#ffffff\"/>\n",
        )
      }
    }
    None => ()
  }

  // Render leaf panels (or active panels if invalid)
  let final_step = rep.steps.length()
  let frame_opt = @replay.reconstruct_frame(rep, final_step)
  let panel_rows : Array[String] = []
  match frame_opt {
    Some(frame) =>
      for idx = 0; idx < frame.panels.length(); idx = idx + 1 {
        let p = frame.panels[idx]
        let px = origin_x + p.rect.x.to_double() * scale
        let py = board_y + p.rect.y.to_double() * scale
        let pw = p.rect.width.to_double() * scale
        let ph = p.rect.height.to_double() * scale
        let (fill, stroke, tag, desc) = match p.role {
          FinishedPart(pid, rot) => {
            let rtag = if rot { " [R]" } else { "" }
            (
              "#dbeafe",
              "#1d4ed8",
              "\{pid}\{rtag}",
              "PART \{pid}\{rtag} (\{p.rect.width}x\{p.rect.height} mm @ \{p.rect.x},\{p.rect.y})",
            )
          }
          ReusableRemnant(rid) =>
            (
              "#dcfce7",
              "#15803d",
              "REM \{rid}",
              "REUSABLE \{rid} (\{p.rect.width}x\{p.rect.height} mm @ \{p.rect.x},\{p.rect.y})",
            )
          Scrap =>
            (
              "url(#scrap-hatch)",
              "#64748b",
              "SCRAP",
              "SCRAP node=\{p.node_id} (\{p.rect.width}x\{p.rect.height} mm @ \{p.rect.x},\{p.rect.y})",
            )
          UnclassifiedRemnant =>
            (
              "#dcfce7",
              "#15803d",
              "REM N\{p.node_id}",
              "REMNANT node=\{p.node_id} (\{p.rect.width}x\{p.rect.height} mm @ \{p.rect.x},\{p.rect.y})",
            )
          Active =>
            (
              "#fef9c3",
              "#a16207",
              "ACT N\{p.node_id}",
              "ACTIVE node=\{p.node_id} (\{p.rect.width}x\{p.rect.height} mm @ \{p.rect.x},\{p.rect.y})",
            )
        }
        buf.write_string(
          "    <rect x=\"\{fmt2(px)}\" y=\"\{fmt2(py)}\" width=\"\{fmt2(pw)}\" height=\"\{fmt2(ph)}\" fill=\"\{fill}\" stroke=\"\{stroke}\" stroke-width=\"1.2\"/>\n",
        )
        let cx = px + pw / 2.0
        let cy = py + ph / 2.0
        let dim_label = "\{p.rect.width}x\{p.rect.height}"
        // Adaptive label width so long IDs never overflow their panel rectangle
        if pw >= 104.0 && ph >= 44.0 {
          let raw_max = (pw / 7.2).to_int() - 2
          let max_ch = if raw_max < 4 {
            4
          } else if raw_max > 22 {
            22
          } else {
            raw_max
          }
          buf.write_string(
            "    <text x=\"\{fmt2(cx)}\" y=\"\{fmt2(cy - 4.0)}\" text-anchor=\"middle\" font-size=\"11\" font-weight=\"bold\" fill=\"#0f172a\">\{escape_xml(truncate_label(tag, max_ch))}</text>\n",
          )
          buf.write_string(
            "    <text x=\"\{fmt2(cx)}\" y=\"\{fmt2(cy + 12.0)}\" text-anchor=\"middle\" font-size=\"10\" fill=\"#334155\">\{escape_xml(dim_label)} mm</text>\n",
          )
        } else if pw >= 28.0 && ph >= 20.0 {
          buf.write_string(
            "    <text x=\"\{fmt2(cx)}\" y=\"\{fmt2(cy + 3.5)}\" text-anchor=\"middle\" font-size=\"9\" font-weight=\"bold\" fill=\"#0f172a\">L\{idx + 1}</text>\n",
          )
        }
        panel_rows.push("L\{idx + 1}: \{desc}")
      }
    None => ()
  }

  // Render real kerf strips and collision-avoided circular cut-step badges.
  // Stage & direction tags (S1-V / S2-H / S3-V) are rendered in the dedicated
  // Cut Sequence table below the board so they never overlap cut lines or narrow remnants.
  let placed_badges : Array[(Double, Double)] = []
  let cut_rows : Array[String] = []
  for st in rep.steps {
    let kx = origin_x + st.kerf_rect.x.to_double() * scale
    let ky = board_y + st.kerf_rect.y.to_double() * scale
    let kw = st.kerf_rect.width.to_double() * scale
    let kh = st.kerf_rect.height.to_double() * scale

    // Draw exact-scale kerf rectangle when kerf > 0
    if st.kerf > 0 {
      buf.write_string(
        "    <rect x=\"\{fmt2(kx)}\" y=\"\{fmt2(ky)}\" width=\"\{fmt2(kw)}\" height=\"\{fmt2(kh)}\" fill=\"#fed7aa\" stroke=\"#ea580c\" stroke-width=\"0.6\"/>\n",
      )
    }

    // Always draw crisp guide line if kerf is 0 or visually narrower than 1.5px
    let (x1, y1, x2, y2, base_mx, base_my) = match st.direction {
      Vertical => {
        let cx = kx + kw / 2.0
        (cx, ky, cx, ky + kh, cx, ky + kh / 2.0)
      }
      Horizontal => {
        let cy = ky + kh / 2.0
        (kx, cy, kx + kw, cy, kx + kw / 2.0, cy)
      }
    }
    if st.kerf == 0 || kw < 1.5 || kh < 1.5 {
      buf.write_string(
        "    <line x1=\"\{fmt2(x1)}\" y1=\"\{fmt2(y1)}\" x2=\"\{fmt2(x2)}\" y2=\"\{fmt2(y2)}\" stroke=\"#ea580c\" stroke-width=\"1.2\" stroke-dasharray=\"4,3\"/>\n",
      )
    }

    // Collision-avoided badge placement along the cut line (clamped inside cut span)
    let mut bx = base_mx
    let mut by = base_my
    let offsets : Array[Double] = [
      0.0, -24.0, 24.0, -48.0, 48.0, -72.0, 72.0, -96.0, 96.0,
    ]
    for off in offsets {
      let (cand_x, cand_y) = match st.direction {
        Vertical => {
          let lo = ky + 12.0
          let hi = ky + kh - 12.0
          let raw_y = base_my + off
          let cy = if hi <= lo {
            base_my
          } else if raw_y < lo {
            lo
          } else if raw_y > hi {
            hi
          } else {
            raw_y
          }
          (base_mx, cy)
        }
        Horizontal => {
          let lo = kx + 12.0
          let hi = kx + kw - 12.0
          let raw_x = base_mx + off
          let cx = if hi <= lo {
            base_mx
          } else if raw_x < lo {
            lo
          } else if raw_x > hi {
            hi
          } else {
            raw_x
          }
          (cx, base_my)
        }
      }
      let mut collides = false
      for pb in placed_badges {
        let dx = cand_x - pb.0
        let dy = cand_y - pb.1
        if dx * dx + dy * dy < 576.0 {
          collides = true
          break
        }
      }
      if !collides {
        bx = cand_x
        by = cand_y
        break
      }
    }
    placed_badges.push((bx, by))

    let dir_ch = match st.direction {
      Vertical => "V"
      Horizontal => "H"
    }
    let stage_fill = match st.stage {
      1 => "#ea580c"
      2 => "#0284c7"
      _ => "#7c3aed"
    }
    buf.write_string(
      "    <circle cx=\"\{fmt2(bx)}\" cy=\"\{fmt2(by)}\" r=\"9\" fill=\"\{stage_fill}\" stroke=\"#ffffff\" stroke-width=\"1.5\"/>\n",
    )
    buf.write_string(
      "    <text x=\"\{fmt2(bx)}\" y=\"\{fmt2(by + 3.2)}\" text-anchor=\"middle\" font-size=\"9\" font-weight=\"bold\" fill=\"#ffffff\">\{st.step}</text>\n",
    )
    cut_rows.push(
      "#\{st.step} S\{st.stage}-\{dir_ch} parent=N\{st.parent_id} pos=\{st.position}mm kerf=\{st.kerf}mm",
    )
  }

  // Board dimension annotations
  let mut cursor_y = board_y + draw_h + 24.0
  buf.write_string(
    "    <text x=\"\{fmt2(origin_x + draw_w / 2.0)}\" y=\"\{fmt2(cursor_y)}\" text-anchor=\"middle\" font-size=\"11\" fill=\"#334155\">Board: \{rep.board.width} mm x \{rep.board.height} mm | Trim(L/R/T/B): \{rep.rules.trim_left}/\{rep.rules.trim_right}/\{rep.rules.trim_top}/\{rep.rules.trim_bottom} mm | Cuts: \{rep.steps.length()}</text>\n",
  )
  cursor_y = cursor_y + 20.0

  // Area statistics or INVALID diagnostic conflict box
  if rep.is_valid {
    match rep.final_stats {
      Some(st) => {
        buf.write_string(
          "    <text x=\"28\" y=\"\{fmt2(cursor_y)}\" font-size=\"11\" fill=\"#0f172a\">Stats (mm²): board=\{st.board_area} | trim=\{st.trim_loss} | parts=\{st.parts_area} | kerf=\{st.kerf_loss} | remnant=\{st.remnant_area} | stages=\{st.stages_used} | balance_err=\{rep.validation.area_balance_error}</text>\n",
        )
        cursor_y = cursor_y + 20.0
      }
      None => ()
    }
  } else {
    let conflict_msg = if rep.validation.issues.length() > 0 {
      let iss = rep.validation.issues[0]
      "CONFLICT [\{@debug.to_string(iss.code)}] step=\{@panelsaw.format_opt_int(iss.step)} parent=\{@panelsaw.format_opt_int(iss.parent_id)} node=\{@panelsaw.format_opt_int(iss.node_id)}: \{iss.message}"
    } else {
      "CONFLICT: Plan failed independent validation."
    }
    buf.write_string(
      "    <rect x=\"24\" y=\"\{fmt2(cursor_y - 12.0)}\" width=\"\{fmt2(canvas_w - 48.0)}\" height=\"28\" rx=\"4\" fill=\"#fee2e2\" stroke=\"#b91c1c\" stroke-width=\"1.2\"/>\n",
    )
    buf.write_string(
      "    <text x=\"34\" y=\"\{fmt2(cursor_y + 6.0)}\" font-size=\"11\" font-weight=\"bold\" fill=\"#991b1b\">\{escape_xml(truncate_label(conflict_msg, 120))}</text>\n",
    )
    cursor_y = cursor_y + 30.0
  }

  // Dedicated Cut Sequence table below board (zero overlap with cut lines or narrow remnants)
  if cut_rows.length() > 0 {
    buf.write_string(
      "    <text x=\"28\" y=\"\{fmt2(cursor_y)}\" font-size=\"10\" font-weight=\"bold\" fill=\"#475569\">Cut Sequence (Stage colors: S1 orange, S2 blue, S3 violet):</text>\n",
    )
    cursor_y = cursor_y + 16.0
    let max_cuts = if cut_rows.length() > 18 { 18 } else { cut_rows.length() }
    for i = 0; i < max_cuts; i = i + 1 {
      let col = i % 3
      let row = i / 3
      let tx = 28.0 + col.to_double() * 305.0
      let ty = cursor_y + row.to_double() * 16.0
      buf.write_string(
        "    <text x=\"\{fmt2(tx)}\" y=\"\{fmt2(ty)}\" font-size=\"10\" fill=\"#9a3412\">\{escape_xml(truncate_label(cut_rows[i], 42))}</text>\n",
      )
    }
    let cut_table_rows = (max_cuts + 2) / 3
    cursor_y = cursor_y + cut_table_rows.to_double() * 16.0 + 10.0
  }

  // Compact panel detail table below cuts (prevents text crowding on small parts & narrow remnants)
  if panel_rows.length() > 0 {
    buf.write_string(
      "    <text x=\"28\" y=\"\{fmt2(cursor_y)}\" font-size=\"10\" font-weight=\"bold\" fill=\"#475569\">Panels &amp; Remnants:</text>\n",
    )
    cursor_y = cursor_y + 16.0
  }
  let max_rows = if panel_rows.length() > 16 { 16 } else { panel_rows.length() }
  for i = 0; i < max_rows; i = i + 1 {
    let col = i % 2
    let row = i / 2
    let tx = if col == 0 { 28.0 } else { canvas_w / 2.0 + 12.0 }
    let ty = cursor_y + row.to_double() * 16.0
    buf.write_string(
      "    <text x=\"\{fmt2(tx)}\" y=\"\{fmt2(ty)}\" font-size=\"10\" fill=\"#334155\">\{escape_xml(truncate_label(panel_rows[i], 58))}</text>\n",
    )
  }
  let table_rows = (max_rows + 1) / 2
  cursor_y = cursor_y + table_rows.to_double() * 16.0 + 18.0
  buf.write_string("  </g>\n")
  cursor_y - y_offset
}

///|
/// This list is only used after independent validation of the plan and IDs.
fn missing_description(ids : Array[String]) -> String {
  let buf = StringBuilder()
  buf.write_string("未完成板件 ID / Unplaced IDs: ")
  let mut shortened = ids.length() > 6
  for i = 0; i < ids.length() && i < 6; i = i + 1 {
    if i > 0 {
      buf.write_string("、")
    }
    let label = truncate_label(ids[i], 40)
    if label != ids[i] {
      shortened = true
    }
    buf.write_string(label)
  }
  if shortened {
    buf.write_string("（列表或标识已截断，详见方案 JSON）")
  }
  buf.to_string()
}

///|
/// Keep delivery distinct from cut validity. Invalid plans cannot attest to
/// any quantities, regardless of the counts declared in their statistics.
fn write_svg_preamble(
  buf : StringBuilder,
  canvas_w : Double,
  total_h : Double,
  heading : String,
  overall_valid : Bool,
  total : Int32,
  missing : Array[String],
  scope~ : String = "",
) -> Unit {
  let partial = overall_valid && !missing.is_empty()
  let delivery = if !overall_valid {
    "交付未确认"
  } else if partial {
    "\{scope}部分交付 \{total - missing.length()}/\{total} 件 · 未完成 \{missing.length()} 件 / PARTIAL"
  } else {
    "\{scope}全部交付 \{total}/\{total} 件 / COMPLETE"
  }
  let description = if partial {
    missing_description(missing)
  } else if overall_valid {
    "校验通过，\{scope}需求均已满足。"
  } else {
    "校验失败，请核对诊断信息。"
  }
  buf.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \{fmt2(canvas_w)} \{fmt2(total_h)}\" width=\"\{fmt2(canvas_w)}\" height=\"\{fmt2(total_h)}\" font-family=\"sans-serif\" role=\"img\" aria-labelledby=\"layout-title\" aria-describedby=\"layout-desc\">\n",
  )
  buf.write_string(
    "  <title id=\"layout-title\">\{delivery} · \{escape_xml(heading)}</title>\n  <desc id=\"layout-desc\">\{escape_xml(description)}</desc>\n",
  )
  buf.write_string("  <defs>\n")
  buf.write_string(
    "    <pattern id=\"scrap-hatch\" width=\"8\" height=\"8\" patternUnits=\"userSpaceOnUse\" patternTransform=\"rotate(45)\">\n",
  )
  buf.write_string("      <rect width=\"8\" height=\"8\" fill=\"#f1f5f9\"/>\n")
  buf.write_string(
    "      <line x1=\"0\" y1=\"0\" x2=\"0\" y2=\"8\" stroke=\"#94a3b8\" stroke-width=\"2\"/>\n",
  )
  buf.write_string("    </pattern>\n")
  buf.write_string("  </defs>\n")
  buf.write_string(
    "  <rect x=\"0\" y=\"0\" width=\"\{fmt2(canvas_w)}\" height=\"\{fmt2(total_h)}\" fill=\"#ffffff\"/>\n",
  )

  // Top title banner
  let banner_bg = if !overall_valid {
    "#7f1d1d"
  } else if partial {
    "#92400e"
  } else {
    "#0f172a"
  }
  buf.write_string(
    "  <rect x=\"0\" y=\"0\" width=\"\{fmt2(canvas_w)}\" height=\"44\" fill=\"\{banner_bg}\"/>\n",
  )
  buf.write_string(
    "  <text x=\"20\" y=\"28\" font-size=\"16\" font-weight=\"bold\" fill=\"#ffffff\">\{delivery}  |  \{escape_xml(truncate_label(heading, 60))}</text>\n",
  )

  // Legend row (color + text/pattern)
  let ly = 54.0
  buf.write_string(
    "  <rect x=\"20\" y=\"\{fmt2(ly)}\" width=\"14\" height=\"14\" fill=\"#dbeafe\" stroke=\"#1d4ed8\"/>\n",
  )
  buf.write_string(
    "  <text x=\"40\" y=\"\{fmt2(ly + 11.0)}\" font-size=\"11\" fill=\"#0f172a\">Finished Part (成品)</text>\n",
  )
  buf.write_string(
    "  <rect x=\"175\" y=\"\{fmt2(ly)}\" width=\"14\" height=\"14\" fill=\"#dcfce7\" stroke=\"#15803d\"/>\n",
  )
  buf.write_string(
    "  <text x=\"195\" y=\"\{fmt2(ly + 11.0)}\" font-size=\"11\" fill=\"#0f172a\">Reusable Remnant (余料)</text>\n",
  )
  buf.write_string(
    "  <rect x=\"355\" y=\"\{fmt2(ly)}\" width=\"14\" height=\"14\" fill=\"url(#scrap-hatch)\" stroke=\"#64748b\"/>\n",
  )
  buf.write_string(
    "  <text x=\"375\" y=\"\{fmt2(ly + 11.0)}\" font-size=\"11\" fill=\"#0f172a\">Scrap (废料)</text>\n",
  )
  buf.write_string(
    "  <rect x=\"475\" y=\"\{fmt2(ly)}\" width=\"14\" height=\"14\" fill=\"#fed7aa\" stroke=\"#ea580c\"/>\n",
  )
  buf.write_string(
    "  <text x=\"495\" y=\"\{fmt2(ly + 11.0)}\" font-size=\"11\" fill=\"#0f172a\">Kerf &amp; Cut (锯缝/刀次)</text>\n",
  )
  buf.write_string(
    "  <rect x=\"645\" y=\"\{fmt2(ly)}\" width=\"14\" height=\"14\" fill=\"#e2e8f0\" stroke=\"#334155\"/>\n",
  )
  buf.write_string(
    "  <text x=\"665\" y=\"\{fmt2(ly + 11.0)}\" font-size=\"11\" fill=\"#0f172a\">Trim (修边)</text>\n",
  )
}

///|
/// Render a standalone offline SVG for a single-board CutPlan verified against external order constraints.
pub fn render_single_board_svg(
  board : @panelsaw.Board,
  rules : @panelsaw.CutRules,
  parts : Array[@panelsaw.Part],
  plan : @panelsaw.CutPlan,
  title~ : String = "PanelSaw Single-Board Cutting Layout",
) -> String {
  let rep = @replay.build_single_board_replay(board, rules, parts, plan)
  let canvas_w = 960.0
  let body_buf = StringBuilder()
  let used_h = render_board_section(body_buf, rep, title, 82.0, canvas_w)
  let total_h = 82.0 + used_h + 20.0

  let out = StringBuilder()
  let heading = if rep.is_valid {
    "PanelSaw — \{title}"
  } else {
    "PanelSaw [INVALID / 校验失败] — \{title}"
  }
  write_svg_preamble(
    out,
    canvas_w,
    total_h,
    heading,
    rep.is_valid,
    parts.length(),
    plan.unplaced_part_ids,
  )
  out.write_string(body_buf.to_string())
  out.write_string("</svg>\n")
  out.to_string()
}

///|
/// Render a standalone offline SVG for a multi-board batch plan verified against external order & inventory.
pub fn render_multi_board_svg(
  opening_inventory : @panelsaw.Inventory,
  added_new_boards : Array[@panelsaw.StockItem],
  order : @panelsaw.BatchOrder,
  plan : @panelsaw.MultiBoardPlan,
  closing_inventory : @panelsaw.Inventory,
) -> String {
  let mrep = @replay.build_multi_board_replay(
    opening_inventory, added_new_boards, order, plan, closing_inventory,
  )
  let canvas_w = 960.0
  let body_buf = StringBuilder()
  let mut y = 82.0

  // Batch summary line
  let sum_bg = if mrep.is_valid { "#f0fdf4" } else { "#fee2e2" }
  let sum_stroke = if mrep.is_valid { "#16a34a" } else { "#b91c1c" }
  body_buf.write_string(
    "  <rect x=\"16\" y=\"\{fmt2(y)}\" width=\"\{fmt2(canvas_w - 32.0)}\" height=\"34\" rx=\"6\" fill=\"\{sum_bg}\" stroke=\"\{sum_stroke}\" stroke-width=\"1\"/>\n",
  )
  let summary_text = if mrep.is_valid {
    "Batch \{order.batch_id} | Strategy: \{@panelsaw.format_stock_strategy(plan.stock_strategy)}+\{@panelsaw.format_strategy(plan.cut_strategy)} | Boards: \{mrep.board_replays.length()} | Parts: \{plan.stats.delivered_part_count} | NewArea: \{plan.stats.consumed_new_board_area} | Kerf: \{plan.stats.kerf_loss} | Scrap: \{plan.stats.scrap_area} | Err: \{mrep.validation.area_balance_error} mm²"
  } else {
    let msg = if mrep.validation.issues.length() > 0 {
      "INVALID / 校验失败 [\{@debug.to_string(mrep.validation.issues[0].code)}]: \{mrep.validation.issues[0].message}"
    } else {
      "INVALID / 校验失败: Multi-board plan rejected."
    }
    truncate_label(msg, 120)
  }
  body_buf.write_string(
    "  <text x=\"28\" y=\"\{fmt2(y + 21.0)}\" font-size=\"11\" font-weight=\"bold\" fill=\"#0f172a\">\{escape_xml(summary_text)}</text>\n",
  )
  y = y + 46.0

  for i = 0; i < mrep.board_replays.length(); i = i + 1 {
    let br = mrep.board_replays[i]
    let sid = match br.stock_id {
      Some(s) => s
      None => "Board-\{i + 1}"
    }
    let h = render_board_section(
      body_buf,
      br,
      "Board #\{i + 1}: \{sid}",
      y,
      canvas_w,
      batch_valid=mrep.is_valid,
    )
    y = y + h + 14.0
  }

  let total_h = y + 16.0
  let out = StringBuilder()
  let heading = if mrep.is_valid {
    "PanelSaw Multi-Board Layout — Batch \{order.batch_id}"
  } else {
    "PanelSaw [INVALID / 校验失败] — Batch \{order.batch_id}"
  }
  write_svg_preamble(
    out,
    canvas_w,
    total_h,
    heading,
    mrep.is_valid,
    order.parts.length(),
    plan.unplaced_part_ids,
    scope="本批",
  )
  out.write_string(body_buf.to_string())
  out.write_string("</svg>\n")
  out.to_string()
}
