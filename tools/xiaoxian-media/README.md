# xiaoxian-media —— 导出包内按需取图 CLI

「小闲」导出包默认**不包含**原卷/题目图片，只导出稳定引用（`media/refs.jsonl`）。
这个 CLI 用家长自己的学校账号登录，在需要时把图片取到本机：

```
导出包/
  manifest.json
  media/
    refs.jsonl       # 图片引用（answerUID / 页码 / 题号，不含任何 URL）
    README.md        # 本包自带的取图说明
    fetched.jsonl    # 取图后生成：refId / path / sha256 / bytes / fetchedAt
    failed.jsonl     # 失败时生成：refId / code / message / at
    images/          # 取到的图片（与「完整图片包」目录结构一致）
  01-summary.md …    # 文本数据，仍然可以完全离线使用
  tools/xiaoxian-media/
    xiaoxian-media   # 本脚本
    README.md        # 你正在读的文件
    AGENTS.md        # 给 AI Agent 的调用约定
```

- **只用 Python 3.9+ 标准库**，零第三方依赖，不需要 `pip install`。
- 登录由家长本人完成（密码 + 图形验证码），凭据只保存在本机 `~/.xiaoxian/session.json`（权限 600）。
- 学校返回的图片地址是**短期签名 URL**，CLI 每次现取现用：不落盘、不打印、不写日志、不进 `--json` 输出。
- 图片只保存到导出包目录，CLI 不上传任何地方。

---

## 1. 要求与安装

| 项目 | 要求 |
| --- | --- |
| Python | 3.9 或更高（macOS 自带 / Windows 从 python.org 安装均可） |
| 系统 | macOS、Linux、Windows |
| 网络 | 取图时需要；文本分析不需要 |

导出包里自带 `tools/xiaoxian-media/xiaoxian-media`，在导出包根目录执行：

```bash
chmod +x tools/xiaoxian-media/xiaoxian-media     # macOS/Linux 首次可能需要
./tools/xiaoxian-media/xiaoxian-media --help
```

Windows（PowerShell）：

```powershell
py -3 tools\xiaoxian-media\xiaoxian-media --help
```

如果系统里只有 `python3` 命令，把上面的 `./tools/...` 换成
`python3 tools/xiaoxian-media/xiaoxian-media ...` 即可。

---

## 2. 快速开始

在**导出包根目录**依次执行：

```bash
# 1) 登录（会打开验证码图片，人工输入验证码；密码不落盘）
./tools/xiaoxian-media/xiaoxian-media login --username 13800138000

# 2) 看看这个包有哪些图、缺哪些（完全离线）
./tools/xiaoxian-media/xiaoxian-media list --bundle . --missing

# 3) 取一整卷的页图（先 dry-run 看计划，再正式取）
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --paper c1:2e44 --pages 1-3 --dry-run
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --paper c1:2e44 --pages 1-3 --json

# 4) 取某一题的题干 / 作答 / 解析图
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --ref question:c1:2e44:2.3:stem --json
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --ref question:c1:2e44:2.3:answer --json
./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --ref question:c1:2e44:2.3:solution --json

# 5) 自检（包、引用、会话、接口可达性）
./tools/xiaoxian-media/xiaoxian-media doctor --bundle .
```

取到的图片路径：

```
media/images/<childId>/<answerUID>/page-01.jpg      # 整卷页图（页码两位，如 page-02.jpg）
media/images/<childId>/<answerUID>/q/<题号>-stem.jpg
media/images/<childId>/<answerUID>/q/<题号>-answer.jpg
media/images/<childId>/<answerUID>/q/<题号>-solution.jpg
```

> 题号是引用里的原样文件名（如 `2.3`）。若一张题图由多个资源组成，额外文件会命名成
> `2.3-stem-2.jpg`、`2.3-stem-3.jpg`…；若学校实际返回 PNG，扩展名按真实图片格式写 `.png`
> （`--dry-run` 计划里显示的是引用声明的期望扩展名）。

---

## 3. 命令详解

### 3.1 login

