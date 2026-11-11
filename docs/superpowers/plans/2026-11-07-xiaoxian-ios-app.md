# 小闲 iOS App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 交付可在 iPhone 使用的 SwiftUI 家长端：本机优先查看成绩，直连学校 API 同步，手动整理考试、计算勾选卷总分、保存手填排名、长期保存错题与原卷。

**Architecture:** SwiftUI 只依赖页面状态与操作接口；纯 Swift Domain/UseCases 承载规则；API、数据库、凭据、图片文件均通过协议隔离。iOS 首版不引入 KMP，但保留可供 Android/鸿蒙复用的规范数据契约与脱敏 fixture。

**Tech Stack:** Swift 6 / SwiftUI / Swift Concurrency / URLSession / Security.framework Keychain / SQLite（封装选型在技术样机中确认）/ XCTest / Xcode 26.6。最低 iOS 版本由目标设备验证后固定；不把宿主 macOS 版本当作目标 iOS 版本。

---

## 0. 施工约束与文件布局

当前工作目录只有文档、实测数据和 HTML 原型，没有 `.xcodeproj`、`Package.swift` 或 Git 仓库。以下路径为准备创建的项目布局，施工时可按 Xcode 创建结果调整一次并同步本计划；不能把 `prototype/app.html` 当成正式 App，也不能把 `research/real/token.txt` 打包入应用或测试产物。

```text
XiaoXian.xcodeproj                  Xcode 工程与 target 配置
App/                               App 入口、依赖组装、生命周期
Features/Home|Papers|Exams|Wrong|Settings/
  *View.swift                      SwiftUI 视图与可访问性
  *Model.swift                     ScreenState + 用户动作，依赖 UseCase 协议
Core/Domain/                        Paper、Score、Exam、SyncProgress、计算规则
Core/UseCases/                      登录、同步、归类、合计、手填名次、图片任务
Core/Ports/                         UpstreamClient、Repositories、CredentialStore、ImageStore
Infrastructure/Upstream/            请求与 DTO、认证、响应归一化
Infrastructure/Persistence/         本机结构化数据、schema 迁移、事务
Infrastructure/Security/            Keychain 适配器
Infrastructure/Files/               图片文件存储、索引与清理
Tests/Fixtures/                     脱敏卷样本，不含 token/签名 URL/个人身份
Tests/Domain|Sync|Persistence|UI/   XCTest 与 UI 流程
```

依赖方向：`Features → UseCases → Domain/Ports ← Infrastructure`。Features 不 import Infrastructure；Domain 不 import SwiftUI、UIKit 或 URLSession。图片字节与成绩元数据分开保存。学校 API 的原始 DTO 不越过 Upstream 适配器。

## 1. 阶段 A：技术样机与安全闭环（先行闸门）

### Task A1：创建 iOS 工程和构建基线

**Files:** Create `XiaoXian.xcodeproj`, `App/XiaoXianApp.swift`, `Tests/SmokeTests.swift`, `.gitignore`, `README.md`.

- [ ] 创建 SwiftUI App、Tests target，锁定 Swift 版本、Bundle ID 和最低 iOS 版本；`.gitignore` 排除凭据、签名、DerivedData、私有响应。
- [ ] 加一个可启动的浅色首页占位和一条构建烟测；运行 `xcodebuild -list -project XiaoXian.xcodeproj` 与目标 iPhone 模拟器 build/test。
- [ ] 记录构建命令、签名方式和真机设备/系统版本；验收：模拟器启动、iPhone 真机安装，冷启动无崩溃。

### Task A2：学校 API 登录和凭据验证

**Files:** Create `Core/Ports/UpstreamClient.swift`, `Core/Ports/CredentialStore.swift`, `Infrastructure/Upstream/{SchoolAPIClient,AuthDTO}.swift`, `Infrastructure/Security/KeychainCredentialStore.swift`, `Features/Settings/LoginView.swift`, `Tests/Sync/AuthTests.swift`.

