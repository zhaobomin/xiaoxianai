# 小闲 · SwiftUI 架构与跨平台复用设计

> 2026-11-07 · 当前选型：iOS 首版 SwiftUI。本文替代 `docs/11` 的 uni-app x 推荐和 `docs/09` 的 uni-app x 施工部分；后两份在改写前只作历史研究。本文是架构设计，不表示已实现或真机验证。

## 决策

采用 **SwiftUI 原生 UI + 独立的应用层与数据层**。首版业务核心先用纯 Swift 实现、以协议隔离平台依赖；保留与平台无关的 JSON 数据契约、规范样本和行为测试。未来 Android 立项时，可将稳定的业务核心迁入 **Kotlin Multiplatform (KMP)**，让 SwiftUI 和 Android 原生 UI 共享同一份 Kotlin 核心。鸿蒙不承诺直接运行同一 KMP 二进制；先复用接口契约、测试用例和数据规则，再针对实际工具链评估 Kotlin 共享或 ArkTS 适配。

不在 iOS 首版强行引入 KMP：当前功能有限，额外 Gradle/Kotlin/Swift 桥接会增加开工与调试成本。通过契约先固定边界，未来迁移时替换核心模块，不重写 SwiftUI 页面。

## 模块边界

```text
SwiftUI Views（布局、动画、触控、可访问性）
    ↓ 用户意图 / 不可变 ScreenState
Presentation（路由、页面状态、加载与重试；依赖 UseCase 协议）
    ↓
Domain / UseCases（手动归类、计入总分、总分计算、排名保存、同步策略）
    ↓ 仓储与服务协议
Data（上游 API DTO→规范模型、结构化本机数据库、图片文件索引）
    ↓
Platform（URLSession、Keychain、App 私有文件、iOS 生命周期）
```

- **UI 不直接请求 API、解码上游 JSON、写数据库或计算总分**。View 只接收 `ScreenState`，发送 `selectPaper`、`includeInTotal`、`saveRanks` 等意图。换卡片样式、导航结构或页面信息密度不改变数据层。
- **Presentation 不持有上游字段**，只消费规范化的 `PaperSummary`、`PaperScore`、`ExamGroup`、`SyncProgress`。空值保留语义，例如“上游未给分”“尚未拉取”“登录失效”不可混成零或 `—`。
- **Domain 不依赖 SwiftUI/UIKit/URLSession/Keychain**；用协议注入 `PaperRepository`、`ExamRepository`、`UpstreamClient`、`CredentialStore`、`ImageStore`、`Clock`。应用层以 async/await 驱动任务、幂等与取消。
- **Data** 以 `(childId, answerUid)` 为卷键，`(childId, examId, answerUid)` 为归类及计入标记键。手填班排/年排绑定 `(childId, examId)`；修改计入卷只重算总分，不动名次。结构化数据推荐 SQLite（先验证 iOS 选用的封装及迁移机制）；原卷本体存私有文件，数据库只记页号、路径、校验与下载状态。

## 对外契约和流程

### 启动与同步

1. 从本机仓储加载已提交快照，SwiftUI 立即显示可用成绩；登录凭据从 Keychain 读取。
2. 前台请求最新卷/必要成绩；再枚举学年、科目历史，按时间新到旧补全每卷成绩。错题和原卷图片较低优先级，队列可暂停、续做、取消。
3. 以 `answer_uid` 去重，详情内容指纹识别修订；先校验完整结果再事务提交。归类与手填字段不被上游刷新覆盖。
4. `SyncProgress` 包括 `phase`、`discovered`、`completed`、`failed`、`lastSuccessAt`；总量未知显示“已同步 N 张”，不造百分比。断网和认证失效保留旧快照。
5. 一次进入的新增和修订合成一条 App 内提醒。iOS 退后台后任务可能暂停，下次进入从本机队列续做；不承诺关闭 App 后定时完成。

### 总分与排名

同科多卷可同时计入。每张卷计分值由**该卷**的详情确定：语数英原始分，等级科目上游赋分。任何已计入卷缺必要值则总分显示“待补齐”，不能用另一卷替代或将空值视为零。整场班排、年排由家长手填正整数，无需总人数；与单科上游排名分开标注来源。

### 长期原卷保存

保存下载后的图片字节及元数据，不保存过期签名 URL 充当图片；以孩子、卷、页号建立索引，下载中断重试不覆盖已验证文件。提供已占容量与手动清理；磁盘不足不损坏已有成绩。将私有数据是否进入 iOS 系统备份、设备锁屏后的可访问性与登出清理行为列为实现前的隐私设置决策。

## 跨平台共享的现实范围

| 模块 | iOS 首版 | Android 后续 | HarmonyOS 后续 |
|---|---|---|---|
| UI/导航 | SwiftUI 原生 | Android 原生界面 | ArkUI 等原生界面 |
| 规则与同步协调 | 纯 Swift，契约独立 | 可迁至 KMP 共享核心 | 先复用契约与同一套规则测试，代码复用需验证 |
| API DTO/归一化 | Swift 实现，固定 JSON 契约 | KMP 可共享 | 依赖可用 Kotlin 工具链；否则 ArkTS 实现 |
| Keychain/安全存储、图片文件、生命周期 | iOS 适配器 | Android 适配器 | HarmonyOS 适配器 |
| 测试样本 | 脱敏真实卷与缺项样本 | 同一份 fixture | 同一份 fixture |

KMP 官方文档明确支持“共享逻辑 + 原生 UI”的 iOS/Android 路线；官方支持平台列举未给出成熟的 HarmonyOS 直接目标。未来是否采用 KMP 由 Android 开发启动时的规模和鸿蒙验证结果决定。

## 开发顺序与验收

1. 固定规范模型、上游 DTO 映射和脱敏 15 卷样本；删除旧文档中会误导实现的自动批次和 BFF 施工描述。
2. 建 iOS 空壳及仓储、Keychain、学校登录最小闭环；真机验证鉴权和本机持久化。
3. 完成最新成绩→历史逐步同步→事务合并→进度与错误状态；覆盖重试幂等、数据修订和孩子隔离。
4. 完成手动场次、计入标记、总分与手填排名；验证同科多卷、缺失赋分、移动卷。
5. 完成错题与长期原卷下载/续做、容量与清理；随后做 SwiftUI 真机触控、动态字体、VoiceOver 和离线验收。

## 参考

- Kotlin Multiplatform 共享逻辑与原生 UI：<https://www.jetbrains.com/help/kotlin-multiplatform-dev/multiplatform-upgrade-app.html>
- Kotlin Multiplatform 支持平台：<https://www.jetbrains.com/help/kotlin-multiplatform-dev/supported-platforms.html>
