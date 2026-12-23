// Run against the real import, form, replay, and file download chain.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

export async function checkPartIds({ cdp, click, fresh, uploadText, examples, userDataDir, sleep }) {
  await fresh();
  assert.equal(await cdp.ev("location.pathname"), "/panelsaw/");
  const fields = () => cdp.ev("Array.from(document.querySelectorAll('[data-pf=id]'), el => el.value)");
  const setId = (i, value) => cdp.ev("document.querySelectorAll('[data-pf=id]')[" + i + "].value=" + JSON.stringify(value));
  const result = () => cdp.ev("window.__PANELSAW_DEBUG__.lastResult");
  const run = () => click("#btn-run-single");
  const order = JSON.parse(examples.single);
  const assertIds = (data, ids) => {
    assert.equal(data.validation.is_valid, true);
    const p = data.plan.plan;
    const placed = p.tree.nodes.filter(n => n.kind === "finished_part").map(n => n.part_id);
    assert.deepEqual([...placed, ...p.unplaced_part_ids].sort(), [...ids].sort());
  };

  const trio = ["A\nB", "AB", "A\\nB"];
  order.parts.forEach((p, i) => { p.id = trio[i]; });
  await uploadText(JSON.stringify(order));
  const encoded = ["A\\nB", "AB", "A\\\\nB"];
  assert.deepEqual(await fields(), encoded);
  await run();
  assertIds(await result(), trio);
  await click('[data-dock="panels"]');
  const labels = await cdp.ev("Array.from(document.querySelectorAll('#dock-content tbody td:nth-child(3)'), el => el.textContent)");
  for (const id of encoded) assert.ok(labels.includes(id));
  await cdp.ev('document.querySelector("#in-kerf").value = "4"');
  await run();
  assertIds(await result(), trio);
  assert.equal((await result()).plan.plan.rules.kerf, 4);

  const special = "  甲\r\n乙\r丙\0丁\t\"'&<b>木🪵</b>  ";
  order.parts[0].id = special;
  await uploadText(JSON.stringify(order));
  await run();
  assertIds(await result(), [special, ...trio.slice(1)]);
  await click('[data-dock="panels"]');
  assert.equal(await cdp.ev("document.querySelectorAll('.part-row b, #dock-content b, #cut-svg b').length"), 0);
  assert.ok(await cdp.ev("document.querySelector('#dock-content').textContent.includes('<b>木🪵</b>')"));

  // Deleting a preceding row must not rebind an ID to the old index.
  await click('[data-del-part="0"]');
  assert.deepEqual(await fields(), encoded.slice(1));
  await setId(0, "新\\r\\n件\\0甲");
  await run();
  const edited = ["新\r\n件\0甲", trio[2]];
  assertIds(await result(), edited);
  const dest = path.join(userDataDir, "part-id-export");
  fs.mkdirSync(dest);
  await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: dest });
  await click("#btn-download-json");
  const file = path.join(dest, "panelsaw_replay_result.json");
  for (let i = 0; i < 100 && !fs.existsSync(file); i++) await sleep(50);
  const exported = JSON.parse(fs.readFileSync(file, "utf8"));
  assert.deepEqual(exported, (await result()).plan);
  assert.equal(exported.kind, "single_board_plan");
  assertIds({ plan: exported, validation: exported.validation }, edited);
  const editedOrder = structuredClone(order);
  editedOrder.parts = editedOrder.parts.slice(1);
  editedOrder.parts.forEach((part, i) => { part.id = edited[i]; });
  const input = path.join(dest, "order.json");
  fs.writeFileSync(input, JSON.stringify(editedOrder));
  const cli = fileURLToPath(new URL("../_build/js/debug/build/cmd/panelsaw/panelsaw.js", import.meta.url));
  const checked = spawnSync(process.execPath, [cli, "validate", "--input", input, "--plan", file], { encoding: "utf8" });
  assert.equal(checked.status, 0, checked.stderr || checked.stdout);
  assert.equal(JSON.parse(checked.stdout).is_valid, true);

  await click("#preset-a-3stage");
  await click('[data-del-part="1"]');
  await click("#btn-add-part");
  assert.deepEqual(await fields(), ["P1", "P3", "P4"]);
  await click('[data-del-part="0"]');
  await click("#btn-add-part");
  await click("#btn-add-part");
  assert.deepEqual(await fields(), ["P3", "P4", "P5", "P6"]);
  await click('[data-del-part="2"]');
  await click("#btn-add-part");
  const ids = await fields();
  assert.equal(new Set(ids).size, 4);
  assertIds(await result(), ids);
  await setId(1, ids[0]);
  await run();
  const duplicate = await result();
  assert.equal(duplicate.validation.is_valid, false);
  assert.ok(duplicate.validation.result.issues.some(i => i.code === "DuplicatePartId"));
}
