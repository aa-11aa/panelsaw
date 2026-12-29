// Exercise drafts with real keyboard events and check saved files against
// independent CLI inputs. This runs inside the existing browser import suite.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const cli = fileURLToPath(new URL("../_build/js/debug/build/cmd/panelsaw/panelsaw.js", import.meta.url));

export async function checkOrderTransitions({ cdp, fresh, uploadText, examples, userDataDir, sleep }) {
  const field = s => "document.querySelector(" + JSON.stringify(s) + ")";
  const value = s => cdp.ev(field(s) + ".value");
  const click = s => cdp.ev(field(s) + ".click()");
  const result = () => cdp.ev("window.__PANELSAW_DEBUG__.lastResult");
  const hash = () => cdp.ev("window.__importTestFullHash()");
  const blocked = () => cdp.ev(`["json","svg"].every(type =>
    document.getElementById("btn-download-" + type).disabled)
    && !document.getElementById("valid-badge").textContent.includes("PASS")`);
  async function edit(s, text) {
    await cdp.ev(field(s) + ".select()");
    await cdp.send("Input.insertText", { text });
  }
  async function press(key, windowsVirtualKeyCode) {
    for (const type of ["keyDown", "keyUp"]) {
      const text = type === "keyDown" ? (key === "Enter" ? "\r" : key === " " ? " " : "") : "";
      await cdp.send("Input.dispatchKeyEvent", { type, key, code: key === " " ? "Space" : key, windowsVirtualKeyCode, text });
    }
  }
  async function activate(s, space = false) {
    await cdp.ev(field(s) + ".focus()");
    if (space) await press(" ", 32);
    else await press("Enter", 13);
    assert.ok(await cdp.ev("document.activeElement === " + field(s)), "focus lost on " + s);
  }
  async function horizontal(s) {
    await cdp.ev(field(s) + ".focus()");
    await press("End", 35);
    assert.equal(await value(s), "horizontal-first");
  }
  const dir = fs.mkdtempSync(path.join(userDataDir, "orders-"));
  await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dir });
  async function download(mode) {
    await click("#btn-download-json");
    const file = path.join(dir, "panelsaw_" + mode + "_result.json");
    for (let i = 0; i < 100 && !fs.existsSync(file); i++) await sleep(50);
    return JSON.parse(fs.readFileSync(file, "utf8"));
  }
  function validate(command, order, plan, expected) {
    const input = path.join(dir, "order.json"), output = path.join(dir, "plan.json");
    fs.writeFileSync(input, JSON.stringify(order));
    fs.writeFileSync(output, JSON.stringify(plan));
    const run = spawnSync(process.execPath, [cli, command, "--input", input, "--plan", output], { encoding: "utf8" });
    assert.equal(run.status, expected, run.stderr);
    assert.equal(JSON.parse(run.stdout).is_valid, expected === 0);
  }

  const beginImport = text => cdp.ev(`(() => {
    const input = document.getElementById("file-import-json");
    const dt = new DataTransfer();
    dt.items.add(new File([${JSON.stringify(text)}], "next.json"));
    input.files = dt.files;
    const bytes = input.files[0].arrayBuffer();
    input.files[0].arrayBuffer = () => new Promise(resolve => {
      window.finishOrderRead = () => resolve(bytes);
    });
    input.dispatchEvent(new Event("change", { bubbles: true }));
  })()`);
  async function finishImport() {
    await cdp.ev("window.finishOrderRead()");
    for (let i = 0; i < 100 && await blocked(); i++) await sleep(30);
    assert.equal(await blocked(), false);
  }

  await fresh();
  const old = JSON.parse(examples.single);
  const next = structuredClone(old);
  next.board.width = 1349;
  next.parts[0].id = "NEW-A";
  // Deliberately hold only the file read. Neither download handler may
  // deliver the previous order, even if a synthetic click bypasses disabled.
  await beginImport(JSON.stringify(next));
  await cdp.ev(`(() => {
    for (const kind of ["svg", "json"]) {
      document.getElementById("btn-download-" + kind).dispatchEvent(new MouseEvent("click"));
    }
  })()`);
  assert.ok(await blocked());
  await sleep(200);
  assert.deepEqual(fs.readdirSync(dir), []);
  await finishImport();
  const exported = await download("replay");
  assert.equal(exported.plan.board.width, 1349);
  validate("validate", next, exported, 0);
  validate("validate", old, exported, 2);
  console.log("ORDER_TRANSITION_PASS pending import and replay file");

  await edit("#in-bw", "1401");
  await edit('[data-pidx="0"] [data-pf="id"]', "EDIT");
  const rotate = '[data-pidx="0"] [data-pf="allow_rotate"]';
  await click(rotate);
  await uploadText("{");
  assert.ok(await blocked());
  assert.match(await cdp.ev('document.getElementById("global-error").textContent'), /草稿/);
  await activate("#mode-compare");
  await activate("#mode-replay");
  assert.equal(await value("#in-bw"), "1401");
  assert.equal(await value('[data-pidx="0"] [data-pf="id"]'), "EDIT");
  assert.equal(await cdp.ev(field(rotate) + ".checked"), true);
  assert.ok(await blocked());
  await edit("#in-bw", "bad");
  await horizontal("#in-cut-strat");
  assert.ok(await blocked());
  await uploadText(examples.single);
  assert.equal((await result()).plan.plan.strategy, "horizontal-first");
  assert.equal(await value("#in-bw"), String(old.board.width));
  assert.equal(await blocked(), false);

  await activate("#mode-compare");
  const before = await hash();
  await edit("#cmp-e-p1w", "743");
  await activate("#btn-ds-e");
  assert.equal(await value("#cmp-e-p1w"), "743");
  assert.ok(await blocked());
  await activate("#btn-ds-c", true);
  await horizontal("#cmp-cut-strat");
  await activate("#btn-ds-e");
  assert.deepEqual(await hash(), before);
  await activate('[data-right-strat="new-first"]');
  await activate('[data-cmp-bidx="1"]', true);
  assert.equal(await value("#cmp-e-p1w"), "743");
  assert.ok(await blocked());
  await click("#btn-cmp-run-e");
  const comparison = await download("compare");
  const ledger = comparison.details["remnant-first"].ledger;
  const order = JSON.parse(examples.cross);
  assert.equal(ledger.batches[0].order.parts[0].width, 743);
  validate("batch", order, ledger, 2);
  order.batches[0].order.parts[0].width = 743;
  validate("batch", order, ledger, 0);
  await edit("#cmp-e-p1w", "bad");
  await horizontal("#cmp-cut-strat");
  await uploadText(examples.cross);
  assert.ok((await result()).comparison.strategies.every(s => s.cut_strategy === "horizontal-first"));
  await activate("#btn-ds-e");
  assert.equal(await value("#cmp-e-p1w"), "bad");
  assert.ok(await blocked());
  await activate("#btn-cmp-reset-600");
  assert.ok((await result()).comparison.strategies.every(s => s.cut_strategy === "horizontal-first"));
  console.log("ORDER_TRANSITION_PASS drafts, direction, strategy, batch and ledger file");

  await activate("#mode-remnant");
  await edit("#rem-min-w", "73");
  await activate('[data-view-rem-batch="1"]');
  assert.ok(await cdp.ev('document.querySelector("[data-switch-rb].btn-primary").dataset.switchRb === "1"'));
  assert.match(await cdp.ev('document.getElementById("canvas-title").textContent'), /ORDER-B/);
  await activate('[data-switch-rb="0"]', true);
  await activate('[data-stock-id="B1"]');
  await activate("#mode-conflict");
  await press("Home", 36);
  await press("Tab", 9);
  assert.equal(await cdp.ev("document.activeElement.id"), "btn-reset-demo");
  await activate("#mode-remnant", true);
  assert.equal(await value("#rem-min-w"), "73");
  assert.ok(await blocked());
  await activate(".flow-card:not([data-stock-id='B1'])");
  await edit("#rem-min-w", "499");
  await activate("#btn-run-remnant");
  assert.equal(await cdp.ev("document.querySelector('.flow-card.selected').dataset.stockId"), "B1");
  assert.equal(await cdp.ev('document.getElementById("btn-download-json").disabled'), false);
  console.log("ORDER_TRANSITION_PASS inventory, focus and selection");

  await beginImport(examples.single);
  await activate('[data-stock-id="B1"]');
  assert.ok(await blocked());
  await finishImport();
  assert.equal(await value("#in-bw"), String(old.board.width));
  await cdp.ev(field('[data-del-part="1"]') + ".focus()");
  await press("Enter", 13);
  assert.equal(await cdp.ev("document.activeElement.value"), old.parts[2].id);
  await activate("#btn-add-part");
  await activate("#mode-compare");
  await beginImport(JSON.stringify(next));
  await activate("#btn-ds-e");
  await activate("#mode-compare");
  assert.ok(await blocked());
  await finishImport();
  assert.equal(await value("#in-bw"), "1349");
  console.log("ORDER_TRANSITION_PASS browsing during read and keyboard row editing");
}
