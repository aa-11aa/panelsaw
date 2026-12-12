///|
/// PanelSaw JSON Protocol version 1.
pub const SCHEMA_VERSION : Int32 = 1

///|
/// Maximum JSON input size in UTF-16 code units (4 MiB).
pub const MAX_JSON_CHARS : Int32 = 4_194_304

///|
/// Maximum JSON nesting depth for objects and arrays.
pub const MAX_JSON_DEPTH : Int32 = 64

///|
/// Maximum number of elements allowed in any single JSON array.
pub const MAX_JSON_ARRAY_LEN : Int32 = 20_000

///|
/// Maximum number of fields allowed in any single JSON object.
pub const MAX_JSON_OBJECT_FIELDS : Int32 = 20_000

///|
/// Maximum exact integer representable in IEEE-754 double (2^53 - 1).
pub const JS_MAX_SAFE_INT : Int64 = 9_007_199_254_740_991L

///|
/// Structured error codes for PanelSaw JSON Protocol v1 parsing and decoding.
#derive(Eq, Debug)
pub(all) enum ProtocolErrorCode {
  InputTooLarge
  NestingTooDeep
  ArrayTooLarge
  ObjectTooLarge
  InvalidJsonSyntax
  DuplicateJsonKey
  UnsupportedSchemaVersion
  InvalidDocumentKind
  MissingRequiredField
  UnknownField
  TypeMismatch
  NonIntegerNumber
  UnsafeJsonNumberPrecision
  IntegerOverflow
  InvalidEnumValue
  ValidationError
}

///|
pub extend ProtocolErrorCode with Eq::{equal, not_equal}

///|
pub extend ProtocolErrorCode with @debug.Debug::{to_repr}

///|
/// Structured protocol error with exact JSONPath location.
#derive(Eq, Debug)
pub(all) struct ProtocolError {
  code : ProtocolErrorCode
  path : String
  expected : String
  actual : String
  message : String
}

///|
pub extend ProtocolError with Eq::{equal, not_equal}

///|
pub extend ProtocolError with @debug.Debug::{to_repr}

///|
pub fn make_proto_err(
  code : ProtocolErrorCode,
  path : String,
  expected : String,
  actual : String,
  message : String,
) -> ProtocolError {
  { code, path, expected, actual, message, }
}

///|
/// Lossless JSON AST preserving raw number lexemes (no IEEE-754 Double rounding).
#derive(Eq, Debug)
pub(all) enum JsonVal {
  JNull
  JBool(Bool)
  JNumber(String)
  JString(String)
  JArray(Array[JsonVal])
  JObject(Array[(String, JsonVal)])
}

///|
pub extend JsonVal with Eq::{equal, not_equal}

///|
pub extend JsonVal with @debug.Debug::{to_repr}

///|
priv struct JsonParser {
  chars : Array[Char]
  len : Int32
  mut pos : Int32
}

///|
fn JsonParser::new(src : String) -> JsonParser {
  let chars : Array[Char] = []
  for c in src {
    chars.push(c)
  }
  { chars, len: chars.length(), pos: 0, }
}

///|
fn JsonParser::peek(self : JsonParser) -> Char? {
  if self.pos < self.len {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn JsonParser::skip_ws(self : JsonParser) -> Unit {
  while self.pos < self.len {
    let c = self.chars[self.pos]
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
      self.pos = self.pos + 1
    } else {
      break
    }
  }
}

///|
fn hex_digit_val(c : Char) -> Int32? {
  let cp = c.to_int()
  if cp >= 0x30 && cp <= 0x39 {
    Some(cp - 0x30)
  } else if cp >= 0x41 && cp <= 0x46 {
    Some(cp - 0x41 + 10)
  } else if cp >= 0x61 && cp <= 0x66 {
    Some(cp - 0x61 + 10)
  } else {
    None
  }
}

///|
fn JsonParser::parse_hex4(
  self : JsonParser,
  path : String,
) -> Result[Int32, ProtocolError] {
  if self.pos + 4 > self.len {
    return Err(
      make_proto_err(
        InvalidJsonSyntax,
        path,
        "4 hex digits in \\uXXXX escape",
        "end of input",
        "Truncated unicode escape sequence in JSON string.",
      ),
    )
  }
  let mut val = 0
  for i = 0; i < 4; i = i + 1 {
    match hex_digit_val(self.chars[self.pos + i]) {
      Some(d) => val = val * 16 + d
      None =>
        return Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "hex digit [0-9a-fA-F]",
            "\{self.chars[self.pos + i]}",
            "Invalid hex digit in \\uXXXX escape.",
          ),
        )
    }
  }
  self.pos = self.pos + 4
  Ok(val)
}

