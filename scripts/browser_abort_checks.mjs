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
      subtitle: el("canvas-subtitle").textContent, alert: el("canvas-alert").textContent,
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
      assert.match(ui.subtitle, board ? /本批全部交付/ : /交付未确认/);
      assert.doesNotMatch(ui.subtitle + ui.alert, /整单全部交付|整单部分交付/);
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
      if (aborted) {
        assert.equal(s.is_valid, false);
        assert.deepEqual(ui.rows[i], [
          "#" + s.rank, s.strategy_id, `已尝试 ${s.executed_batch_count}/${s.planned_batch_count} 批，交付总量未确认`, "FAIL",
        ], label);
        continue;
      }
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

  // Two valid plans may have identical cuts and different delivery obligations.
  async function checkDelivery(mode, badge, visible, missing = "") {
    const ui = await view();
    assert.ok(ui.badge.includes(badge), ui.badge);
    assert.ok(ui.subtitle.includes(visible), ui.subtitle);
    if (missing) assert.ok(ui.alert.includes(missing), ui.alert);
    const dir = fs.mkdtempSync(path.join(userDataDir, "delivery-"));
    await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dir });
    await click("#btn-download-svg");
    const file = await download(dir, "panelsaw_" + mode + ".svg");
    const xml = await cdp.ev(`(() => {
      const doc = new DOMParser().parseFromString(${JSON.stringify(file)}, "image/svg+xml");
      return [doc.documentElement.localName, doc.querySelector("title")?.textContent,
        doc.querySelector("text")?.textContent, doc.querySelector("desc")?.textContent];
    })()`);
    assert.equal(xml[0], "svg");
    assert.ok(xml[1].includes(visible) && xml[2].includes(visible), xml[2]);
    if (missing) assert.ok(xml[3].includes(missing), xml[3]);
    else assert.doesNotMatch(xml[3], /Unplaced IDs/);
    return file;
  }
  const single = JSON.parse(examples.single);
  single.board = { width: 531, height: 331 };
  single.rules = { max_stages: 2, kerf: 4, trim_left: 5, trim_right: 6, trim_top: 7, trim_bottom: 4 };
  single.parts = [{ id: "框料・甲𠮷", width: 320, height: 520, allow_rotate: true }];
  await uploadText(JSON.stringify(single));
  const first = await checkDelivery("replay", "校验 PASS", "全部交付 1/1");
  const id = "余件-β<&𠮷>";
  single.parts.push({ id, width: 19, height: 21, allow_rotate: false });
  await uploadText(JSON.stringify(single));
  assert.equal((await view()).step, "Step 0 / 0");
  assert.notEqual(await checkDelivery("replay", "校验通过", "部分交付 1/2", id), first);
  single.rules.max_stages = 1;
  await uploadText(JSON.stringify(single));
  assert.match((await view()).subtitle, /交付未确认/);
  assert.doesNotMatch((await view()).right, /全部交付|部分交付|成品交付/);

  const multi = JSON.parse(examples.multi);
  multi.order.parts.push({ ...multi.order.parts[0], id, width: 9999 });
  await uploadText(JSON.stringify(multi));
  await checkDelivery("compare", "本批部分交付", "本批部分交付 4/5", id);

  const cross = JSON.parse(examples.cross);
  cross.initial_inventory.length = 1;
  const second = cross.batches[1].order.parts;
  second[0].width = 397;
  await uploadText(JSON.stringify(cross));
  await click('[data-cmp-bidx="1"]');
  const full = await checkDelivery("compare", "整单全部交付 2/2", "本批全部交付 1/1");
  second.push({ ...second[0], id, width: 42, height: 41 });
  await uploadText(JSON.stringify(cross));
  await click('[data-cmp-bidx="1"]');
  const partial = await checkDelivery("compare", "整单部分交付 2/3", "本批部分交付 1/2", id);
  assert.notEqual(partial, full);
  await click('[data-cmp-bidx="0"]');
  await checkDelivery("compare", "整单部分交付 2/3", "本批全部交付 1/1");
  assert.ok(!(await view()).alert.includes(id));

  // The selected strategy may deliver less than the recommended one.
  const mixed = JSON.parse(examples.cross);
  const third = structuredClone(mixed.batches[1]);
  third.order.batch_id = "追加";
  const part = third.order.parts[0];
  part.width = 800;
  third.order.parts.push({ ...part, id: "角", width: 197 });
  mixed.batches.push(third);
  await uploadText(JSON.stringify(mixed));
  await click('[data-right-strat="new-first"]');
  await click('[data-cmp-bidx="2"]');
  await checkDelivery("compare", "整单部分交付 3/4", "本批部分交付 1/2", part.id);
  await click('[data-right-strat="remnant-first"]');
  await click('[data-cmp-bidx="2"]');
  await checkDelivery("compare", "整单全部交付 4/4", "本批全部交付 2/2");
  assert.equal((await view()).alert, "");
  console.log("DELIVERY_PASS zero-cut, multi-board, batches, strategy and SVG downloads");
}
