// Keep both suites on the browser the reviewer selected.
import fs from "node:fs";
import path from "node:path";

function available(file) {
  try {
    fs.accessSync(file, fs.constants.X_OK);
    return fs.statSync(file).isFile();
  } catch {
    return false;
  }
}

function candidates() {
  if (process.platform === "win32") {
    const roots = [process.env["ProgramFiles(x86)"], process.env.ProgramFiles,
      process.env.ProgramW6432, process.env.LOCALAPPDATA].filter(p => p && path.isAbsolute(p));
    return ["Microsoft/Edge/Application/msedge.exe", "Google/Chrome/Application/chrome.exe"]
      .flatMap(name => [...new Set(roots)].map(root => path.join(root, name)));
  }
  if (process.platform === "darwin") {
    return ["/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"];
  }
  return ["/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome", "/usr/bin/microsoft-edge"];
}

export function findBrowser() {
  const requested = process.env.PANELSAW_BROWSER;
  if (requested) {
    const file = path.resolve(requested);
    if (available(file)) return file;
    throw new Error("PANELSAW_BROWSER does not point to an accessible executable. Check the path or unset it for automatic detection.");
  }
  const found = candidates().find(available);
  if (!found) throw new Error("No Chromium, Edge or Chrome found. Set PANELSAW_BROWSER to the executable.");
  return found;
}
