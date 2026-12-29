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
/// Byte length of a MoonBit/JS string when encoded as UTF-8. Used only to
/// warn about generated plan files that exceed the 4 MiB file-read limit.
extern "js" fn js_utf8_byte_length(s : String) -> Int32 =
  #| (s) => { try { return Buffer.byteLength(s, "utf8"); } catch (_) { return s.length; } }

///|
extern "js" fn js_same_path(a : String, b : String) -> Bool =
  #| (a, b) => {
  #|   try {
  #|     const fs = require("node:fs");
  #|     const path = require("node:path");
  #|     const norm = (s) => process.platform === "win32" ? s.toLowerCase() : s;
  #|     const realOrResolve = (p) => {
  #|       const abs = path.resolve(p);
  #|       try {
  #|         return (fs.realpathSync.native || fs.realpathSync)(abs);
  #|       } catch (_) {
  #|         try {
  #|           const dir = (fs.realpathSync.native || fs.realpathSync)(path.dirname(abs));
  #|           return path.join(dir, path.basename(abs));
  #|         } catch (_) {
  #|           return abs;
  #|         }
  #|       }
  #|     };
  #|     const ra = realOrResolve(a);
  #|     const rb = realOrResolve(b);
  #|     if (norm(ra) === norm(rb)) return true;
  #|     try {
  #|       const sa = fs.statSync(a, { bigint: true });
  #|       const sb = fs.statSync(b, { bigint: true });
  #|       if (sa.ino !== 0n && sb.ino !== 0n && sa.dev === sb.dev && sa.ino === sb.ino) {
  #|         return true;
  #|       }
  #|     } catch (_) {}
  #|     return false;
  #|   } catch (_) { return a === b; }
  #| }

///|
/// Read raw bytes with a 4 MiB (4,194,304-byte) raw-byte limit, explicit UTF-8 BOM
/// rejection (RFC 8259 §8.1), and strict fatal UTF-8 decoding (no U+FFFD replacement).
extern "js" fn js_read_file_text(path : String) -> String =
  #| (p) => {
  #|   try {
  #|     const fs = require("node:fs");
  #|     const MAX_BYTES = 4194304;
  #|     const st = fs.statSync(p);
  #|     if (!st.isFile()) return "ERR:NOT_A_FILE";
  #|     if (st.size > MAX_BYTES) return "ERR:FILE_TOO_LARGE";
  #|     const buf = fs.readFileSync(p);
  #|     if (buf.length > MAX_BYTES) return "ERR:FILE_TOO_LARGE";
  #|     if (buf.length >= 3 && buf[0] === 0xEF && buf[1] === 0xBB && buf[2] === 0xBF) {
  #|       return "ERR:UTF8_BOM_NOT_ALLOWED";
  #|     }
  #|     let text;
  #|     try {
  #|       const dec = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
  #|       text = dec.decode(buf);
  #|     } catch (_) {
  #|       return "ERR:INVALID_UTF8";
  #|     }
  #|     return "OK:" + text;
  #|   } catch (e) {
  #|     const code = e && e.code ? String(e.code) : "IO_ERROR";
  #|     return "ERR:" + code;
  #|   }
  #| }

///|
/// Publish a complete sibling file. Only --force may replace a destination.
extern "js" fn js_write_file_text(
  path : String,
  content : String,
  force : Bool,
) -> String =
  #| (p, content, force) => {
  #|   const fs = require("node:fs");
  #|   const pathMod = require("node:path");
  #|   let pending;
  #|   try {
  #|     const dir = pathMod.dirname(p);
  #|     if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
  #|     const tmp = pathMod.join(dir, ".panelsaw-" + require("node:crypto").randomUUID() + ".tmp");
  #|     const fd = fs.openSync(tmp, "wx");
  #|     pending = tmp;
  #|     try {
  #|       fs.writeFileSync(fd, content, "utf8");
  #|     } finally {
  #|       fs.closeSync(fd);
  #|     }
  #|     if (force) {
  #|       fs.renameSync(tmp, p);
  #|       pending = undefined;
  #|     } else {
  #|       // An existence check followed by rename can overwrite a concurrent writer.
  #|       try {
  #|         fs.linkSync(tmp, p);
  #|       } catch (e) {
  #|         if (e.code === "EEXIST") return "EXISTS";
  #|         throw e;
  #|       }
  #|     }
  #|     return "OK";
  #|   } catch (e) {
  #|     const code = e && e.code ? String(e.code) : "IO_ERROR";
  #|     return "ERR:" + code;
  #|   } finally {
  #|     if (pending) {
  #|       try { fs.unlinkSync(pending); } catch (_) {}
  #|     }
  #|   }
  #| }