///|
fn JsonParser::parse_string(
  self : JsonParser,
  path : String,
) -> Result[String, ProtocolError] {
  match self.peek() {
    Some('"') => self.pos = self.pos + 1
    _ =>
      return Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "opening quote '\"'",
          "unexpected token",
          "Expected JSON string.",
        ),
      )
  }
  let buf = StringBuilder()
  while self.pos < self.len {
    let c = self.chars[self.pos]
    self.pos = self.pos + 1
    if c == '"' {
      return Ok(buf.to_string())
    }
    if c.to_int() < 0x20 {
      return Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "escaped control character",
          "raw control code \{c.to_int()}",
          "Unescaped control character inside JSON string.",
        ),
      )
    }
    if c == '\\' {
      if self.pos >= self.len {
        return Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "escape character",
            "end of input",
            "Unterminated escape sequence in JSON string.",
          ),
        )
      }
      let esc = self.chars[self.pos]
      self.pos = self.pos + 1
      match esc {
        '"' => buf.write_char('"')
        '\\' => buf.write_char('\\')
        '/' => buf.write_char('/')
        'b' => buf.write_char('\u{0008}')
        'f' => buf.write_char('\u{000C}')
        'n' => buf.write_char('\n')
        'r' => buf.write_char('\r')
        't' => buf.write_char('\t')
        'u' => {
          let code1 = match self.parse_hex4(path) {
            Ok(v) => v
            Err(e) => return Err(e)
          }
          // Handle UTF-16 surrogate pairs
          if code1 >= 0xD800 && code1 <= 0xDBFF {
            if self.pos + 2 <= self.len &&
              self.chars[self.pos] == '\\' &&
              self.chars[self.pos + 1] == 'u' {
              self.pos = self.pos + 2
              let code2 = match self.parse_hex4(path) {
                Ok(v) => v
                Err(e) => return Err(e)
              }
              if code2 >= 0xDC00 && code2 <= 0xDFFF {
                let cp = 0x10000 + ((code1 - 0xD800) << 10) + (code2 - 0xDC00)
                match cp.to_char() {
                  Some(ch) => buf.write_char(ch)
                  None =>
                    return Err(
                      make_proto_err(
                        InvalidJsonSyntax,
                        path,
                        "valid Unicode scalar value",
                        "\{cp}",
                        "Invalid surrogate pair code point.",
                      ),
                    )
                }
              } else {
                return Err(
                  make_proto_err(
                    InvalidJsonSyntax,
                    path,
                    "low surrogate [DC00-DFFF]",
                    "\{code2}",
                    "Expected low surrogate after high surrogate.",
                  ),
                )
              }
            } else {
              return Err(
                make_proto_err(
                  InvalidJsonSyntax,
                  path,
                  "low surrogate escape",
                  "unpaired high surrogate",
                  "Unpaired high surrogate in JSON string.",
                ),
              )
            }
          } else {
            match code1.to_char() {
              Some(ch) => buf.write_char(ch)
              None =>
                return Err(
                  make_proto_err(
                    InvalidJsonSyntax,
                    path,
                    "valid Unicode scalar value",
                    "\{code1}",
                    "Invalid \\uXXXX code point in JSON string.",
                  ),
                )
            }
          }
        }
        _ =>
          return Err(
            make_proto_err(
              InvalidJsonSyntax,
              path,
              "valid JSON escape",
              "\\\{esc}",
              "Invalid escape character in JSON string.",
            ),
          )
      }
    } else {
      buf.write_char(c)
    }
  }
  Err(
    make_proto_err(
      InvalidJsonSyntax,
      path,
      "closing quote '\"'",
      "end of input",
      "Unterminated JSON string.",
    ),
  )
}

///|
fn is_ascii_digit(c : Char) -> Bool {
  let cp = c.to_int()
  cp >= 0x30 && cp <= 0x39
}