- [ ] 用离线 fixture 写认证成功、验证码错误、401/失效、重登的契约测试；测试不能包含真实密码或 token。
- [ ] 实现 `URLSession` 请求适配、上游错误归一化和 Keychain 存取；验证码由家长手动识别，不绕过学校验证。
- [ ] 真机验证登录、杀进程重启、失效后重新登录和退出清凭据。通过条件：不在日志、普通缓存、诊断导出中暴露 token；失败保留可用成绩。
- [ ] **闸门**：若 iOS 直连/登录被上游限制，停止依赖真实 API 的页面施工，记录响应与可行替代，不假设旧浏览器会话代表正式 App 可登录。

### Task A3：本机事务与文件保护样机

**Files:** Create `Infrastructure/Persistence/{Database,SchemaV1}.swift`, `Infrastructure/Files/PrivateImageStore.swift`, `Tests/Persistence/StorageTests.swift`.

- [ ] 用样本数据测试事务提交、进程中断恢复、Keychain 与普通缓存分离、图片存取/容量统计。
- [ ] 选择并锁定 SQLite 封装、迁移与数据库文件保护策略；原卷图片写临时文件、验证后原子改名，持久化索引。
- [ ] 真机检查磁盘不足及重新打开的行为，确定文件备份与保护属性；通过条件：写失败不损坏旧成绩或已验证图片。

**阶段 A 完成标准：** 有 iPhone 上可安装的最小应用，真实登录与安全存储通过；数据库和文件存储可恢复。此后才铺功能页面。

## 2. 阶段 B：规范模型与成绩优先同步

### Task B1：脱敏样本与逐卷映射

**Files:** Create `Tests/Fixtures/{paper-list,score-detail,missing-fields}.json`, `Core/Domain/{Paper,PaperScore,Child}.swift`, `Infrastructure/Upstream/{PaperListDTO,ScoreDTO,PaperMapper}.swift`, `Tests/Domain/PaperMappingTests.swift`.

- [ ] 从当前账号 15 张卷生成脱敏 fixture：9 科、6 张列表带分、9 张列表不带分；剔除 token、身份字段和签名 URL。
- [ ] 测试同科多卷分别按 `answer_uid` 映射、等级科列表缺分、历史卷详情缺失、分数零与真正空值的差别。
- [ ] 实现 DTO→规范模型；不以科目或标题作为卷主键，不拿最新期中详情填历史卷。测试通过后固定模型契约。

### Task B2：本机仓储与同步状态机

**Files:** Create `Core/Ports/PaperRepository.swift`, `Core/UseCases/{SyncPapers,SyncQueue}.swift`, `Core/Domain/SyncProgress.swift`, `Infrastructure/Persistence/SQLitePaperRepository.swift`, `Tests/Sync/SyncPapersTests.swift`.

- [ ] 测试：最新卷先可用、历史新到旧、两次同步幂等、修订卷替换、部分失败续做、离线留旧数据、人工字段不被覆盖。
- [ ] 实现启动读取已提交本机快照，前台先请求最新再完整枚举学年/科目的 `singlestatus`，逐 `answer_uid` 请求 `teststatus`；`/latest` 不作为唯一发现依据。
- [ ] 同步进度包括阶段、已发现/已完成/失败、上次成功时间；总量未知时只显示计数。重复进入复用当前任务；iOS 挂起后下次续做。
- [ ] 事务写入、通知去重和孩子隔离测试通过；真机验证弱网与杀进程恢复。

### Task B3：最小可用成绩界面

**Files:** Create `Features/Home/{HomeView,HomeModel}.swift`, `Features/Papers/{PaperListView,PaperDetailView,PaperModel}.swift`, `App/AppDependencies.swift`, `Tests/UI/ScoreFlowUITests.swift`.

