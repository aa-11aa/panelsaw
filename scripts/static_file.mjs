import fs from "node:fs";
import path from "node:path";

// Only serve regular files whose canonical paths remain below the site root.
function below(root, name) {
  const child = path.relative(root, name);
  return child && !path.isAbsolute(child) && child !== ".." && !child.startsWith(".." + path.sep);
}

export function resolveStaticFile(root, url, mount = "/") {
  try {
    const pathname = decodeURIComponent((url || "/").split("?")[0]);
    if (!pathname.startsWith(mount)) return null;
    const relative = pathname.slice(mount.length) || "index.html";
    const site = fs.realpathSync(root);
    const candidate = path.resolve(site, relative);
    if (!below(site, candidate)) return null;
    const file = fs.realpathSync(candidate);
    if (!below(site, file)) return null;
    return fs.statSync(file).isFile() ? file : null;
  } catch {
    return null;
  }
}