///|
fn JsonParser::parse_number(
  self : JsonParser,
  path : String,
) -> Result[JsonVal, ProtocolError] {
  let start = self.pos
  let buf = StringBuilder()
  if self.pos < self.len && self.chars[self.pos] == '-' {
    buf.write_char('-')
    self.pos = self.pos + 1
  }
  if self.pos >= self.len || !is_ascii_digit(self.chars[self.pos]) {
    return Err(
      make_proto_err(
        InvalidJsonSyntax,
        path,
        "JSON number digit",
        "invalid number",
        "Invalid JSON number syntax.",
      ),
    )
  }
  if self.chars[self.pos] == '0' {
    buf.write_char('0')
    self.pos = self.pos + 1
    if self.pos < self.len && is_ascii_digit(self.chars[self.pos]) {
      return Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "no leading zero in JSON number",
          "leading zero",
          "Leading zeros are not permitted in JSON numbers.",
        ),
      )
    }
  } else {
    while self.pos < self.len && is_ascii_digit(self.chars[self.pos]) {
      buf.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
  }
  if self.pos < self.len && self.chars[self.pos] == '.' {
    buf.write_char('.')
    self.pos = self.pos + 1
    if self.pos >= self.len || !is_ascii_digit(self.chars[self.pos]) {
      return Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "digit after decimal point",
          "missing fraction digit",
          "Invalid fractional JSON number.",
        ),
      )
    }
    while self.pos < self.len && is_ascii_digit(self.chars[self.pos]) {
      buf.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
  }
  if self.pos < self.len &&
    (self.chars[self.pos] == 'e' || self.chars[self.pos] == 'E') {
    buf.write_char(self.chars[self.pos])
    self.pos = self.pos + 1
    if self.pos < self.len &&
      (self.chars[self.pos] == '+' || self.chars[self.pos] == '-') {
      buf.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
    if self.pos >= self.len || !is_ascii_digit(self.chars[self.pos]) {
      return Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "exponent digits",
          "missing exponent",
          "Invalid exponent in JSON number.",
        ),
      )
    }
    while self.pos < self.len && is_ascii_digit(self.chars[self.pos]) {
      buf.write_char(self.chars[self.pos])
      self.pos = self.pos + 1
    }
  }
  if self.pos == start {
    return Err(
      make_proto_err(
        InvalidJsonSyntax,
        path,
        "JSON number",
        "empty",
        "Expected JSON number.",
      ),
    )
  }
  Ok(JNumber(buf.to_string()))
}

///|
fn JsonParser::match_literal(self : JsonParser, lit : String) -> Bool {
  let lchars : Array[Char] = []
  for c in lit {
    lchars.push(c)
  }
  if self.pos + lchars.length() > self.len {
    return false
  }
  for i = 0; i < lchars.length(); i = i + 1 {
    if self.chars[self.pos + i] != lchars[i] {
      return false
    }
  }
  self.pos = self.pos + lchars.length()
  true
}

