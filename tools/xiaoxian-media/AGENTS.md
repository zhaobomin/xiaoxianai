# AGENTS.md —— 给 AI Agent 的取图调用约定

本文件面向在本机帮助家长处理「小闲」导出包的 AI Agent（Claude Code / Codex / 其它本地 Agent）。
**必须**通过包内 CLI `tools/xiaoxian-media/xiaoxian-media` 取图，并遵守下面的约定。

## 1. 什么时候需要取图

需要图：

- 用户问“这道题长什么样 / 原卷那一页写了什么 / 老师批注写了什么 / 手写答案是什么”；
- 需要 OCR、手写识别、几何图形/图像题理解，而文本数据（`data/*.jsonl`、`*.md`）不足以回答；
- 用户明确要求查看某一页原卷或某一题的题干/作答/解析图。

不需要图：

- 只问分数、排名、错题列表、知识点统计、考试归属等——这些在 `data/`、`01-summary.md`、
  `02-exams/`、`03-subjects/` 里，**离线可读，不要取图**；
- 用户只是要文件清单/包结构。

## 2. 铁律（不可违反）

1. **只通过本 CLI 取图。** 不要自己拼学校接口 URL、不要用 curl/requests 调 `/parentmobile/*`、
   不要从 App 或网页端抄 token。
2. **不要读取、复制或输出 `~/.xiaoxian/session.json` 的内容。** 登录由用户本人完成
   （需要输入密码与图形验证码），Agent 不应代为登录；不要使用 `login --password`。
3. **签名 URL 是短时凭证。** 不要打印、记录、缓存、转存、写进任何文件或对话；CLI 的 `--json`
   已经刻意不包含 URL，直接使用其返回的本地 `path` 即可。
4. **不要外传图片。** 原卷/手写图可能含孩子姓名、学号、笔迹。只在本机分析；除非用户明确要求，
   不要上传到任何云端服务（包括多模态 API、聊天工具、图床）。
5. **不要修改导出包的数据文件**（`data/`、`media/refs.jsonl`、`manifest.json`）。CLI 只会写
   `media/images/`、`media/fetched.jsonl`、`media/failed.jsonl`，这是唯一允许的写入区域。
6. **失败最多重试 2 次**（即最多执行 3 次同一命令）。仍然失败就把 `error.code` / `message`
   原样交给用户，不要换方式绕接口。
7. **不要并发跑多个 fetch。** CLI 内部已经是并发 ≤2、请求间隔 ≥300ms；同时跑多个 CLI
   会破坏限速。批量需求拆成多次串行命令。

## 3. 标准工作流

在导出包根目录（含 `manifest.json`、`media/refs.jsonl`）执行：

```bash
CLI=./tools/xiaoxian-media/xiaoxian-media

# 1) 先看缺哪些图（离线；不需要登录）
$CLI list --bundle . --missing --json

# 2) 大批量先 dry-run，确认范围和目标路径（离线；不写文件）
$CLI fetch --bundle . --paper <paperKey> --pages 1-3 --dry-run --json

# 3) 正式取图（需要用户已 login；输出机器可读结果）
$CLI fetch --bundle . --ref <refId> --json
$CLI fetch --bundle . --paper <paperKey> --pages 1-3 --json

# 4) 取完再确认状态
$CLI list --bundle . --missing --json
```

- `--json` 输出里的 `files[].path` 是**相对导出包根目录**的路径，用它去读图片。
- 需要多张时优先按 `--paper` 批量（同一卷只调用一次 `checkfull`）；单题用 `--ref`。
- 单次最多 50 页 / 200 张；超出时 CLI 返回退出码 2 并提示分批，按提示拆成多次串行执行。

### 常用 refId 形态

```
paper:<childId>:<answerUID>:p<page>                 # 整卷页图
question:<childId>:<answerUID>:<题号>:stem          # 题干图
question:<childId>:<answerUID>:<题号>:answer        # 学生作答图
question:<childId>:<answerUID>:<题号>:solution      # 解析图
```

不确定 refId 时，用 `list --json` 的结果，不要猜。

