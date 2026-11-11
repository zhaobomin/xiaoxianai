# 图片按需获取与导出包内 CLI 设计（方案稿）

日期：2026-11-08。**本文只做设计，不改代码。** 承接 [44-本机数据导出与离线AI分析设计](44-本机数据导出与离线AI分析设计.md)，回答两个问题：

1. 图片不导出、只导出「图片链接」，交给 AI 按需取，是否可行？
2. 在导出包里集成 CLI，需要图片时由 CLI 登录学校账号拉取，怎么设计？

## 1. 结论

**可行，但导出的不能是学校签名图片链接，而应是「稳定引用 + 包内 CLI 现取」。**

- 学校返回的图片地址是**阿里云 OSS 预签名 URL**（含 `OSSAccessKeyId / Expires / Signature`），实测 `Expires` 距抓取约 **10 小时**，过期即失效；且按仓库既有合规口径（docs/04、docs/05）这类链接**不落盘、不转存、不二次分发**。
- 把签名 URL 写进导出包 = 短时有效 + 泄露下载凭证 + 违反现有约定，**不作为方案**。
- 稳定的是**业务标识**：`answer_uid`、页码、题号。导出这些引用，CLI 用家长自己的账号登录，按需调用学校接口换新签名再下载，等价于 App 现在的行为，且链接不落包、不带凭据。

## 2. 四种取图模式对比

| 模式 | 包内内容 | 取图方式 | 离线 | 体积 | 安全 | 推荐 |
| --- | --- | --- | --- | --- | --- | --- |
| A **引用 + CLI 登录取图** | `media/refs.jsonl`（answerUID/页码/题号）+ CLI | CLI 登录学校账号 → 换签名 → 下载 | 文本分析离线，取图需联网 | 引用几 KB | 高（无签名、无凭据入包） | ✅ 主方案 |
| B 直接导出 OSS 签名链接 | `media/urls.jsonl` | AI 直接 HTTP 下载 | 否 | 几 KB | 低（过期 10h、泄露签名） | ❌ 不采用 |
| C 缩略图随包 + CLI 取全图 | 长边 256–480 的缩略图 + 引用 | 缩略图看结构，全图按需取 | 部分 | 缩略图约 20–60KB/页，1000 页约 20–60MB | 中（缩略图仍含手写身份） | 可选 |
| D 手机局域网取图 | 引用 + 手机 App 开局域网服务 | CLI/浏览器从手机拉已下载图片 | 局域网内可 | 取决于手机已有图 | 高（不出局域网、不登录学校） | 可选（需 App 端功能） |

## 3. 导出包变更（在 docs/44 的 bundle 上追加）

```
xiaoxian-export-.../
  media/
    refs.jsonl          # 每条引用：要什么图、从哪个业务对象取
    README.md           # 取图说明、CLI 用法、隐私提醒
  tools/
    xiaoxian-media/     # 包内 CLI（Python 3 标准库，无第三方依赖）
      xiaoxian-media
      README.md
      AGENTS.md         # 给 AI Agent 的调用约定
  manifest.json         # media 段：mode=references、expectedCount、byPaper 计数
```

`refs.jsonl` 示例（**不含任何 URL / token**）：

```json
{"refId":"paper:c1:2e44:p1","kind":"paper_page","paperKey":"c1:2e44","childId":"c1","answerUID":"2e44...","page":1,"expected":"image/jpeg","source":{"api":"/parentmobile/checkfull","params":{"answer_uid":"2e44..."}}}
{"refId":"question:c1:2e44:2.3:stem","kind":"question_stem","paperKey":"c1:2e44","questionNumber":"2.3","expected":"image/jpeg","source":{"api":"/parentmobile/wrongdetails","params":{"answer_uid":"2e44...","question_number":"2.3"}}}
{"refId":"question:c1:2e44:2.3:answer","kind":"question_answer","paperKey":"c1:2e44","questionNumber":"2.3","expected":"image/jpeg","source":{"api":"/parentmobile/wrongdetails","params":{"answer_uid":"2e44...","question_number":"2.3"}}}
```

约定：

- `kind`：`paper_page` / `question_stem` / `question_answer` / `question_solution`。
- `paperKey` 与 `answerUID` 二选一必填（paperKey 内已含 childID + answerUID）。
- `source.api` 只是端点名 + 业务参数，**不是可下载地址**；CLI 需要时再换签名。
- 下载后文件路径与「全量图片包」完全一致（`images/<child>/<paper>/page-01.jpg`、`q/<number>-stem.jpg`…），因此"引用包 + 按需取图"可以无缝升级为"完整离线包"。
- `manifest.media.expectedCount` 与 `byPaper` 让 AI 知道某卷理论上应有多少页/图；取图后 CLI 可回写 `media/fetched.jsonl`（sha256/大小/时间），便于校验与增量。

