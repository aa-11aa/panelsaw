# PanelSaw

[![CI](https://github.com/aa-11aa/panelsaw/actions/workflows/ci.yml/badge.svg)](https://github.com/aa-11aa/panelsaw/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**板材分级直切规划与工艺校验引擎（Staged Guillotine Panel Cutting Planner, Cross-Order Remnant Reuse Engine & Independent Replay Validator）**

- **公开仓库**：https://github.com/aa-11aa/panelsaw
- **在线 Wasm 演示工作台**：https://aa-11aa.github.io/panelsaw/
- **视频演示**：[六刀切出三件成品，再看余料如何跨单复用](https://raw.githubusercontent.com/aa-11aa/panelsaw/main/.github/demo/panelsaw-0.1.5-zh.mp4)（0.1.5，1 分 44 秒，MP4，中文合成旁白） · [字幕](https://github.com/aa-11aa/panelsaw/blob/main/.github/demo/panelsaw-0.1.5-zh.srt)
- **MoonBit 模块**：`aa-11aa/panelsaw`（`0.1.13`，许可证 `MIT`）。
- **版本记录**：[更新日志](CHANGELOG.md) · [Mooncakes 版本列表](https://mooncakes.io/docs/aa-11aa/panelsaw)

---

## 先试一次逐刀校验

在[在线工作台](https://aa-11aa.github.io/panelsaw/)打开三阶段样例，按第 1 刀到第 6 刀回放，检查三件成品的去向。也可以在源码根目录使用 MoonBit RC3、Node.js 22 或更高版本和 Bash 运行以下命令。

```bash
(
  set -eu
  out="$(mktemp -d)"
  order=examples/case_a_3stage_order.json
  moon run --target js cmd/panelsaw -- plan --input "$order" --cut-strategy vertical-first --output "$out/plan.json"
  moon run --target js cmd/panelsaw -- validate --input "$order" --plan "$out/plan.json"
  printf '方案文件 %s\n' "$out/plan.json"
)
```

校验结果应为 `is_valid=true`。打开方案文件，查看 `plan.stats`。本例用 6 刀切出 3 件，成品 526100 mm²、锯缝 9240 mm²、余料 64660 mm²，三者之和等于原板的 600000 mm²。

**校验通过时还要看交付数量。** 一张板可以成功切出 1 件，同时还有 1 件未交付。此时方案的 `plan.status` 为 `partial`。在回放 JSON 中查看顶层 `delivery`，其中 `delivered_part_count` 和 `requested_part_count` 分别是已交付数和需求数，`unplaced_part_ids` 列出欠件。旧版回放可能没有这个字段，需对照原订单和方案。

再试一个方向错误的方案。下方 Bash 命令核对预期退出码 2。

```bash
rc=0
moon run --target js cmd/panelsaw -- validate --input examples/case_d_unexecutable_order.json --plan examples/case_d_unexecutable_plan.json || rc=$?
test "$rc" -eq 2
```

报告应指出 `StageDirectionMismatch` 和 `step: 3`。第 3 刀违反了该阶段的方向约束。这个结论只针对给定方案，订单可能还有其他可行切法。

## 1. 项目目标与应用场景

在定制家居、板式家具、建筑装饰板与金属/亚克力矩形下料场景中，一个常见且代价高昂的工程问题是：**板件在二维平面上能够无重叠地摆入原板，但未必能按照工业推台锯/电子开料锯的分级贯穿直切（staged guillotine）工艺完成实际加工**。

PanelSaw 使用纯 **MoonBit**（零第三方核心依赖，标准库实现，支持 JS 与标准线性内存 Wasm 双后端）构建，聚焦三个核心工程价值：

1. **工业 2-stage / 3-stage 分级贯穿直切规划与独立逐刀重放校验**：输出完整切割树（`CutTree`）与有序刀次序列，由独立校验器从外部原始订单出发逐刀重放，严格保证面积守恒误差为 **`0 mm²`**（零浮点容差）。
2. **跨订单余料回收与来源追踪**：按宽、高和面积阈值区分余料与废料，达到阈值即合格。记录完整时可追踪原板、批次、叶节点和再次切割，检查重复领用。导入的历史记录缺少切割树时，只能检查来源和容量的必要条件，无法证明原始切割在几何上可行。
3. **三策略量化对比与浏览器 Wasm 工作台**：在同一初始库存快照下对比 `NewStockFirst`、`RemnantFirst`、`BestFit`，并通过标准线性内存 Wasm（零外部导入）在浏览器中提供真实逐刀回放、余料追踪、三策略对比与冲突定位。

---

## 2. 工业 2-Stage / 3-Stage 贯穿直切与工艺约束

- **精确整数几何**：全部线性尺寸采用 `Int32` 毫米（上限 `1_000_000 mm`），面积采用 `Int64` 平方毫米（乘法前类型提升，安全上限 `MAX_SAFE_AREA = 9_000_000_000_000_000_000 mm²`），禁止用浮点误差容忍代替几何正确性。
- **分级贯穿直切**：
  - 每次切割必须完整贯穿当前未被消耗的子板，生成两块正尺寸、不重叠的子板。
  - 第一阶段可选水平或垂直方向；同一阶段刀次方向一致，相邻阶段方向交替；同方向连续切割不增加阶段数；严格区分 2-stage 与 3-stage 上限。
- **锯缝、四边修边与纹理方向**：
  - 逐刀扣除非负整数锯缝损耗（`kerf × 切割边长`）。
  - 原板四边独立修边作为预处理一次核算（`trim_loss = board_area - usable_area`，四角不重复计入）；跨批次复用已修边余料默认不重复扣修边（`NoRetrim`），如需再修边须显式指定（`ExplicitRetrim`）。
  - 支持材料类别、厚度匹配与纹理方向（`NoGrain` / `HorizontalGrain` / `VerticalGrain`）对 90° 旋转的限制。

> **阶段作用域（重要）**：`max_stages` 作用于**每个库存单元对应的一棵切割计划树**，不是每张原板或整个订单的全局累计。同一批次回收余料被重新领用时，它是新的 stock，阶段从 1 重新起算；沿原始板材血缘由新板→余料→二次余料的完整加工路径可能超过 2 或 3 阶段。当前不提供“原板全生命周期统一阶段预算”。另外，内置规划器的 `max_stages=3` 第三阶段**只用于修整条带多余跨度**（不是通用第三切割阶段）；它更接近原 2GCSP 的最终修整层，但不应被当作与外部实现的完全等价配置。**独立校验器**只按每棵树的几何、方向、阶段上限和执行性校验，不会要求第三阶段必须是一成品一余料；因此第三阶段最后一刀两侧均为成品的合法方案会被校验器接受（内置规划器仍可能对该订单返回 partial）。详见 [docs/limitations-and-scope.md](docs/limitations-and-scope.md)。

---

## 3. 独立逐刀重放校验与信任边界

独立校验器**不调用规划器重新排样**，而是从外部原始订单出发，维护当前有效子板集合并逐刀重放：

- `validate_plan_against(board, rules, parts, plan)`：以外部传入的原板、工艺规则与需求为权威依据，即使方案内部自洽，若擅自篡改板材尺寸、锯缝、修边或阶段上限仍会被拒绝。
- `validate_plan(plan, parts)`：基于方案内嵌规则校验切割树、刀次序列、需求交付与 `0 mm²` 面积守恒。
- `validate_batch_transition` / `validate_multi_batch_sequence` / `validate_ledger_against_order`：独立核验跨批次库存完整性、来源唯一性、无循环血缘、无重复领用、无虚增子余料面积与跨批次面积守恒。

**非法切割定位实测（Case D）**：
- 反例 1（`examples/case_d_through_cut_conflict_plan.json`）：独立校验精确拒绝 `InvalidCutPosition`，定位 **第 2 刀 / 父板 N1**（预期 `0 < position < 400`，实际 `position = 450`）。
- 反例 2（`examples/case_d_unexecutable_plan.json`）：独立校验精确拒绝 `StageDirectionMismatch`，定位 **第 3 刀 / 父板 N2**（预期 `Horizontal for stage 2`，实际 `Vertical`）。
- 输出 `conclusion_scope = "plan_unexecutable_order_feasibility_unproven"`，严格区分“当前指定方案不可执行”与“订单数学上无解”。

---

## 4. 代表性实测案例与适用范围

### 4.1 六刀三阶段逐刀回放（Case A）
- 输入：原板 `1000×600 mm`，锯缝 `3 mm`，无修边，禁止旋转；需求 `P1 600×300`、`P2 400×290`、`P3 390×590`。
- 实测结果：
  - **3-stage (`VerticalFirst`)**：`Complete`（3/3 交付），`6 刀`，实际使用 `3` 阶段，成品面积 `526,100 mm²`，锯缝 `9,240 mm²`，剩余 `64,660 mm²`，面积误差 **`0 mm²`**。
  - **2-stage (`VerticalFirst`)**：`Partial`（2/3 交付，未完成 `[P2]`），`4 刀`，锯缝 `6,570 mm²`，面积误差 **`0 mm²`**。

### 4.2 `397×500` 余料跨订单复用（Case B）
- 输入：期初原板 `1000×500 mm`（`500,000 mm²`），锯缝 `3 mm`，最小回收宽/高 `100 mm`；订单 A 需 `600×500`，订单 B 需 `300×500`。
- 实测结果：
  - 订单 A：交付 `600×500`（`300,000 mm²`），锯缝 `1,500 mm²`，回收余料 `ORDER-A-R-B1-N2`（`397×500`，`198,500 mm²`）。
  - 订单 B：领用上述余料，新增原板消耗 **`0`**；交付 `300×500`（`150,000 mm²`），锯缝 `1,500 mm²`，剩余 `94×500`（`47,000 mm²`，因宽 `< 100 mm` 归为废料）。
  - 跨订单面积总账：`500,000 = 300,000 + 150,000 + 1,500 + 1,500 + 47,000`，误差 **`0 mm²`**。

**不同余料共用空间时怎样验收**　把 2×4 mm 原板分成两块已耗的 2×2 mm 板。若五片可用的 1×1 mm 余料各有一个不同的缺档父板，五个父板至少共需 10 mm²，超过原板的 8 mm²。从 0.1.11 起，规划前就会拒绝这份历史。若每片都有独立的 1×2 mm 父板，四片即可容纳。可运行 `moon test --target js --frozen -j 1 inventory_projection_test.mbt` 复核。

**缺档余料的验收示例**　100×100 mm 原板可直接切出两块 50×100 mm 余料。若两块都可用，且各自声明不同的缺档父板，原板就没有空间容纳这两次中间切割。从 0.1.10 起，程序会在预检和重放时拒绝该记录。两块 49×100 mm 余料仍可分别从两块 50×100 mm 父板切出。可用 `moon test --target js --frozen -j 1 inventory_projection_test.mbt` 复核。详见[历史库存边界](docs/limitations-and-scope.md#7-历史库存的真实性边界)。

### 4.3 三策略量化对比（Case E 跨批次 & 120 场景批量对照）
- **指定人工可复算跨批次案例（Case E，`examples/case_e_cross_batch_compare.json`）**：2 张 `1000×500` 新原板，连续两批需求 `600×500` 与 `300×500`（锯缝 `3 mm`）：
  - `RemnantFirst+VerticalFirst`：新板 1 张（外部投入 `500,000 mm²`），复用内部余料 `198,500 mm²`（不重复计入外部投入），交付 `450,000 mm²`，跨批次利用率 **`90.00%`**，误差 `0 mm²`。
  - `BestFit+VerticalFirst` / `NewStockFirst+VerticalFirst`：新板 2 张（外部投入 `1,000,000 mm²`），交付 `450,000 mm²`，跨批次利用率 **`45.00%`**，误差 `0 mm²`。
  - *适用范围说明*：`90% / 45% / 45%` 仅针对上述特定跨批次示例，不代表普遍提升比例，也不预设任一策略永远获胜。
- **首件旋转复试**。例如净板 400×400 mm、锯缝 3 mm，首件 220×217 可旋转，另一件 217×177 禁止旋转。先纵切 217 mm，再沿条带横切 220 mm，两件恰好占满条带（220 + 3 + 177 = 400）。0.1.9 在原方案只交部分零件、排序后的首件两个方向都放得下时，多试一次旋转首件。只有能全部交付才采用新方案。
- **两条等宽条带的复试**。净板 403×997 mm，锯缝 3 mm，六件都宽 200 mm。把长度 597、197、197 分在一条，把 497、297、197 分在另一条，每条加两道锯缝后恰好 997 mm。单板规划先得到部分方案，且恰好开了两条等宽条带、所有待排件同宽且朝向固定时，才会尝试重新分组。每次符合条件的候选板搜索最多检查 65,536 次候选和。只在全部放下并满足锯缝要求时替换原布局。先横切时宽高互换。多板规划先过滤材料、厚度和纹理，订单即使允许旋转，纹理也可能锁定该板上的朝向。
- **用料与整单取舍**。多板求解中，只要某块候选板重组成功，就按相同库存策略和切向，从期初库存再计算一次不重组的方案。单批比较整批，跨批比较两份整单账本。交付件数相同再比较新板面积、废料、锯缝和刀数，同分保留重组方案。单次手动调用 `plan_batch` 无法预知后续需求。适用范围与反例见[跨批说明](docs/limitations-and-scope.md#4-启发式与全局最优)。
- **用料取舍**。对照 0.1.8，固定的 720 次任务多交 1 件，累计少用新板 5,557,522 mm²，废料增加 111,032 mm²，锯缝损失增加 6,712 mm²，多 2 刀。按原业务评分比较 360 组两批任务，10 组改善、11 组变差、339 组持平。本组样本的旧账本仍可独立重放。复现历史布局请使用当时的版本。
- **批量确定性对照（`cmd/main`）**：**120 组**无 ID 业务去重场景 × 2 批次 × 3 策略（仅先纵切）= **720 次规划**，其中 Complete 683、Partial 19、NoPlanFound 18。对 702 份 Complete/Partial 方案独立重放与面积核算，均无失败。Partial/NoPlanFound 只表示当前启发式未找到完整方案，订单可行性仍未证明；内置规划器第三阶段仅修整。三策略在不同场景下各有胜负与平局。
- **Case E 的分母与期末库存**：`90.00%` 的分母是 RemnantFirst 实际领用的新板 `500,000 mm²`（`450,000/500,000`）；`45.00%` 的分母是两张新板 `1,000,000 mm²`（`450,000/1,000,000`）。按相同期初库存 `1,000,000 mm²` 计三者都是 45%。RemnantFirst 期末另有未使用完整新板 `500,000 mm²` 和 `47,000 mm²` 废料、可回收余料 0；另两种策略期末有 `547,000 mm²` 可回收余料。90%/45% 不是 50% 的材料成本节约。
- **BestFit 优先级**：`placed_count` 降序 → `scrap_area` 升序 → `util_bps` 降序 → `loss_area` 升序 → `cut_count` 升序 → 优先 `ReusableRemnant` → `stock.id` 升序；这是局部确定性启发式，不保证全局最优。详见限制说明文档。

---

## 5. 工具链要求与安装

- **MoonBit 工具链**：需要 `moonc >= 1.0.0-rc3`。CI 使用固定的 RC3 编译器。
  - Linux / macOS 官方固定版本安装命令：
    ```bash
    curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash -s -- "1.0.0-rc3+59b6157b9"
    ```
  - Windows 官方安装方式见 [MoonBit 官方文档](https://www.moonbitlang.com/download/)。
- **Node.js**：需要 Node.js 22+（支持原生 `WebSocket` 与 `TextDecoder`），本仓及 CI 固定验证版本为 **`Node.js v24.21.0`**。

---

## 6. 独立工程开箱调用示例（可直接复制运行）

### 方式 A：通过 MoonBit 模块依赖引入（`0.1.13`）

在消费模块根目录运行以下命令添加注册表依赖，随后核对 `moon.mod` 中的实际版本。要使用本地维护副本，请采用方式 B。

```sh
moon add aa-11aa/panelsaw@0.1.13
```

固定到 0.1.13 时，`moon.mod` 的声明为：

```
import { "aa-11aa/panelsaw@0.1.13" }
```

在 `moon.pkg` 中导入并运行：

```
import { "aa-11aa/panelsaw" }
pkgtype(kind: "executable")
```

### 方式 B：基于本地源码 / 本地解包归档的独立工作区

如需离线复现，可将 PanelSaw 源码置于 `my_workspace/panelsaw/`，在 `my_workspace/` 中创建 `moon.work` 与消费工程 `consumer/`：

**`my_workspace/moon.work`**
```
members = ["panelsaw", "consumer"]
```

**`my_workspace/consumer/moon.mod`**
```
name = "local/panelsaw_demo"
version = "0.1.0"
import { "aa-11aa/panelsaw@0.1.13" }
```

上例中 `local/panelsaw_demo` 的 `version = "0.1.0"` 是独立消费项目自己的版本号，`aa-11aa/panelsaw@0.1.13` 是本地工作区中的库版本。

**`my_workspace/consumer/moon.pkg`**
```
import { "aa-11aa/panelsaw" }
pkgtype(kind: "executable")
```

**`my_workspace/consumer/main.mbt`**
```moonbit
fn main {
  let board : @panelsaw.Board = { width: 1000, height: 500 }
  let rules = @panelsaw.CutRules::simple(3, 2)
  let parts : Array[@panelsaw.Part] = [
    { id: "P1", width: 400, height: 500, allow_rotate: false },
    { id: "P2", width: 597, height: 500, allow_rotate: false },
  ]
  let (plan, validation) = @panelsaw.plan_and_validate(
    board,
    rules,
    parts,
    VerticalFirst,
  )
  println(
    "valid=\{validation.is_valid} err=\{validation.area_balance_error} cuts=\{plan.stats.cut_count} parts_area=\{plan.stats.parts_area} kerf=\{plan.stats.kerf_loss}",
  )
}
```

### 步骤 2：分别在 JS 与 Wasm 后端运行

```bash
cd my_workspace/consumer
moon run --target js .
moon run --target wasm .
```

### 实际预期输出（双后端完全一致）

```text
valid=true err=0 cuts=1 parts_area=498500 kerf=1500
```

---

## 7. CLI 与 JSON 协议使用

详见 [docs/protocol-v1.md](docs/protocol-v1.md) 与 [docs/cli-and-examples.md](docs/cli-and-examples.md)。以下 Bash 示例每次新建输出目录，保留上一次结果。三阶段订单应交付 3 件，完成 6 刀，面积误差为 0。

```bash
out="$(mktemp -d)" || exit 1
printf '输出目录 %s\n' "$out"
moon run --target js cmd/panelsaw -- --help
moon run --target js cmd/panelsaw -- check --input examples/case_a_3stage_order.json
moon run --target js cmd/panelsaw -- plan --input examples/case_a_3stage_order.json --cut-strategy vertical-first --output "$out/plan_a.json"
moon run --target js cmd/panelsaw -- validate --input examples/case_a_3stage_order.json --plan "$out/plan_a.json"
moon run --target js cmd/panelsaw -- svg --input examples/case_a_3stage_order.json --plan "$out/plan_a.json" --output "$out/case_a.svg"
moon run --target js cmd/panelsaw -- replay --input examples/case_a_3stage_order.json --plan "$out/plan_a.json" --output "$out/case_a_replay.json"
moon run --target js cmd/panelsaw -- batch --input examples/case_b_cross_order.json --output "$out/case_b_ledger.json"
moon run --target js cmd/panelsaw -- batch --input examples/case_b_cross_order.json --plan "$out/case_b_ledger.json"
moon run --target js cmd/panelsaw -- compare --input examples/case_e_cross_batch_compare.json --output "$out/case_e_compare.json"
```

`plan` 可追加 `--compact` 输出无空白 JSON，以降低不可回读的大计划文件字节数；默认输出仍是 pretty JSON。CLI 输入文件（含 `--plan`）和协议 JSON 的 4 MiB 限制不变；输出超过 4 MiB 时会在 stderr 警告，紧凑后仍超过也会警告且不截断内容。详见 [docs/cli-and-examples.md](docs/cli-and-examples.md) 与 [docs/limitations-and-scope.md](docs/limitations-and-scope.md)。

---

## 8. Wasm 浏览器工作台本地构建与预览

改动订单后，旧图仅供对照。页面显示“参数已改，待重算”，重新计算后才能下载。切换模式或样例再返回，可继续编辑当前页面中的草稿。读取新文件期间也会暂停下载，防止拿到上一份订单的方案。详见[浏览器操作说明](docs/web-demo.md)。

```bash
moon build --target wasm --release
node scripts/build_web.mjs
node scripts/serve_web.mjs --port 4173
# 浏览器访问 http://127.0.0.1:4173/
```

### 历史工作台截图

以下五张截图来自较早版本，仅用于说明功能流程。实际界面和 Wasm 构建体积随版本变化。

| 默认工业工作台（Case A 三阶段） | 逐刀切割过程（Step 3 / 6 高亮） |
|---|---|
| ![默认工作台](docs/screenshots/01_workbench_default.png) | ![逐刀切割过程](docs/screenshots/02_step_by_step_replay.png) |

| 跨订单余料流转（Case B `397×500`） | 三策略量化对比（Case E `90% / 45% / 45%`） |
|---|---|
| ![跨订单余料流转](docs/screenshots/03_cross_order_remnant.png) | ![三策略量化对比](docs/screenshots/04_three_strategy_compare.png) |

![不可切割冲突定位（Case D InvalidCutPosition）](docs/screenshots/05_conflict_diagnostics.png)

---

## 9. 完整测试与验证命令

```bash
moon version --all
moon check --target js --deny-warn
moon check --target wasm --deny-warn
moon build --target js
moon build --target wasm
moon build --target wasm --release
moon test --target js
moon test --target wasm
moon fmt --check
moon run --target js cmd/main
moon run --target wasm cmd/main
node scripts/build_web.mjs
node scripts/cli_regression.mjs
node scripts/wasm_cli_parity.mjs
node scripts/browser_regression.mjs
node scripts/browser_import_regression.mjs
node scripts/cli_capacity_regression.mjs
node scripts/stock_provenance_model_regression.mjs
```

---

## 10. 已知限制与算法边界

- **缺档库存**：同一原板的当前可用余料即使父号不同也必须互不重叠。缺失的父板必须有空间经历真实切割。校验通过只表示未发现已检查的矛盾，不能证明缺失的切割历史真实可行。出现 `HistoryCapacityUnresolved` 时请补充父板与领用记录后重试。

- **启发式策略边界**：所有规划策略（`VerticalFirst` / `HorizontalFirst` × `NewStockFirst` / `RemnantFirst` / `BestFit`）均为确定性启发式算法，**不宣称全局最优**；返回 `Partial` 或 `NoPlanFound` 仅说明当前启发式策略在给定约束下未找到完整方案，不能等同于订单在数学上无解。
- **不涉及机床控制**：本项目专注于整数几何排样、分级工艺约束与独立校验，**不包含** CNC 机床控制、G-code 生成或硬件驱动。
- **历史库存验证边界**：对于不包含原始切割树的外部历史余料快照，校验器可验证来源元数据完整性、唯一性、已知父板的全部直接子项历史累计面积、缺中间父时对已知原板的来源/状态/材料/厚度/纹理/尺寸一致性，并按已知原板用受检 Int64 限制当前可用余料面积之和（已消耗中间代不与后代重复累加）；同一缺失父库存的直接子项必须共享原板/材质等快照内可判定元数据。**同一 `origin_board_id` 的所有余料后代必须材料/厚度/纹理一致**，即使直接父不同、直接父缺失或原板快照不存在，也不得绕过；不同后代的尺寸差异不视为来源冲突。**库存编号来源约束**覆盖实际实体和仅存在于历史引用中的缺档编号：每个库存编号只能归属于一个原板，原板编号必须以自身为来源根，`parent_stock_id` 必须与子库存同属一个原板；禁止原板编号同时成为其他原板的后代，也禁止缺档节点的可判定循环或矛盾来源关系。这些仍是必要条件，不能独立证明缺失切割树的历史几何可实现性；历史余料/库存的真实性由输入方负责。自动分配新余料 ID 时，缺失实体的历史 `parent_stock_id`/`origin_board_id` 引用也作为占用名：无冲突保留旧编号，冲突确定性使用可用后缀，不修改历史引用。
- **平台边界**：`cmd/panelsaw` 依赖 Node.js 文件系统适配，仅支持 `--target js`；核心库、`protocol`、`replay`、`render`、`web_bridge` 均支持 JS/Wasm 双后端；网页工作台需通过 HTTP 服务加载 `.wasm`。
- **容量与浏览器边界**：CLI 输入文件、`--plan` 和页面本地导入的原始文件上限为 4 MiB（4,194,304 字节）。协议解析器另行检查字符串长度 `src.length()`，上限为 4,194,304。页面只接受订单文档，不支持 plan 文件导入。`plan` 支持可选的 `--compact` 无空白 JSON；默认输出超过 4 MiB 会警告，紧凑后仍超过也会警告但不截断。浏览器 2000 件 multi-board 导入已实测；5000 件浏览器导入未作为稳定能力承诺。详见 [docs/limitations-and-scope.md](docs/limitations-and-scope.md)。
- **Web/CLI 覆盖**：Web 覆盖内置示例、三类订单导入、单板回放、跨订单余料、三策略 compare、冲突诊断；CLI 另提供 `check/plan/validate/compare/svg/replay/batch`。浏览器不支持 plan 导入，也不提供 CLI 的全部批量导出能力。

---

## 11. 许可证与第三方来源说明

- **许可证**：本项目全部自有源码与文档采用 [MIT License](LICENSE)（Copyright (c) 2026 aa-11aa）。
- **依赖与原创声明**：MoonBit 核心库、协议编解码、回放引擎、静态 SVG 渲染器与 Wasm 桥接层均基于 MoonBit 标准库自主实现，**未复制、移植任何其他参赛或外部项目源码**；参考的公开背景规范包括矩形二维下料（2D Guillotine Cutting Stock Problem）与 JSON RFC 8259。