- [ ] 用假仓储写页面状态测试：本机数据立即出现、最新一卷更新、历史逐步增长、失败可重试；长标题完整可查。
- [ ] SwiftUI 实现首页/成绩/单卷基础数据，只接收 ScreenState 与意图；保持暖白、深墨、黄绿主卡视觉。列表行显示学校原标题、科目、日期和该卷成绩状态。
- [ ] iPhone 真机验证 15 张卷、滚动、返回、动态字体、VoiceOver 与手势可点范围。验收：最新成绩无需等待历史同步，历史卷不会展示另一卷的详情。

**阶段 B 完成标准：** 登录后可查看真实最新和逐步增长的历史成绩，断网重启仍可阅读；错误状态明确。

## 3. 阶段 C：手动考试与自行汇总

### Task C1：场次、标记、手填排名规则

**Files:** Create `Core/Domain/{ExamGroup,ExamPaper,ExamTotal}.swift`, `Core/Ports/ExamRepository.swift`, `Core/UseCases/{OrganizeExam,CalculateTotal,SaveManualRanks}.swift`, `Infrastructure/Persistence/SQLiteExamRepository.swift`, `Tests/Domain/ExamRulesTests.swift`.

- [ ] 测试：新卷默认待归类、手动新建/加入/移回、同科多卷同场并同时计入、移场清原计入标记、删除场次不删原卷。
- [ ] 测试：语数英原始分与等级科赋分按卷合计；勾选卷缺值则无总分；无勾选与零分不同；标记变化不改手填排名。
- [ ] 实现本机持久化与原子更新，孩子和场次隔离；保存/重启/再次同步后规则一致。

### Task C2：考试交互与本机排名

**Files:** Create `Features/Exams/{ExamListView,ExamDetailView,ExamEditorView,ExamModel}.swift`, `Tests/UI/ExamFlowUITests.swift`.

- [ ] 写 UI 流程：从待归类多选 9 张→新建考试→逐卷勾选→看到自行汇总→填写班排/年排→改变标记后名次不变。
- [ ] 实现编辑名称、移动卷、移回、删除场次确认；原标题与日期在同科多卷场景可辨认。班排、年排只收正整数或空值，不要求总人数。
- [ ] 处理大字体、长标题、键盘遮挡与保存失败；验收：没有隐式自动归类或“已出齐 9/9”推断。

**阶段 C 完成标准：** 家长可从真实卷完成整场整理，总分和名次的来源及行为不混淆，重启后保留。

## 4. 阶段 D：错题、原卷与长期离线保存

### Task D1：按卷获取分析与错题

**Files:** Create `Core/Domain/{WrongQuestion,PaperAnalysis}.swift`, `Infrastructure/Upstream/{WrongDTO,AnalysisDTO}.swift`, `Core/UseCases/LoadPaperAnalysis.swift`, `Features/Wrong/{WrongListView,WrongDetailView}.swift`, `Tests/Sync/AnalysisMappingTests.swift`.

- [ ] 用不同卷和缺项响应测试归一化及去重；错题必须带来源 `answer_uid`，不得按科目套用。
- [ ] 成绩同步先完成，分析队列低优先级；用户打开未补全的卷时提升优先级；失败可重试。
- [ ] 验收：当前 15 卷中有/无分析均显示诚实状态；离线只展示已缓存内容。

### Task D2：原卷图片下载、索引与清理

**Files:** Create `Core/UseCases/{DownloadPaperImages,ClearLocalImages}.swift`, `Infrastructure/Upstream/PaperImageDTO.swift`, `Infrastructure/Files/PrivateImageStore.swift`, `Features/Papers/PaperImageView.swift`, `Features/Settings/StorageView.swift`, `Tests/Persistence/ImageStoreTests.swift`.

- [ ] 测试签名 URL 失效后重新获取、部分页断点续做、重复下载去重、校验失败不覆盖旧文件、清理后重下载、磁盘不足。
- [ ] 按 `(childId, answerUid, pageNo)` 保存图片本体和文件索引，显示下载进度与容量，提供手动清理；原卷长期保留，非短期缓存。
- [ ] iPhone 验证后台挂起/前台续做、离线看已存原卷、登出清理选项。不要把签名 URL 或图片二进制塞进普通 key-value 缓存。