## 4. 包内 CLI 设计（`xiaoxian-media`）

### 4.1 定位

- 随包分发、**只依赖 Python 3.9+ 标准库**（和仓库 `cli/xx` 一致，Mac/Linux 直接跑）。
- 只做三件事：**登录 → 按引用取图 → 打印机器可读结果**；不做分析、不上传、不删除用户数据。
- 人类与 AI 都能用：`--json` 结构化输出，默认人类可读。

### 4.2 命令

```bash
# 登录（图形验证码人工过；会话存 ~/.xiaoxian/session.json，权限 600）
./tools/xiaoxian-media/xiaoxian-media login --username 手机号

# 也可以复用已有 token（不登录）
./tools/xiaoxian-media/xiaoxian-media --token-file ~/token.txt whoami

# 查看导出包里有哪图片可/已取
./tools/xiaoxian-media/xiaoxian-media list --bundle .
./tools/xiaoxian-media/xiaoxian-media list --bundle . --paper c1:2e44 --missing --json

# 取图：整卷页图
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --paper c1:2e44 --pages all --out media/ --json
# 取图：某一题的题干/作答/解析
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --ref question:c1:2e44:2.3:stem --json
# 取图：一场考试全部卷（批量，限速）
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --exam <examId> --json

# 自检：登录态、接口可用性、包引用完整性
./tools/xiaoxian-media/xiaoxian-media doctor --bundle .

# 退出/清理
./tools/xiaoxian-media/xiaoxian-media logout
./tools/xiaoxian-media/xiaoxian-media cache --clear
```

`fetch --json` 输出示例（**只给本地路径，不给签名 URL**）：

```json
{"ok": true, "fetched": 3, "skipped": 0, "failed": 0,
 "files": [
   {"refId":"paper:c1:2e44:p1","path":"media/images/c1/2e44/page-01.jpg","bytes":98304,"sha256":"...","contentType":"image/jpeg"},
   {"refId":"question:c1:2e44:2.3:stem","path":"media/images/c1/2e44/q/2.3-stem.jpg","bytes":42111,"sha256":"...","contentType":"image/jpeg"}
 ]}
```

失败示例：`{"ok":false,"error":{"code":"AUTH_REQUIRED","message":"需要登录学校账号"},"failed":[{"refId":"...","code":"EXPIRED_URL"}]}`

### 4.3 关键行为

- **登录与会话**：账号密码仅用于当次登录，不落盘；验证码图片保存临时文件并打开浏览器/预览，人工输入；成功后只保存 access/refresh token（0600），支持自动刷新；过期后提示重新登录（需人工过验证码）。
- **取图链路**：按 `source.api` 调学校接口 → 拿到短期签名 URL → 立即下载到临时文件 → 校验 Content-Type/大小/可解码 → 写入目标路径（原子替换）→ 记录 sha256。签名 URL **不落盘、不进日志、不进 `--json` 输出**。
- **缓存**：默认 `~/.xiaoxian/media-cache` 按 sha256 去重；同一 ref 已存在且校验通过则跳过（`--force` 重取）；`cache --clear` 清理。
- **限速**：默认每个请求间隔 ≥300ms、并发 ≤2；单次 `fetch` 最多取 50 页/200 张题图，超出需分批（保护学校接口，也避免误批量抓取）。
- **可恢复**：失败列表写入 `media/failed.jsonl`，重跑只补失败项；`--retry` 读取该文件。
- **环境变量**：`XX_USERNAME` / `XX_TOKEN` / `XX_TOKEN_FILE` / `XX_BASE_URL`（默认 `https://api2.xiaoxianai.cn` / `XX_NO_OPEN`（不自动打开验证码图）。
- **退出码**：0 成功；2 参数错误；3 需登录/登录失效；4 接口不可用；5 部分失败（有 `failed` 列表）。

### 4.4 与现有 `cli/xx` 的关系

- 复用同一套登录协议与 `cli/.state/session.json` 格式（或在包内独立实现，两者二选一）。
- `xiaoxian-media` 只新增「取图」能力；成绩导出仍由 `cli/xx` 或导出包负责，避免重复。
- 包内 CLI 可以调用 `xx` 的登录产物（`--token-file`），不必重复登录。

## 5. AI 协作设计

### 5.1 给 AI 的调用约定（包内 `AGENTS.md` / `SKILL.md`）

写明：

