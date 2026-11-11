# 增量导出与 Excel 成绩表设计（方案稿）

日期：2026-11-08。**本文是设计稿。** P0（全量导出 + 基础 Excel + 图片引用/CLI，不含增量）已实现，见 [47-导出功能实施记录](47-导出功能实施记录.md)。 承接 [44-本机数据导出与离线AI分析设计](44-本机数据导出与离线AI分析设计.md) 与 [45-图片按需获取与包内CLI设计](45-图片按需获取与包内CLI设计.md)。

回答两个问题：

1. 增量导出怎么设计，值不值得做？
2. 导出包里能不能带一份人类可读的 Excel，把成绩核心数据呈现出来？

## 1. 结论

- **增量导出：做，但定位是"同步到固定电脑目录"的可选模式，不是默认。** 文本数据本身很小，默认仍是全量；增量主要省「图片包」和「每周重复拷贝」的麻烦。实现上必须有**导出账本 + 实体哈希 + 可校验合并**，否则增量包不可信。
- **Excel：每次导出附一份 `.xlsx`。** 一个孩子一个工作簿，多 sheet：总览 / 成绩明细 / 考试汇总 / 考试科目 / 错题本 / 知识点 / 趋势 / 说明。App 内生成"基础版"（无第三方依赖），电脑侧可选生成"增强版"（图表/透视）。
- Excel 与 CSV/JSONL **同源生成**（同一份行模型），避免口径不一致；Excel 给人看，CSV/JSONL 给 AI。

## 2. 增量导出设计

### 2.1 为什么文本默认仍全量

- 文本全量约 200KB，压缩后更小，增量省不了多少。
- AI 分析需要完整基线；增量包必须能合并成完整包才能用。
- 全量包自包含、可覆盖，出错成本最低。

增量真正有价值的地方：

- **图片包**（很多 MB，按需/增量最划算）。
- **每周同步到同一台电脑的固定文件夹**，只传变化部分。
- 用户明确选择"增量模式"时。

### 2.2 实体与主键

| 实体 | 主键 | 增量文件 |
| --- | --- | --- |
| children | childId | `changes/children.jsonl` |
| papers | paperKey | `changes/papers.jsonl` |
| paper_contents | paperKey | `changes/paper_contents.jsonl` |
| questions | questionId | `changes/questions.jsonl` |
| exams | examId | `changes/exams.jsonl` |
| exam_papers | examId + paperKey | `changes/exam_papers.jsonl` |
| wrongbook | questionId | `changes/wrongbook.jsonl` |
| analyses | paperKey | `changes/analyses.jsonl` |
| images | 相对路径 | `changes/media.jsonl`（可选） |

### 2.3 导出账本（Export Ledger）

App 本地保存最近若干次导出记录（建议 20 条）：

```json
{
  "exportId": "5c1e...",
  "type": "full",
  "schemaVersion": "1.0",
  "scope": {"children": ["c1"], "from": null, "to": null},
  "exportedAt": "2026-11-08T15:30:00+08:00",
  "entities": {"papers": {"c1:2e44": "sha256:...", "...": "..."}, "...": {}},
  "media": {"c1/2e44/page-01.jpg": "sha256:..."},
  "finalStateHash": "sha256:..."
}
```

- 实体哈希：把该实体导出字段按固定键序列化为规范 JSON（字段顺序固定、数组稳定排序）后算 sha256。
- `finalStateHash`：所有 `entity + id + hash` 排序后再哈希，用于"合并结果是否与 App 当前状态一致"的校验。

### 2.4 增量包结构

```
xiaoxian-inc-5c1e2a7f-20261115-1530.zip
  manifest.json          # type=incremental、baseExportId、since、scope、counts、finalStateHash、checksums
  changes/
    children.jsonl
    papers.jsonl
    paper_contents.jsonl
    questions.jsonl
    exams.jsonl
    exam_papers.jsonl
    wrongbook.jsonl
    analyses.jsonl
  deletes.jsonl          # [{"entity":"exams","id":"...","hash":"..."}]
  README-AI.md           # 说明这是增量包，需要 base 包合并
  tools/xiaoxian-export/merge.py
```

manifest 关键字段：

```json
{
  "type": "incremental",
  "baseExportId": "5c1e...",
  "since": "2026-11-08T15:30:00+08:00",
  "schemaVersion": "1.0",
  "counts": {"upsert": 12, "delete": 1},
  "finalStateHash": "sha256:...",
  "checksums": {"changes/papers.jsonl": "sha256:..."}
}
```

### 2.5 变更计算