///|
fn JsonParser::parse_value(
  self : JsonParser,
  depth : Int32,
  path : String,
) -> Result[JsonVal, ProtocolError] {
  if depth > MAX_JSON_DEPTH {
    return Err(
      make_proto_err(
        NestingTooDeep,
        path,
        "depth <= \{MAX_JSON_DEPTH}",
        "depth = \{depth}",
        "JSON nesting depth exceeds protocol maximum.",
      ),
    )
  }
  self.skip_ws()
  match self.peek() {
    None =>
      Err(
        make_proto_err(
          InvalidJsonSyntax,
          path,
          "JSON value",
          "end of input",
          "Unexpected end of JSON input.",
        ),
      )
    Some('"') =>
      match self.parse_string(path) {
        Ok(s) => Ok(JString(s))
        Err(e) => Err(e)
      }
    Some('[') => {
      self.pos = self.pos + 1
      self.skip_ws()
      let arr : Array[JsonVal] = []
      match self.peek() {
        Some(']') => {
          self.pos = self.pos + 1
          return Ok(JArray(arr))
        }
        _ => ()
      }
      let mut idx = 0
      while true {
        if idx >= MAX_JSON_ARRAY_LEN {
          return Err(
            make_proto_err(
              ArrayTooLarge,
              path,
              "array length <= \{MAX_JSON_ARRAY_LEN}",
              "> \{MAX_JSON_ARRAY_LEN}",
              "JSON array exceeds protocol maximum element limit.",
            ),
          )
        }
        let elem_path = "\{path}[\{idx}]"
        match self.parse_value(depth + 1, elem_path) {
          Ok(v) => arr.push(v)
          Err(e) => return Err(e)
        }
        idx = idx + 1
        self.skip_ws()
        match self.peek() {
          Some(',') => {
            self.pos = self.pos + 1
            self.skip_ws()
          }
          Some(']') => {
            self.pos = self.pos + 1
            return Ok(JArray(arr))
          }
          _ =>
            return Err(
              make_proto_err(
                InvalidJsonSyntax,
                path,
                "',' or ']'",
                "unexpected token",
                "Expected ',' or ']' in JSON array.",
              ),
            )
        }
      }
      Ok(JArray(arr))
    }
    Some('{') => {
      self.pos = self.pos + 1
      self.skip_ws()
      let fields : Array[(String, JsonVal)] = []
      let seen_keys : Map[String, Bool] = Map([])
      match self.peek() {
        Some('}') => {
          self.pos = self.pos + 1
          return Ok(JObject(fields))
        }
        _ => ()
      }
      let mut count = 0
      while true {
        if count >= MAX_JSON_OBJECT_FIELDS {
          return Err(
            make_proto_err(
              ObjectTooLarge,
              path,
              "object fields <= \{MAX_JSON_OBJECT_FIELDS}",
              "> \{MAX_JSON_OBJECT_FIELDS}",
              "JSON object exceeds protocol maximum field limit.",
            ),
          )
        }
        self.skip_ws()
        let key = match self.parse_string(path) {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        let field_path = "\{path}.\{key}"
        if seen_keys.contains(key) {
          return Err(
            make_proto_err(
              DuplicateJsonKey,
              field_path,
              "unique object key",
              "duplicate key '\{key}'",
              "Duplicate key '\{key}' in JSON object is forbidden by PanelSaw Protocol v1.",
            ),
          )
        }
        seen_keys[key] = true
        self.skip_ws()
        match self.peek() {
          Some(':') => self.pos = self.pos + 1
          _ =>
            return Err(
              make_proto_err(
                InvalidJsonSyntax,
                field_path,
                "':'",
                "unexpected token",
                "Expected ':' after JSON object key.",
              ),
            )
        }
        match self.parse_value(depth + 1, field_path) {
          Ok(v) => fields.push((key, v))
          Err(e) => return Err(e)
        }
        count = count + 1
        self.skip_ws()
        match self.peek() {
          Some(',') => {
            self.pos = self.pos + 1
            self.skip_ws()
          }
          Some('}') => {
            self.pos = self.pos + 1
            return Ok(JObject(fields))
          }
          _ =>
            return Err(
              make_proto_err(
                InvalidJsonSyntax,
                path,
                "',' or '}'",
                "unexpected token",
                "Expected ',' or '}' in JSON object.",
              ),
            )
        }
      }
      Ok(JObject(fields))
    }
    Some('t') =>
      if self.match_literal("true") {
        Ok(JBool(true))
      } else {
        Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "true",
            "invalid literal",
            "Invalid JSON literal.",
          ),
        )
      }
    Some('f') =>
      if self.match_literal("false") {
        Ok(JBool(false))
      } else {
        Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "false",
            "invalid literal",
            "Invalid JSON literal.",
          ),
        )
      }
    Some('n') =>
      if self.match_literal("null") {
        Ok(JNull)
      } else {
        Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "null",
            "invalid literal",
            "Invalid JSON literal.",
          ),
        )
      }
    Some(c) =>
      if c == '-' || is_ascii_digit(c) {
        self.parse_number(path)
      } else {
        Err(
          make_proto_err(
            InvalidJsonSyntax,
            path,
            "valid JSON value",
            "\{c}",
            "Unexpected character in JSON input.",
          ),
        )
      }
  }
}

///|
/// Parse a JSON string strictly according to RFC 8259 plus PanelSaw Protocol v1 limits
/// (input size, nesting depth, array/object size, and duplicate key rejection).
pub fn parse_json_strict(src : String) -> Result[JsonVal, ProtocolError] {
  if src.length() > MAX_JSON_CHARS {
    return Err(
      make_proto_err(
        InputTooLarge,
        "$",
        "length <= \{MAX_JSON_CHARS} chars",
        "\{src.length()} chars",
        "JSON input exceeds protocol maximum size limit.",
      ),
    )
  }
  let p = JsonParser::new(src)
  let val = match p.parse_value(0, "$") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  p.skip_ws()
  if p.pos < p.len {
    return Err(
      make_proto_err(
        InvalidJsonSyntax,
        "$",
        "end of JSON document",
        "trailing content at offset \{p.pos}",
        "Unexpected trailing characters after JSON document.",
      ),
    )
  }
  Ok(val)
}

