import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

export async function checkCompareSources({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }) {
  await fresh();
  const custom = JSON.parse(examples.cross);
  custom.batches.length = 1;
  custom.batches[0].order.batch_id = "CUSTOM";
  custom.batches[0].order.parts[0].id = "SIDE";
  custom.batches[0].order.parts[0].width = 710;
  const text = JSON.stringify(custom);
  const current = () => cdp.ev("window.__PANELSAW_DEBUG__.lastResult");
  const absent = () => cdp.ev("!document.querySelector('#cmp-e-p1w,#btn-cmp-abort-3000,#btn-cmp-reset-600,#btn-cmp-run-e')");
  const records = [];
  async function verify(label, batch, id, width, count, imported) {
    assert.equal(await absent(), imported);
    const dir = path.join(userDataDir, "source-" + label);
    fs.mkdirSync(dir);
    await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dir });
    await click("#btn-download-json");
    const file = path.join(dir, "panelsaw_compare_result.json");
    for (let i=0;i<100 && !fs.existsSync(file);i++) await sleep(50);
    const data = JSON.parse(fs.readFileSync(file,"utf8"));
    assert.deepEqual(data, await current());
    const ledger = data.details["remnant-first"].ledger;
    const order = ledger.batches[0].order;
    assert.deepEqual([order.batch_id,order.parts[0].id,order.parts[0].width,data.comparison.batch_count], [batch,id,width,count]);
    console.log("COMPARE_SOURCE_PASS", label, batch, id, width, count);
    records.push({label,batch,id,width,count,imported,area:data.comparison.strategies[0].delivered_parts_area});
  }
  await uploadText(text);
  await verify("custom", "CUSTOM", "SIDE", 710, 1, true);
  await cdp.ev("document.getElementById('cmp-cut-strat').value='horizontal-first';document.getElementById('cmp-cut-strat').dispatchEvent(new Event('change'))");
  await verify("horizontal", "CUSTOM", "SIDE", 710, 1, true);
  assert.ok((await current()).comparison.strategies.every(s=>s.cut_strategy==="horizontal-first"));
  const prior = await current();
  await uploadText("{");
  assert.deepEqual(await current(), prior);
  assert.equal(await absent(), true);
  await click("#btn-ds-e");
  await verify("builtin", "XB-1", "P1", 600, 2, false);
  await click("#btn-cmp-abort-3000");
  await verify("abort", "XB-1", "P1", 3000, 2, false);
  await click("#btn-cmp-reset-600");
  await verify("reset", "XB-1", "P1", 600, 2, false);
  await click("#btn-ds-imported");
  await verify("returned", "CUSTOM", "SIDE", 710, 1, true);
  await click('[data-mode="replay"]');
  await click('[data-mode="compare"]');
  await verify("mode", "CUSTOM", "SIDE", 710, 1, true);
  await click("#btn-reset-demo");
  await verify("demo-reset", "XB-1", "P1", 600, 2, false);
  await click("#btn-ds-imported");
  await verify("after-demo", "CUSTOM", "SIDE", 710, 1, true);
  await uploadText(text);
  await verify("reimport", "CUSTOM", "SIDE", 710, 1, true);
  return {records};
}
