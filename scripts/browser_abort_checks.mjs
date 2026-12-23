// Exercises the real Wasm workbench via the import suite's Chrome session.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

export async function checkAbortViews({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }) {
  await fresh();
  assert.equal(await cdp.ev("location.pathname"), "/panelsaw/");
  const current = () => cdp.ev("window.__PANELSAW_DEBUG__.lastResult");
  const view = () => cdp.ev(`(() => {
    const el = id => document.getElementById(id);
    const slider = el("step-slider");
    return {
      step: el("step-indicator").textContent, summary: el("step-summary").textContent,
      slider: [slider.value, slider.max], badge: el("valid-badge").textContent,
      play: el("btn-play-toggle").textContent, error: el("global-error").textContent,
      disabled: [...document.querySelectorAll("#replay-bar button, #play-speed, #step-slider")].map(x => x.disabled),
      board: !!el("cut-svg").querySelector("g rect"), svg: !el("btn-download-svg").disabled,
      rows: [...el("dock-content").querySelectorAll("tr[data-pick-strat]")].map(r => [...r.cells].map(c => c.textContent)),
      stockOptions: el("board-selector").options.length,
      right: el("right-body").textContent
    };
  })()`);

  async function download(dir, name) {
    const file = path.join(dir, name);
    for (let i = 0; i < 100; i++) {
      if (fs.existsSync(file)) return fs.readFileSync(file, "utf8");
      await sleep(50);
    }
    assert.fail("No download: " + name);
  }

  async function verify(label, { aborted, board, steps, batch = 0 }) {
    let ui = await view();
    for (let i = 0; i < 100 && (ui.board !== board || ui.svg !== board || ui.step !== `Step ${steps} / ${steps}`); i++) {
      await sleep(50);
      ui = await view();
    }
    assert.equal(ui.board, board, label);
    assert.equal(ui.svg, board, label);
    assert.equal(ui.step, `Step ${steps} / ${steps}`, label);
    assert.deepEqual(ui.slider, [String(steps), String(steps)], label);
    assert.equal(ui.play, "播放");
    assert.ok(ui.disabled.length > 0 && ui.disabled.every(disabled => disabled === (steps === 0)));
    assert.equal(ui.stockOptions, 0);
    if (!board) assert.doesNotMatch(ui.summary, /第.*刀|Stage/);
    if (aborted) {
      assert.match(ui.badge, /提前中止/);
      assert.doesNotMatch(ui.right, /PASS/);
    } else assert.match(ui.badge, /PASS/);

    const dir = path.join(userDataDir, "downloads-" + label);
    fs.mkdirSync(dir);
    await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dir });
    await click("#btn-download-json");
    await click("#btn-download-svg");
    const report = JSON.parse(await download(dir, "panelsaw_compare_result.json"));
    assert.deepEqual(report, await current());
    const rows = report.comparison.strategies;
    assert.equal(rows.length, 3);
    assert.equal(ui.rows.length, 3);
    for (const [i, s] of rows.entries()) {
      assert.equal(s.aborted, aborted);
      const pct = s.cross_batch_utilization === null ? "N/A (分母为 0)" :
        (Number(s.cross_batch_utilization) * 100).toFixed(2) + "%";
      assert.deepEqual(ui.rows[i], [
        "#" + s.rank, s.strategy_id, s.delivered_part_count + " / " + s.unplaced_part_count,
        s.consumed_new_board_count + " (" + s.consumed_new_board_area + ")",
        s.consumed_remnant_count + " (" + s.consumed_remnant_area + ")",
        s.delivered_parts_area, pct, s.external_input_material_area + " (加工 " + s.processed_material_area + ")",
        s.kerf_loss, s.trim_loss, s.scrap_area, String(s.total_cuts),
        (s.is_valid ? "PASS" : "FAIL") + " (" + s.area_balance_error + ")",
      ], label);
    }
    if (board) {
      assert.equal(await download(dir, "panelsaw_compare.svg"), report.details["remnant-first"].batch_svgs[batch]);
    } else {
      // The browser can create auxiliary downloads.htm files in this directory.
      // Assert against PanelSaw SVG downloads specifically.
      assert.ok(!fs.readdirSync(dir).some(name => /^panelsaw_.*\.svg(?:\.crdownload)?$/i.test(name)));
    }
    console.log("ABORT_VIEW_PASS", label, ui.step);
  }

  const good = { aborted: false, board: true, steps: 1 };
  const empty = { aborted: true, board: false, steps: 0 };
  await click('[data-mode="compare"]');
  await click("#btn-ds-e");
  await verify("case-e", good);
  await click("#btn-cmp-abort-3000");
  await verify("immediate", empty);
  await click('[data-dock="cuts"]');
  assert.match(await cdp.ev('document.querySelector("#dock-content").innerText'), /0 刀/);
  await click('[data-dock="panels"]');
  assert.match(await cdp.ev('document.querySelector("#dock-content").innerText'), /无叶节点/);
  await click("#btn-cmp-reset-600");
  await verify("reset", good);
  await click("#btn-play-toggle");
  assert.equal((await view()).play, "暂停");
  await click("#btn-cmp-abort-3000");
  await sleep(950);
  await verify("playing-abort", empty);
  await click('[data-mode="replay"]');
  assert.match((await view()).step, /6 \/ 6/);
  await click("#btn-play-toggle");
  await click('[data-mode="compare"]');
  await sleep(950);
  await verify("mode-return", empty);

  const order = JSON.parse(examples.cross);
  order.batches[1].order.parts[0].width = 5000;
  await uploadText(JSON.stringify(order));
  await click('[data-cmp-bidx="0"]');
  await verify("executed", { ...good, aborted: true });
  await click('[data-cmp-bidx="1"]');
  await verify("failed", { ...empty, batch: 1 });
  await click('[data-cmp-bidx="0"]');
  await verify("back-to-executed", { ...good, aborted: true });

  order.batches.length = 1;
  const added = order.initial_inventory.pop();
  order.batches[0].added_new_boards = [added];
  await uploadText(JSON.stringify(order));
  await verify("imported", good);
  const original = await current();
  await uploadText("{");
  assert.ok((await view()).error);
  assert.deepEqual(await current(), original);
  await verify("rejected-file", good);
  added.width = 0;
  await uploadText(JSON.stringify(order));
  assert.equal((await view()).error, "");
  await verify("invalid-board", empty);
  added.width = 1000;
  order.batches[0].order.parts[0].width = 1000;
  await uploadText(JSON.stringify(order));
  await verify("exact-fit", { ...good, steps: 0 });
  await click('[data-dock="panels"]');
  assert.match(await cdp.ev('document.querySelector("#dock-content").innerText'), /P1/);
  await uploadText(examples.cross);
  await verify("recovered", good);
}