- 什么时候需要取图（题目有图、需要 OCR/手写识别/原卷阅读时）。
- 只能通过 `tools/xiaoxian-media/xiaoxian-media fetch --json` 取图，**不要**自己拼学校接口、不要缓存签名 URL。
- 取图前先看 `media/refs.jsonl` 与 `manifest.media`，避免取不存在的东西。
- 取图是**在线操作**；文本分析可离线。失败时把 `error.code` 返回给用户，不要重试超过 2 次。
- 图片可能含孩子手写姓名/学号：只在本机分析，不主动上传到云端；用户明确要求时才导出图片。

### 5.2 AI 侧工作流

1. 读 `README-AI.md` / `00-index.md` 了解数据。
2. 需要图 → 跑 `list --missing --json` 看缺哪些。
3. 跑 `fetch --ref ... --json`（或由用户手动跑同一命令）。
4. 拿到本地路径后，交给**多模态模型**（本地 Ollama vision、LM Studio、Claude/ChatGPT 上传）分析。
5. 之后的分析结果与图片引用（refId）一起回写答案，便于追溯。

### 5.3 可选：MCP 服务模式（P2）

`xiaoxian-media mcp` 以 MCP stdio server 暴露两个工具：`media_list(refs)`、`media_fetch(refIds)`。适合 Claude Code / Codex 等支持 MCP 的 Agent，避免让模型直接执行 shell。默认关闭，需显式 `--allow-mcp`。

### 5.4 云 AI 的边界

ChatGPT/Claude 网页版不能执行 CLI。此时的流程是：**用户在本机跑 CLI 取图 → 再把图片上传给云 AI**。CLI 的 `--json` 和生成的目录结构就是为这个"人工搬运"服务的；包内 `README` 会写清楚这一步。

## 6. 安全、隐私与合规

- **凭据**：不写入导出包；只在 `~/.xiaoxian/`（0600）；`logout` 删除；支持 `--token-file` 由用户自行管理。
- **签名 URL**：只存在于内存与请求中；不落盘、不打印、不进 JSON、不写日志（与 docs/04、docs/05 的既有约束一致）。
- **未成年人图片**：手写原卷可能含姓名/学号，无法自动脱敏；CLI 每次取图打印隐私提醒；默认只存本机；不自动上传。
- **速率与范围**：只允许取当前登录账号自己孩子的数据；限速与单次上限防止误批量抓取；不接受"取别人孩子/同年级"参数（与仓库既有边界一致）。
- **可审计**：`media/fetched.jsonl` 记录 refId、时间、sha256、大小；便于用户核对"哪些图被取过"。
- **删除**：`cache --clear`、`logout`、删除 bundle 即清理；不写系统其它位置。

## 7. 限制与风险

| 风险 | 说明 | 缓解 |
| --- | --- | --- |
| 验证码人工 | 登录必须人工过图形验证码 | 会话复用 + refresh token；过期才重新登录 |
| 接口变更 | 学校接口随时可能变化 | CLI 版本随包固定；`doctor` 先自检；错误码明确 |
| 离线不可取图 | 取图必须联网 | 文本分析离线；需要全离线时改用"图片包/手机局域网"模式（C/D） |
| AI 不能执行命令 | 云 AI 网页版无 shell | 用户本机跑 CLI 后上传图片；或本地 Agent（Claude Code/Codex） |
| 签名链接泄露风险 | 若误导出 URL | 设计上根本不导出 URL，只导出业务引用 |
| 图片体积 | 全量图片上百 MB | 按 ref 按需取；可只取当前考试/当前题 |

## 8. 实施阶段

| 阶段 | 内容 | 工作量 |
| --- | --- | --- |
| P0 | 导出包增加 `media/refs.jsonl` + `manifest.media`；CLI `login/list/fetch --json`（页图 + 题图）；输出结构定稿 | 2–3 天 |
| P1 | 缓存/限速/失败重试/`doctor`；包内 `AGENTS.md`/`README`；`media/fetched.jsonl` 校验 | 1–2 天 |
| P2 | 缩略图随包（模式 C）、手机局域网取图（模式 D）、MCP 模式 | 各 1–3 天 |

建议先做 **A 模式 P0/P1**：包小、无凭据、AI 已有引用可查；全量离线需求再用 C/D 补。

## 9. 待确认问题

1. 取图 CLI 你希望跑在 Mac 还是 Windows（决定验证码打开方式与路径约定）？
2. 是否接受"必须登录一次学校账号"（验证码人工过）？还是希望完全复用现有 `cli/xx` 的会话？
3. 需要取到什么粒度：只要整卷页图，还是也要题干/作答/解析拆图？
4. 全离线场景是否要保留（决定是否做缩略图随包或手机局域网模式）？
5. 是否需要在包内提供 MCP/Skill 形态给 Claude Code/Codex 这类 Agent？