///|
/// Escape a string as a valid JSON string literal (including surrounding quotes).
fn write_json_string(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  for c in s {
    let cp = c.to_int()
    if c == '"' {
      buf.write_string("\\\"")
    } else if c == '\\' {
      buf.write_string("\\\\")
    } else if c == '\n' {
      buf.write_string("\\n")
    } else if c == '\r' {
      buf.write_string("\\r")
    } else if c == '\t' {
      buf.write_string("\\t")
    } else if cp == 0x08 {
      buf.write_string("\\b")
    } else if cp == 0x0C {
      buf.write_string("\\f")
    } else if cp < 0x20 {
      let hex = "0123456789abcdef"
      let hi = (cp >> 4) & 0xF
      let lo = cp & 0xF
      let mut h_ch = '0'
      let mut l_ch = '0'
      let mut i = 0
      for hc in hex {
        if i == hi {
          h_ch = hc
        }
        if i == lo {
          l_ch = hc
        }
        i = i + 1
      }
      buf.write_string("\\u00")
      buf.write_char(h_ch)
      buf.write_char(l_ch)
    } else {
      buf.write_char(c)
    }
  }
  buf.write_char('"')
}

///|
fn write_indent(buf : StringBuilder, level : Int32) -> Unit {
  for _i = 0; _i < level; _i = _i + 1 {
    buf.write_string("  ")
  }
}

///|
fn write_json_val(
  buf : StringBuilder,
  v : JsonVal,
  pretty : Bool,
  indent : Int32,
) -> Unit {
  match v {
    JNull => buf.write_string("null")
    JBool(b) => buf.write_string(if b { "true" } else { "false" })
    JNumber(raw) => buf.write_string(raw)
    JString(s) => write_json_string(buf, s)
    JArray(items) =>
      if items.length() == 0 {
        buf.write_string("[]")
      } else {
        buf.write_char('[')
        for i = 0; i < items.length(); i = i + 1 {
          if i > 0 {
            buf.write_char(',')
          }
          if pretty {
            buf.write_char('\n')
            write_indent(buf, indent + 1)
          }
          write_json_val(buf, items[i], pretty, indent + 1)
        }
        if pretty {
          buf.write_char('\n')
          write_indent(buf, indent)
        }
        buf.write_char(']')
      }
    JObject(fields) =>
      if fields.length() == 0 {
        buf.write_string("{}")
      } else {
        buf.write_char('{')
        for i = 0; i < fields.length(); i = i + 1 {
          let (k, fv) = fields[i]
          if i > 0 {
            buf.write_char(',')
          }
          if pretty {
            buf.write_char('\n')
            write_indent(buf, indent + 1)
          }
          write_json_string(buf, k)
          buf.write_string(if pretty { ": " } else { ":" })
          write_json_val(buf, fv, pretty, indent + 1)
        }
        if pretty {
          buf.write_char('\n')
          write_indent(buf, indent)
        }
        buf.write_char('}')
      }
  }
}

///|
/// Serialize a JsonVal into valid RFC 8259 JSON text.
pub fn stringify_json(v : JsonVal, pretty~ : Bool = true) -> String {
  let buf = StringBuilder()
  write_json_val(buf, v, pretty, 0)
  buf.to_string()
}

