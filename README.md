# 小闲 iOS

小闲是 SwiftUI 家长端。学校 API 直连，成绩、考试归类、错题与原卷保存在设备本机；没有自建服务端。UI 位于 `Features`，规则位于 `Core`，学校接口与 Keychain、SQLite、文件存储位于 `Infrastructure`。当前设计入口为 [产品与技术设计基线](docs/13-小闲APP产品与技术设计基线.md)，[核心实施计划](docs/20-核心功能目标模式实施计划.md)记录完成边界，[执行记录](docs/21-目标模式执行记录.md)记录证据，[同步与存储说明](docs/22-同步存储与本机数据生命周期.md)描述当前实现。

## 构建与运行

需要 Xcode 和 iOS 18.4 模拟器。工程由 `project.yml` 生成，改动工程定义后运行：

```bash
xcodegen generate
xcodebuild -project XiaoXian.xcodeproj -scheme XiaoXian \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.4' test
```

真机 Release 打包与安装（需已配对 iPhone 与可用的 Apple Development 签名；覆盖安装保留相同 Bundle ID 容器）：

```bash
./scripts/build-device.sh
./scripts/install-device.sh "$PWD/delivery/device/XiaoXian-device.ipa"
```

详见 [真机打包与安装](docs/42-真机打包与安装.md) 与 [模拟器构建说明](docs/25-模拟器构建与安装.md)。

登录时由用户自行输入学校图形验证码。密码只用于当次登录请求；会话存入 Keychain。不要把 `research/real` 中的真实响应、凭据或签名图片地址加入 App target。**更新 App 应保留相同 Bundle ID，不卸载或擦除已有数据**；退出学校账号只删除 Keychain 会话，本机内容仍留在设备上。

## 成绩命令行工具（cli/）

`cli/` 是独立于 iOS App 的家长自用 CLI（Python 3 标准库，无第三方依赖）：取回最近一次考试的逐科成绩，
按**原始分**和**赋分**两种口径算班级 / 年级位次，并导出 CSV / JSON / Markdown。

```bash
./cli/xx login --username 手机号     # 人工过图形验证码，会话存本地（权限 600）
./cli/xx whoami
./cli/xx rank                        # 语数英物化：单科两种口径位次 + 总分两种口径与位次估算
./cli/xx rank --roster 成绩单.csv     # 有老师发的成绩表时，算精确的班/年级总分排名
./cli/xx exam --format csv --out 期中.csv
```

口径定义、位次算法、以及「学号 → 学生」为什么走不通（需要学校下发的数字学校编号，
家长端拿不到；教师端接口对家长返回无权限），见 [cli/README.md](cli/README.md)。批量抓取同年级
其他学生的成绩属于未成年人个人信息越权获取，本仓库不做。

## 当前功能与边界

- 启动显示本机成绩，再同步学校最新卷及各学年历史卷；按孩子和 `answer_uid` 更新同一张卷。
- 手动创建考试、归类卷、逐卷选择计入总分、保存家长填写的整场排名。人工设置独立于学校成绩。
- 逐卷查看错题索引与长期保存的原卷；后台补齐，单卷可检查更新及清理。本机页显示容量与任务进度。
- 没有云端恢复。App 被系统结束后的下载会在下次进入时继续。学校没有提供覆盖所有老卷和图片的修订游标，旧成绩逐卷复核；原卷独立变化可在单卷主动检查。
- 「我的 → 导出成绩数据」可把当前孩子的成绩、考试、错题和学校分析打包成 zip（Excel/CSV/JSONL/Markdown + 图片引用与电脑端取图 CLI），用于线下 AI 分析；图片不随包导出，由包内 CLI 按需获取。见 [导出功能实施记录](docs/47-导出功能实施记录.md)。

当前核心验收状态见 [核心验收矩阵](docs/24-核心验收矩阵与交付报告.md)，详细证据见 [目标模式执行记录](docs/21-目标模式执行记录.md)，模拟器构建见 [模拟器构建说明](docs/25-模拟器构建与安装.md)，真机构建见 [真机打包与安装](docs/42-真机打包与安装.md)。真机开发签名安装已验证；真机文件保护、磁盘不足、锁屏恢复及正式分发仍需单独验证。