## 4. 退出码与处理策略

| 退出码 | 含义 | Agent 应该做的 |
| --- | --- | --- |
| `0` | 成功/全部已取 | 使用 `files[].path` |
| `2` | 参数/引用错误、请求与账号不匹配、超过批量上限 | **不要重试**（重试不会变好）；修正参数或重新导出；引用问题先 `doctor`，不要改 `refs.jsonl` |
| `3` | 需要登录 / 登录失效 | **停止**，请用户本人在终端运行 `login --username <账号>`，不要代登录 |
| `4` | 接口不可用（网络/上游） | 最多重试 2 次（可先 `doctor --bundle . --offline` 确认本地数据完好）；仍失败就告知用户稍后再试 |
| `5` | 部分失败 | 读 `media/failed.jsonl`，重跑同一命令补取；仍失败则报告失败 refId 与 code |

`--json` 失败示例：

```json
{"ok":false,"error":{"code":"AUTH_REQUIRED","message":"本机还没有可用的登录会话。"}}
```

拿到 `AUTH_REQUIRED` / `AUTH_EXPIRED` 后，**不要尝试任何登录 API**，把命令交给用户即可。

### 关于 `REQUEST_UNKNOWN_STUDENT`（退出码 2）

学校返回"学生成绩数据不存在"时出现，通常是**引用的 `answerUID` 不是当前账号的孩子**，或这张卷已从学校列表删除。
**这属于参数问题，不是接口故障**：不要重试、不要换时间段试，直接把 `refId` 与建议（重新导出该卷）交给用户。

### 关于 `unavailable` 引用

`refs.jsonl` 里带 `"unavailable": true` 的引用表示**导出时学校列表里已经没有这张卷**（例如重复发布的旧版本）。
`list` 会把它标为 `unavailable`，`fetch` 会跳过并在 `counts.unavailable` 里计数，**不会发请求**。这类引用不要追问、不要重试。

## 5. 取到图片之后

1. 用返回的 `files[].path`（相对包根）读取本机图片，交给本机多模态模型（如本地 Ollama vision）
   或用户指定的分析流程。
2. 回答里引用图片时用 **refId + 本地相对路径**，便于追溯；例如
   `question:c1:2e44:2.3:stem -> media/images/c1/2e44/q/2.3-stem.jpg`。
3. 不要贴出任何 `http(s)://…` 形式的学校图片地址（CLI 也不会给）。
4. 分析结论如需写回，写进新的报告文件或 `wrongbook` 文本字段，**不要改动图片与 refs**。
5. 结束时提醒用户：图片含未成年人手写信息，请勿外传；可按需删除 `media/images/`。

## 6. 校验与排障

```bash
$CLI doctor --bundle .              # 完整自检（会联网检查接口与会话）
$CLI doctor --bundle . --offline    # 只查本地包/引用，不联网
$CLI doctor --bundle . --json       # 机器可读，含每条 check 的 OK/WARN/FAIL/SKIP
```

- `doctor` 有网络问题会给出 `SKIP`，不要因此判断导出包损坏。
- `fetched.jsonl` 是取图权威记录（refId/path/sha256/bytes/fetchedAt）；`stale`/文件缺失时
  重跑 fetch 即可补取（默认会跳过 sha256 一致的，必要时用户确认后再用 `--force`）。
- 不要绕过 CLI 直接读 `~/.xiaoxian/`，也不要修改 `media/fetched.jsonl` 伪造“已取”。

## 7. 批量任务示例（Agent 内部循环）

```text
refs = list --bundle . --missing --json 的结果
按 paperKey 分组，每卷一组
for 每卷:
    if 页数 > 50: 用 --pages 1-50 再 51-…（每次串行）
    fetch --bundle . --paper <paperKey> --pages <chunk> --json
    检查退出码：0 继续；3 停止并请用户登录；4 最多再试 2 次；5 记录 failed 后继续
最后 list --bundle . --missing --json 汇报剩余数量
```

全程串行，不要并行启动多个 CLI 进程。