///|
/// Parse an exact signed decimal integer string into Int64 without any floating-point conversion.
pub fn parse_decimal_i64(
  raw : String,
  path : String,
) -> Result[Int64, ProtocolError] {
  if raw.length() == 0 {
    return Err(
      make_proto_err(
        NonIntegerNumber,
        path,
        "canonical decimal integer",
        "\"\"",
        "Empty integer string.",
      ),
    )
  }
  let chars : Array[Char] = []
  for c in raw {
    chars.push(c)
  }
  let mut idx = 0
  let mut neg = false
  if chars[0] == '-' {
    neg = true
    idx = 1
    if idx >= chars.length() {
      return Err(
        make_proto_err(
          NonIntegerNumber,
          path,
          "canonical decimal integer",
          raw,
          "Minus sign without digits.",
        ),
      )
    }
  }
  // Reject leading zeros (except single "0") and non-digits
  if chars.length() - idx > 1 && chars[idx] == '0' {
    return Err(
      make_proto_err(
        NonIntegerNumber,
        path,
        "canonical decimal integer without leading zeros",
        raw,
        "Leading zeros are not permitted in canonical decimal integers.",
      ),
    )
  }
  if neg && chars.length() - idx == 1 && chars[idx] == '0' {
    return Err(
      make_proto_err(
        NonIntegerNumber,
        path,
        "canonical decimal integer (no -0)",
        raw,
        "Negative zero is not permitted.",
      ),
    )
  }
  // Accumulate as negative Int64 so Int64::min_value (-9223372036854775808) can be parsed safely
  let min_div10 = -922337203685477580L
  let min_rem = 8L
  let max_rem = 7L
  let mut acc = 0L
  for i = idx; i < chars.length(); i = i + 1 {
    let c = chars[i]
    if !is_ascii_digit(c) {
      return Err(
        make_proto_err(
          NonIntegerNumber,
          path,
          "canonical decimal integer",
          raw,
          "Non-digit character in integer value.",
        ),
      )
    }
    let d = (c.to_int() - 0x30).to_int64()
    if acc < min_div10 {
      return Err(
        make_proto_err(
          IntegerOverflow,
          path,
          "64-bit signed integer",
          raw,
          "Integer overflows 64-bit signed range.",
        ),
      )
    }
    if acc == min_div10 {
      let limit_d = if neg { min_rem } else { max_rem }
      if d > limit_d {
        return Err(
          make_proto_err(
            IntegerOverflow,
            path,
            "64-bit signed integer",
            raw,
            "Integer overflows 64-bit signed range.",
          ),
        )
      }
    }
    acc = acc * 10L - d
  }
  if neg {
    Ok(acc)
  } else {
    Ok(-acc)
  }
}

///|
/// Decode an Int32 from a strict JSON integer number (no fraction, no exponent).
pub fn decode_i32(v : JsonVal, path : String) -> Result[Int32, ProtocolError] {
  match v {
    JNumber(raw) => {
      let i64_val = match parse_decimal_i64(raw, path) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      if i64_val < -2147483648L || i64_val > 2147483647L {
        return Err(
          make_proto_err(
            IntegerOverflow,
            path,
            "32-bit signed integer",
            raw,
            "Integer overflows 32-bit signed range.",
          ),
        )
      }
      Ok(i64_val.to_int())
    }
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "JSON integer",
          "non-number",
          "Expected JSON integer value.",
        ),
      )
  }
}

///|
/// Decode an exact Int64 from either:
/// - canonical decimal string (recommended for all Int64 / area fields), or
/// - strict JSON integer within JS safe range [-9007199254740991, 9007199254740991].
/// Raw JSON numbers outside JS safe range are explicitly rejected to prevent silent Double rounding.
pub fn decode_i64_exact(
  v : JsonVal,
  path : String,
) -> Result[Int64, ProtocolError] {
  match v {
    JString(raw) => parse_decimal_i64(raw, path)
    JNumber(raw) => {
      let i64_val = match parse_decimal_i64(raw, path) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      if i64_val > JS_MAX_SAFE_INT || i64_val < -JS_MAX_SAFE_INT {
        return Err(
          make_proto_err(
            UnsafeJsonNumberPrecision,
            path,
            "decimal string for |Int64| > \{JS_MAX_SAFE_INT}",
            raw,
            "Int64 outside JS safe integer range must be encoded as a decimal string.",
          ),
        )
      }
      Ok(i64_val)
    }
    _ =>
      Err(
        make_proto_err(
          TypeMismatch,
          path,
          "decimal string or safe JSON integer",
          "other JSON type",
          "Expected canonical decimal string for Int64 value.",
        ),
      )
  }
}

///|
/// Encode an Int64 as a canonical decimal JSON string (never via Double).
pub fn encode_i64_string(v : Int64) -> JsonVal {
  JString("\{v}")
}

///|
/// Encode an Int32 as a JSON integer.
pub fn encode_i32(v : Int32) -> JsonVal {
  JNumber("\{v}")
}