```bash
./tools/xiaoxian-media/xiaoxian-media login --username <学校账号>
```

- 密码：交互式输入（`getpass`），只在当次登录请求里使用，**不落盘、不打印**。
- 验证码：CLI 先把验证码图片存到 `~/.xiaoxian/captcha.png` 并尝试用系统看图程序打开
  （macOS `open`、Linux `xdg-open`、Windows 默认程序）。
  `XX_NO_OPEN=1` 时只打印图片路径，由用户手动打开。
- 成功后把 access/refresh token 存到 `~/.xiaoxian/session.json`（目录 700、文件 600）。
- 会话过期时 CLI 会自动尝试续期（refresh token）；续期失败会明确提示重新 `login`。

参数：

| 参数 | 说明 |
| --- | --- |
| `--username` | 学校账号；省略则交互式询问，也可用 `XX_USERNAME` |
| `--password` | **不推荐**。仅用于自动化场景；一般省略，避免密码出现在命令历史里 |
| `--json` | 输出机器可读结果（不含 token） |

### 3.2 logout / whoami

```bash
./tools/xiaoxian-media/xiaoxian-media logout          # 删除本机会话与验证码临时图；不动导出包
./tools/xiaoxian-media/xiaoxian-media whoami          # 查看登录账号与绑定的孩子
./tools/xiaoxian-media/xiaoxian-media whoami --json
```

### 3.3 list

```bash
./tools/xiaoxian-media/xiaoxian-media list --bundle . [--missing] [--paper KEY] [--ref ID] [--json]
```

- 读取 `media/refs.jsonl`，对照 `media/fetched.jsonl` 与磁盘文件，标出每条引用的状态：
  `fetched`（已取且 sha256 一致）、`missing`（未取）、`stale`（有记录但文件缺失/校验不一致）、
  `invalid`（引用本身有问题）。
- 完全离线，不需要登录。
- `--missing` 只列还没取到的条目；`--paper` / `--ref` 可过滤。

### 3.4 fetch

```bash
./tools/xiaoxian-media/xiaoxian-media fetch --bundle DIR
    [--ref ID]... [--paper KEY]...
    [--pages all|1-3|1,3,5]
    [--out DIR] [--json] [--dry-run] [--force]
```

| 参数 | 说明 |
| --- | --- |
| `--bundle DIR` | 导出包目录（解压后的目录，不是 zip） |
| `--ref ID` | 精确取某个引用，可多次给；优先级高于 `--paper` |
| `--paper KEY` | 取某卷（`paperKey`，也接受 `answerUID`）的全部页图与题图，可多次给 |
| `--pages` | 只过滤整卷页图：`all` / `1-3` / `1,3,5`；题图不受影响 |
| `--out DIR` | 图片输出根目录，默认 `<bundle>/media`；图片实际在 `DIR/images/...` |
| `--dry-run` | 只输出计划：**不联网、不登录、不写文件** |
| `--force` | 忽略 `fetched.jsonl` 记录强制重取 |
| `--json` | 输出机器可读结果（不含签名 URL、不含 token） |

行为约定：

- **按需换签名**：整卷页图通过 `/parentmobile/checkfull` 一次拿整卷页列表；题图通过
  `/parentmobile/wrongdetails?answer_uid=&question_number=` 一次拿该题三类资源。签名 URL 只在内存里，
  下载完成立即丢弃。
- **校验与原子写入**：只接受 JPEG / PNG magic、单张 ≤ 25MB；先写同目录临时文件，校验通过后
  `os.replace` 原子落盘。
- **跳过已取**：`fetched.jsonl` 里有记录、目标文件存在且 sha256 一致就跳过（`--force` 重取）。
- **清单**：成功追加写 `media/fetched.jsonl`（`refId/path/sha256/bytes/fetchedAt`）；
  失败追加写 `media/failed.jsonl`（`refId/code/message/at`）。