1. App 读当前状态 → 按实体算哈希。
2. 与账本中最近一次同范围导出的 `entities` 比较：
   - 当前有、账本无或哈希不同 → **upsert**；
   - 账本有、当前无 → **delete**；
   - 哈希相同 → 跳过。
3. 无账本（换机、重装、清空）→ **只能全量**，App 明确提示"增量基准丢失，请先做一次全量"。
4. 变更数为 0 → 提示"自上次导出后没有变化"，不生成空包。

### 2.6 合并与校验（电脑侧）

包内提供 `tools/xiaoxian-export/merge.py`（Python 3 标准库）：

```bash
# 合并到新目录
python3 tools/xiaoxian-export/merge.py --base ~/小闲导出/latest --increment xxx.zip --out ~/小闲导出/merged
# 原地更新 base，并校验最终状态哈希
python3 tools/xiaoxian-export/merge.py --base ~/小闲导出/latest --increment xxx.zip --in-place --verify
```

规则：

- 按 `changes/*.jsonl` upsert（按主键覆盖），再处理 `deletes.jsonl`；
- 合并后重算 `finalStateHash`，与 `manifest.finalStateHash` 比对，不一致则失败并保留原目录；
- 校验 `baseExportId` 与 base 目录 `manifest.exportId` 一致；链式增量要求 `baseExportId` 是上一次的 exportId；
- 链太长（如连续 10 个未合并增量）或链断裂 → 提示重新全量；
- 合并是幂等的：同一增量重复合并结果不变。

### 2.7 图片增量

- 以 `paperKey + 相对路径 + sha256` 为单位；只打包新增/变化的页图。
- 来源两种：App 内已保存的图片；或 CLI 按引用现取的图片（写入 `media/fetched.jsonl`）。
- 增量包内图片路径与全量包完全一致，合并时按文件覆盖。

### 2.8 与导出范围的关系

| 场景 | 建议 |
| --- | --- |
| 全量文本、同一孩子、固定电脑 | 可增量（默认建议仍全量，增量作为开关） |
| 场景切片（单场考试/单科） | **不做增量**，每次完整切片（本身只有几 KB） |
| 图片包 | 增量优先 |
| 多孩子 | 每个孩子一条增量链，互不混用 |

### 2.9 导出历史

App「我的 → 导出记录」：时间、类型（全量/增量）、范围、大小、`exportId`、`baseExportId`、结果（成功/失败/校验和）。支持"再导出一次""清理记录"；删除记录不影响已导出的文件。

## 3. Excel 成绩表设计

### 3.1 使用场景

- 家长自己翻看、打印、发给家人或老师（注意隐私）。
- 老师/家教快速了解各科情况。
- Excel/WPS/Numbers 都能打开；ChatGPT/Claude 代码解释器、pandas 也能读。
- AI 分析仍以 CSV/JSONL 为准，Excel 是"人读层"。

### 3.2 工作簿结构（一个孩子一个文件）

文件名：`小闲成绩-<孩子别名>-<YYYYMMDD>.xlsx`，放在导出包 `xlsx/` 目录。

| Sheet | 内容 | 主要列 |
| --- | --- | --- |
| **总览** | 一眼看懂 | 孩子、导出范围/时间、最近考试摘要（各科：分数/赋分/满分/班排/校排）、错题统计（总数/待回看/已回看）、数据说明入口 |
| **成绩明细** | 每卷一行 | 日期、所属考试、科目、试卷名称、原始分、赋分、满分、班级排名、年级排名、班级均分、年级均分、错题数、是否计入总分、计分口径、备注 |
| **考试汇总** | 每场一行 | 考试名称、时间、科目数、计入总分、手动总分、手填班排、手填校排、标签、笔记 |
| **考试科目** | 场次×卷 | 考试名称、科目、试卷、分数、计入总分、口径、采用的分数 |
| **错题本** | 每错题一行 | 日期、科目、题号、得分、满分、失分、知识点、回看状态、笔记、来源试卷 |
| **知识点**（可选） | 每个知识点一行 | 知识点、出现次数、总失分、平均得分率（学校分析有则填）、最近出现时间 |
| **趋势**（可选） | 科目时间序列 | 科目、日期、原始分、赋分、班排、校排（便于插折线图） |
| **说明** | 字段字典 | 口径说明（原始分/赋分、班排/校排）、已知限制（排名分母未知、非官方总分、只有最新快照）、导出范围 |

### 3.3 格式规范

