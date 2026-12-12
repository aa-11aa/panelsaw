///|
/// Thin Node.js platform I/O adapters (JS target only).
/// Zero planning, validation, inventory, JSON, or SVG logic exists in JavaScript.
extern "js" fn js_argv_count() -> Int32 =
  #| () => (typeof process !== "undefined" && Array.isArray(process.argv)) ? Math.max(0, process.argv.length - 2) : 0

///|
extern "js" fn js_argv_get(idx : Int32) -> String =
  #| (i) => (typeof process !== "undefined" && Array.isArray(process.argv) && process.argv[i + 2] !== undefined) ? String(process.argv[i + 2]) : ""

///|
extern "js" fn js_stdout_write(s : String) -> Unit =
  #| (s) => { if (typeof process !== "undefined" && process.stdout) process.stdout.write(s); }

///|
extern "js" fn js_stderr_write(s : String) -> Unit =
  #| (s) => { if (typeof process !== "undefined" && process.stderr) process.stderr.write(s); }

///|
extern "js" fn js_set_exit_code(code : Int32) -> Unit =
  #| (c) => { if (typeof process !== "undefined") process.exitCode = c; }

///|
extern "js" fn js_file_exists(path : String) -> Bool =
  #| (p) => { try { return require("node:fs").existsSync(p); } catch (_) { return false; } }

///|
extern "js" fn js_same_path(a : String, b : String) -> Bool =
  #| (a, b) => {
  #|   try {
  #|     const path = require("node:path");
  #|     const ra = path.resolve(a);
  #|     const rb = path.resolve(b);
  #|     return process.platform === "win32" ? ra.toLowerCase() === rb.toLowerCase() : ra === rb;
  #|   } catch (_) { return a === b; }
  #| }

///|
extern "js" fn js_read_file_text(path : String) -> String =
  #| (p) => {
  #|   try {
  #|     const fs = require("node:fs");
  #|     const st = fs.statSync(p);
  #|     if (!st.isFile()) return "ERR:NOT_A_FILE";
  #|     if (st.size > 4194304) return "ERR:FILE_TOO_LARGE";
  #|     return "OK:" + fs.readFileSync(p, "utf8");
  #|   } catch (e) {
  #|     const code = e && e.code ? String(e.code) : "IO_ERROR";
  #|     return "ERR:" + code;
  #|   }
  #| }

///|
/// Atomic write via temporary sibling file + rename so write failure never leaves partial output.
extern "js" fn js_write_file_text(path : String, content : String) -> String =
  #| (p, content) => {
  #|   try {
  #|     const fs = require("node:fs");
  #|     const pathMod = require("node:path");
  #|     const dir = pathMod.dirname(p);
  #|     if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
  #|     const tmp = p + ".panelsaw.tmp." + process.pid;
  #|     fs.writeFileSync(tmp, content, "utf8");
  #|     fs.renameSync(tmp, p);
  #|     return "OK";
  #|   } catch (e) {
  #|     const code = e && e.code ? String(e.code) : "IO_ERROR";
  #|     return "ERR:" + code;
  #|   }
  #| }