- **限速**：所有请求（含图片下载）全局间隔 ≥ 300ms、并发 ≤ 2，对学校接口保持礼貌。
- **单次上限**：一次 fetch 最多 50 页 / 200 张图；超出会提示分批（用 `--pages` / `--paper` / `--ref`）。
- **可恢复**：失败项记录在 `failed.jsonl`；重跑同一命令只会补缺失/失败项。

`fetch --json` 成功示例（**只有本地路径，没有签名 URL**）：

```json
{"ok":true,"dryRun":false,"bundle":"/path/to/bundle","out":"/path/to/bundle/media",
 "counts":{"selected":3,"fetched":3,"files":3,"skipped":0,"failed":0,"bytes":180000},
 "files":[{"refId":"paper:c1:2e44:p1","path":"media/images/c1/2e44/page-01.jpg",
           "bytes":98304,"sha256":"…","kind":"paper_page"}],
 "skipped":[],"failed":[]}
```

失败示例（退出码 5）：

```json
{"ok":false,"dryRun":false,"counts":{"selected":2,"fetched":1,"files":1,"skipped":0,"failed":1,"bytes":42111},
 "files":[…],"skipped":[],
 "failed":[{"refId":"paper:c1:2e44:p2","code":"PAGE_NOT_FOUND","message":"整卷页列表里没有第 2 页。"}]}
```

`--dry-run --json` 示例：

```json
{"ok":true,"dryRun":true,"bundle":"…","out":"…",
 "counts":{"selected":2,"toFetch":2,"skipped":0},
 "plan":[{"refId":"paper:c1:2e44:p1","kind":"paper_page",
          "target":"media/images/c1/2e44/page-01.jpg","status":"fetch","reason":""}]}
```

### 3.5 doctor

```bash
./tools/xiaoxian-media/xiaoxian-media doctor --bundle .
./tools/xiaoxian-media/xiaoxian-media doctor --bundle . --offline   # 只做本地检查
./tools/xiaoxian-media/xiaoxian-media doctor --bundle . --json
```

检查项：bundle 目录、`refs.jsonl`（kind/字段/refId 唯一性/是否混入 URL）、`manifest.json`、
`fetched.jsonl`（文件缺失、sha256 不一致）、`checksums.sha256`、本机会话与权限、
接口可达性、会话有效性。无网络时输出明确 `SKIP`，不会卡死。

---

## 4. 复用已有 token（不重新登录）

```bash
./tools/xiaoxian-media/xiaoxian-media --token-file ~/token.txt whoami
./tools/xiaoxian-media/xiaoxian-media --token '<access_token>' whoami
XX_TOKEN='<access_token>' ./tools/xiaoxian-media/xiaoxian-media whoami
```

`--token-file` 支持一行 token，或仓库 `cli/xx` 生成的、含 `access_token` 的 JSON 会话文件。
显式传入的 token 不会写入磁盘。

---

## 5. 环境变量

| 变量 | 作用 |
| --- | --- |
| `XX_BASE_URL` | 学校接口地址，默认 `https://api2.xiaoxianai.cn` |
| `XX_TOKEN` | 直接提供 access_token（等价 `--token`） |
| `XX_TOKEN_FILE` | 从文件读 access_token（等价 `--token-file`） |
| `XX_USERNAME` | 登录账号默认值（等价 `login --username`） |
| `XX_NO_OPEN` | 设为 `1` 时不自动打开验证码图片，只打印路径 |
| `XX_STATE_DIR` | 可选：覆盖本地状态目录（默认 `~/.xiaoxian`，测试/运维用） |
| `XX_DEBUG` | 设为 `1` 时打印内部异常堆栈（排障用；正常不要开） |

---

## 6. 退出码

| 退出码 | 含义 | 处理建议 |
| --- | --- | --- |
| `0` | 成功（含“全部已取、跳过”） | — |
| `2` | 参数/用法错误、引用不合法、**请求与账号不匹配**（如 `REQUEST_UNKNOWN_STUDENT`） | 看错误提示；**不要重试**，先跑 `doctor`，必要时重新导出 |
| `3` | 需要登录 / 登录失效 / 验证码错误 | `login --username <账号>` 重新登录 |
| `4` | 接口不可用（网络、5xx、限流重试耗尽） | 稍后重试；离线环境先用文本数据 |
| `5` | 部分失败（部分图没取到） | 看 `media/failed.jsonl`，重跑同一命令补取 |

