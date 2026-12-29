import assert from "node:assert/strict";

export async function checkMissingExamples({ cdp, baseUrl, examples, sleep, uploadText }) {
  const { identifier } = await cdp.send("Page.addScriptToEvaluateOnNewDocument", {
    source: `{
      const fetch = window.fetch;
      window.fetch = (url, ...args) => String(url).includes("/examples/")
        ? Promise.resolve(new Response("", { status: 503 })) : fetch(url, ...args);
    }`,
  });
  try {
    await cdp.send("Page.navigate", { url: baseUrl + "?examples=offline" });
    let ready = false;
    for (let i = 0; i < 100 && !ready; i++) {
      await sleep(100);
      ready = await cdp.ev(`document.getElementById("global-error")?.textContent.includes("503") &&
        !document.getElementById("file-import-json").disabled`);
    }
    assert(ready, "a sample fetch failure should leave the local file picker available");
    for (const [text, mode, selector] of [
      [examples.single, "replay", "#preset-a-2stage, #preset-a-3stage"],
      [examples.multi, "compare", "#btn-ds-c, #btn-ds-e"],
    ]) {
      await uploadText(text);
      const current = await cdp.ev(`(() => {
        const unavailable = [...document.querySelectorAll(${JSON.stringify(selector)})];
        return {
          mode: window.__PANELSAW_DEBUG__?.mode,
          passed: document.getElementById("valid-badge").textContent.includes("PASS"),
          disabled: unavailable.length === 2 && unavailable.every(b => b.disabled),
          error: document.getElementById("global-error").textContent,
        };
      })()`);
      assert.deepEqual(current, { mode, passed: true, disabled: true, error: "" });
    }
  } finally {
    await cdp.send("Page.removeScriptToEvaluateOnNewDocument", { identifier });
  }
}

// Executed in the page. Pause just the File under test before its read settles.
async function readCases(multi, single) {
  const input = document.getElementById("file-import-json");
  function select(file, read) {
    const transfer = new DataTransfer();
    transfer.items.add(file);
    input.files = transfer.files;
    if (read) input.files[0].arrayBuffer = read;
    input.dispatchEvent(new Event("change", { bubbles: true }));
  }
  async function current() {
    const { mode, error, calls } = window.__importTestSnapshot();
    const { sha256 } = await window.__importTestFullHash();
    return { mode, error, count: calls.length, sha256, width: document.getElementById("in-bw")?.value };
  }
  const result = {};
  const reset = () => document.getElementById("btn-reset-demo").click();
  const steps = {
    reset,
    preset: () => document.getElementById("preset-a-2stage").click(),
    edit: () => {
      const field = document.getElementById("in-bw");
      field.value = "1101";
      field.dispatchEvent(new Event("input", { bubbles: true }));
    },
    mode: () => document.querySelector('.mode-tab[data-mode="remnant"]').click(),
    readFailure: reset,
  };
  for (const [name, action] of Object.entries(steps)) {
    document.querySelector('.mode-tab[data-mode="replay"]').click();
    reset();
    const file = new File([multi], "pending.json");
    const bytes = await file.arrayBuffer();
    const gate = Promise.withResolvers();
    let read = false;
    select(file, () => { read = true; return gate.promise; });
    if (!read) throw new Error("The pending import did not start");
    action();
    const before = await current();
    if (name === "readFailure") gate.reject(new Error("input unavailable"));
    else gate.resolve(bytes);
    await gate.promise.catch(() => {});
    result[name] = JSON.stringify(await current()) === JSON.stringify(before);
  }
  const limit = 4 * 1024 * 1024;
  const border = new File([single, " ".repeat(limit - new Blob([single]).size)], "limit.json");
  const bytes = await border.arrayBuffer();
  const calls = window.__importTestCalls.length;
  select(border, () => Promise.resolve(bytes));
  await Promise.resolve();
  const atLimit = await current();
  result.exactLimit = atLimit.mode === "replay" && !atLimit.error && atLimit.count === calls + 1;
  let reads = 0;
  select(new File([border, " "], "over.json"), () => {
    reads++;
    return Promise.resolve(new ArrayBuffer(limit + 1));
  });
  await Promise.resolve();
  const after = await current();
  result.oversizeReads = reads;
  result.oversizeRejected = after.error.includes("FILE_TOO_LARGE") &&
    atLimit.sha256 === after.sha256 && atLimit.count === after.count;
  return result;
}

export async function checkImportOrder({ cdp, fresh, examples }) {
  // Observe the real bootstrap requests without delaying or replacing responses.
  const selector = ".mode-tab, #btn-reset-demo, #file-import-json";
  const { identifier } = await cdp.send("Page.addScriptToEvaluateOnNewDocument", {
    source: `{
      const fetch = window.fetch;
      window.__orderControls = () => [...document.querySelectorAll(${JSON.stringify(selector)})];
      window.__loadingChecks = [];
      window.fetch = (...args) => {
        window.__loadingChecks.push(window.__orderControls().every(control => control.disabled));
        return fetch(...args);
      };
    }`,
  });
  try {
    await fresh();
    const ready = await cdp.ev(`window.__loadingChecks.length > 1 && window.__loadingChecks.every(Boolean) &&
      window.__orderControls().length === 6 && window.__orderControls().every(control => !control.disabled)`);
    assert.equal(ready, true, "order controls must only activate after loading examples");
  } finally {
    await cdp.send("Page.removeScriptToEvaluateOnNewDocument", { identifier });
  }
  const result = await cdp.ev(`(${readCases})(${JSON.stringify(examples.multi)},${JSON.stringify(examples.single)})`);
  assert.deepEqual(result, {
    reset: true, preset: true, edit: true, mode: true, readFailure: true,
    exactLimit: true, oversizeReads: 0, oversizeRejected: true,
  });
  return result;
}