- 首行冻结 + 自动筛选；列宽按内容自适应；数字右对齐。
- 分数保留 1 位小数（如 105.5），排名整数，空值留空（不写 0）。
- 条件格式：
  - 排名列：数值越小越好，用绿→红渐变色阶（或不加色，避免误读）；
  - 失分列 > 0 标红；回看状态用浅色标签。
- 表头：品牌墨绿底白字、加粗；斑马纹行；边框用浅灰。
- 打印：横向、缩放到一页宽、表头重复。
- 单元格备注（comment）放字段解释，避免 sheet 太宽。

### 3.4 生成方式（实现建议）

| 方案 | 说明 | 优点 | 缺点 |
| --- | --- | --- | --- |
| A. App 内置最小 XLSX 写入器 | XLSX 本质是 ZIP + XML；实现 sharedStrings/styles/sheet/worksheet 即可 | 无第三方依赖、导出即可用 | 不支持图表/透视；工作量约 300–500 行 |
| B. 电脑侧 CLI 生成 | 包内 `tools/xiaoxian-report/report.py`（标准库手写 XML 或用户自装 openpyxl） | 可做图表、透视、复杂格式 | 需要跑命令 |
| C. 模板 + 填充 | 随包给 `report-template.xlsx` | 样式可控 | 仍需要脚本 |

建议：**A 生成基础版**（默认在包里），**B 作为增强版可选**（电脑上跑，生成带图表的 `*-enhanced.xlsx`）。

### 3.5 与 CSV/JSONL 的关系

- 三者由同一份行模型生成：`PaperRow`、`ExamRow`、`QuestionRow`、`WrongbookRow`、`KnowledgeRow`。
- 列名、口径、空值规则共用；Excel 只多"格式与样式"，不重算数据。
- 这样 AI 用 CSV 得到的结论和家长在 Excel 看到的一致，不会出现两套口径。

### 3.6 多孩子与切片

- 每个孩子一个工作簿，文件名用别名（匿名导出时用"孩子A"）。
- 场景切片时，Excel 只包含该范围，并在 `总览`/`说明` 标明范围与时间。
- 多孩子全量导出：`xlsx/` 下多个文件；不合并到一个工作簿（列结构不同，且隐私隔离更清晰）。

## 4. 导出包结构（整合后）

```
xiaoxian-all-20261108-1530.zip
  manifest.json
  README-AI.md
  00-index.md / 01-summary.md / 02-exams/... / 03-subjects/...
  data/*.jsonl
  data/tables/*.csv
  data/xiaoxian.sqlite            # 可选
  media/refs.jsonl + media/README.md
  xlsx/小闲成绩-孩子A-2026-11-08.xlsx
  tools/xiaoxian-media/           # 按需取图 CLI
  tools/xiaoxian-export/merge.py  # 增量合并校验
  tools/xiaoxian-report/          # 可选：增强 Excel / 图表
```

增量包只含 `manifest.json / changes/*.jsonl / deletes.jsonl / README-AI.md`，不含 Excel（Excel 只在全量包或用户显式要求时生成；增量合并后可选择在电脑侧重生成）。

## 5. 实施阶段

| 阶段 | 内容 | 说明 |
| --- | --- | --- |
| P0 | 全量文本包 + 基础 Excel + 记录导出账本 | 账本是增量的前提，先落数据 |
| P1 | 增量文本包 + `merge.py` 校验 + 导出历史 | 面向"同步到固定电脑" |
| P2 | 图片增量、增强 Excel（图表/趋势）、场景切片增量 | 按需 |

## 6. 风险与限制

- **账本丢失**（换机/重装/清理）→ 只能全量，App 需明确提示。
- **修订只保留最新**：增量能表达"最新状态变化"，表达不了历史版本链；分析历史变化仍以全量快照为准。
- **Excel 手写 XLSX 的兼容性**：需要分别在 Excel/WPS/Numbers 验证；样式保持简单，避免高级特性。
- **多孩子/多范围**的增量链要隔离，避免把 A 孩子的增量合并到 B 孩子的基准。
- **隐私**：Excel 是明文，发送前提示；匿名导出用别名，不含学校/姓名。

## 7. 待确认

1. Excel 至少需要哪些 sheet？是否需要「趋势」图表和「知识点」页？
2. 增量是作为"同步模式"开关，还是每次导出时让用户选全量/增量？
3. 合并由电脑侧 `merge.py` 做，还是 App 内直接生成合并后的完整包（App 需要保存上次完整数据，成本更高）？
4. 图片增量是否需要（还是继续走"引用 + CLI 取图"）？
5. 多孩子导出：一个工作簿还是每孩子一个文件？（建议后者）