**阶段 D 完成标准：** 成绩和人工整理稳定；错题与原卷按真实卷加载，长期本机保存且可清理、续做。

## 5. 阶段 E：收口、分发与跨端准备

### Task E1：家长任务验收与回归

**Files:** Update `Tests/UI/*`, `README.md`, current design docs as needed.

- [ ] 完成三条家长任务：找最新成绩；把九卷归成考试并算自己勾选的总分、填写总名次；打开历史卷错题/原卷并离线复看。
- [ ] 覆盖首次无缓存、断网、失效登录、成绩修订、同步中断、同科多卷、缺赋分、孩子切换、磁盘不足、图片清理和重下载。
- [ ] 检查 iPhone 小屏/大屏、动态字体、VoiceOver、文案对比度、长标题、触控面积、键盘避让；问题修复后再次验收。

### Task E2：可维护交付

**Files:** Create `docs/ios/Architecture.md`, `docs/ios/API-Contract.md`, `docs/ios/Runbook.md`; update `docs/13-小闲APP产品与技术设计基线.md` when validated facts differ.

- [ ] 记录项目构建、脱敏 fixture、登录重置、数据库迁移、图片清理与真机验证步骤；旧 `docs/02`–`09` 标为历史，不再作为当前施工图。
- [ ] 固定跨平台规范模型和行为样本；Android 立项时再评估迁入 KMP，鸿蒙仅承诺契约与测试复用。
- [ ] 生成可供自己设备安装的签名构建与版本记录；分发渠道按实际设备/账号条件选择，未验证前不承诺上架。

**最终完成标准：** 从全新安装到登录、同步、手动归类、合计/手填排名、错题/原卷长期保存、离线复看，在目标 iPhone 上端到端通过；正式界面没有真实凭据或未脱敏数据泄露。

## 6. 实施节奏与依赖

```text
A（登录/存储闸门）→ B（逐卷成绩）→ C（人工场次/总分）→ D（错题/图片）→ E（真机收口）
                       └──────────→ D 的 DTO/图片探针可在 B 后并行调查，但不阻塞 B/C
```

每阶段完成后保留一个可运行的 iPhone 构建与一份已通过的验收记录；失败先修当前阶段，不向后累积。粗略工作量以单人持续开发计：A 3–6 天、B 5–9 天、C 4–7 天、D 5–10 天、E 3–6 天；合计约 4–8 周，学校登录、接口缺项和原卷体量可能改变范围，估算不作为交付承诺。

## 7. 开发启动条件

已具备：产品规则、真实账号 15 卷样本、SwiftUI/数据层分离设计、当前唯一设计基线、Xcode 26.6 与 Swift 6.3.3。仍要在阶段 A 验证：目标 iPhone 与签名、学校登录/验证码流程、Keychain 与 iOS 文件保护、真实 API 对历史卷详情的可用性。**无需再做一轮产品方向选择即可开始阶段 A**；如果上游认证限制或数据缺口实际阻断首版，带证据回到范围决策。

## 8. 增补：旧卷修订必须原位替换

阶段 B2 除发现新 `answer_uid` 外，还必须对已知卷逐步重新拉取 `teststatus`，不以 `upload_time` 未变化为跳过依据。按 `(childId, answerUid)` 原位替换上游快照，保留人工场次、计入标记和手填总排名；总分从新成绩重新计算。修订导致错题/原卷内容过期时按卷重新校验与下载。验收用例：老师将一张已有卷从 72 改为 76、班排 18 改为 12，刷新后本机卷数不变，成绩和排名替换，人工归类及总排名不变。纯合并规则及三个用例已在 `Core/Domain/PaperSnapshot.swift`、`Tests/Sync/PaperReconcilerTests.swift` 落地；数据库事务和网络复核调度仍属阶段 B。