---

## 7. 常见问题

| 现象 / 错误码 | 原因与处理 |
| --- | --- |
| `AUTH_REQUIRED` / `AUTH_EXPIRED`（3） | 没登录或会话失效。运行 `login`；或提供 `--token-file`。 |
| `REQUEST_UNKNOWN_STUDENT`（2） | 学校侧找不到该学生/试卷的成绩数据：引用的 `answerUID` 不属于当前账号，或该卷已被学校删除。**不要重试**，重新导出该卷。 |
| `CAPTCHA_REJECTED`（3） | 验证码输错/过期。重新运行 `login` 再试。 |
| `URL_EXPIRED`（5） | 签名在下载前过期（极少见）。重跑同一命令会重新换签名。 |
| `PAGE_NOT_FOUND`（5） | 引用里的页码不在学校整卷页列表里；导出包可能过期，重新导出该卷。 |
| `NO_IMAGE`（5） | 该题在学校的接口里没有对应图片资源。 |
| `UNTRUSTED_IMAGE_URL`（5） | 接口返回了非 `*.aliyuncs.com` / 非学校域名的图片地址，CLI 出于安全拒绝下载。 |
| `LIMIT_EXCEEDED` / “超过单次上限”（2） | 一次取太多。用 `--pages` / `--paper` / `--ref` 分批。 |
| `NETWORK_ERROR` / `UPSTREAM_UNAVAILABLE`（4） | 网络不可达或学校接口临时故障。检查网络/VPN 后重试。 |
| 引用无效 / 疑似包含签名 URL（2） | 导出包被改动或损坏。重新导出；不要手工往 `refs.jsonl` 里塞 URL。 |
| 图片路径是 `.png` 不是 `.jpg` | 学校实际返回 PNG，CLI 按真实格式保存；内容正确，按清单里的 path 使用即可。 |
| 打开验证码图失败 | 设 `XX_NO_OPEN=1` 后重新 `login`，手动打开打印出的图片路径。 |

---

## 8. 隐私与安全

- **凭据**：access/refresh token 只存在 `~/.xiaoxian/session.json`（0600），
  **绝不写入导出包**，也不会出现在 stdout/stderr/`--json`/日志中（最多显示前 8 位）。
  `logout` 会删除它。
- **签名 URL**：学校图片地址是短时有效的 OSS 预签名链接。CLI 只把它放在内存和 HTTP 请求里，
  不落盘、不打印、不写日志、不进 `--json`、不写进 `fetched.jsonl`。
- **图片内容**：原卷与手写答题图可能包含孩子的姓名、学号、笔迹。图片只保存在本机导出包目录，
  CLI 不做任何上传。分析完成后请自行决定是否删除 `media/images/`。
- **范围**：CLI 只读取导出包 `refs.jsonl` 里已有的引用，不能凭空构造其他学生/其他卷的请求；
  也不会调用任何“绑定他人孩子”的接口。
- **限速**：全局 ≥300ms/请求、并发 ≤2、单次 ≤50 页/200 张，避免误批量抓取。

---

## 9. 与仓库里 `cli/xx` 的关系

- `xiaoxian-media` 只做“按引用取图”，成绩/考试/错题导出与分析由 App 或 `cli/xx` 负责。
- 两者使用**同一套学校登录协议**，但不共享状态目录：本 CLI 固定在 `~/.xiaoxian/`。
- 如果已经有 `cli/xx` 的会话/token，可以用 `--token-file` 复用，不必重复登录。

## 10. 卸载 / 清理

```bash
./tools/xiaoxian-media/xiaoxian-media logout     # 删会话
rm -rf media/images media/fetched.jsonl media/failed.jsonl   # 删取到的图片与清单
```

（删除整个导出包目录也会一并清理；CLI 不在系统其它位置留文件。）