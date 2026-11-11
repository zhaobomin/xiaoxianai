# 小闲候选交付（模拟器与真机）

日期：2026-11-08。核心目标仍在验收中，不能据此声明全部完成。

## 安装包

- simulator/XiaoXian-simulator.zip：iOS 18+ Debug模拟器.app，不是真机IPA。
- simulator/SHA256SUMS：SHA256校验值。
- device/XiaoXian-device.ipa：iPhone 真机 Release 开发签名包（cn.xiaoxian.parent.app，版本1.0/11），仅用于本机已配对设备，不是TestFlight/App Store包。
- device/SHA256SUMS：真机IPA SHA256校验值。
- evidence/full-suite-summary.json：最新完整99项回归，99通过、0失败、0跳过。历史88项摘要另存core-regression-summary.json。
- ../docs/evidence/anonymous-se：已实际检查的匿名四Tab小屏截图。

在仓库根目录安装：

```bash
shasum -a 256 -c delivery/simulator/SHA256SUMS
./scripts/install-simulator.sh "$PWD/delivery/simulator/XiaoXian-simulator.zip"
```

覆盖安装保留相同Bundle ID，不卸载或擦除。包内不含学校账号、Keychain、数据库或真实成绩。正常启动使用设备原会话；显式DEBUG匿名参数用于隔离UI测试。

真机安装（iPhone 需已解锁、已连接本机并启用开发者模式）：

```bash
shasum -a 256 -c delivery/device/SHA256SUMS
./scripts/install-device.sh "$PWD/delivery/device/XiaoXian-device.ipa"
```

真机包使用 Apple Development 自动签名，描述文件有效期至 2027-11-08；覆盖安装保留相同 Bundle ID 的 app 容器，不卸载、不擦除。构建、签名、安装与启动证据见 [docs/42](../docs/42-真机打包与安装.md)。

## 架构及文档

SwiftUI页面位于Features；业务模型/端口/用例位于Core；学校API、SQLite、Keychain和私有图片位于Infrastructure；App负责装配。可共享跨平台的是领域规则、API与持久化契约，Swift实现仍需目标平台适配，不声明能直接跨三端运行。

同步/迁移/生命周期详见docs/22，模拟器构建安装详见docs/25，真机打包安装详见docs/42，完整需求和关闭状态见docs/20及24。

## 尚未关闭

- VoiceOver实际焦点、顺序与状态实测；系统辅助功能审计已通过的部分不能替代。
- 原需求逐条对应当前源码/专项证据的最终审计，部分失败与升级综合门禁。
- 最终需求映射与正式通过报告收尾。
- 最终通过报告及阶段清单关闭。

真机开发签名包已在 iPhone 17 构建、安装并启动（docs/42）；锁屏/文件保护、真实空间不足、TestFlight/正式分发仍需单独验证，不等于真机功能验收。

最新候选包包含取消等待者修复，完整99项回归后重新构建并覆盖安装成功。SHA256：`409e5d37ce3f1c2424c3df10562ac2ddda378e774d4d302ff5de544d99fd8ead`。安装后只读核对当前成绩库：15成绩、15内容、0场次、0归属关系，未遗留临时场次。VoiceOver实际焦点门禁仍未关闭。

## 开发优先第一阶段交付（当前包）

当前zip已替换为第一阶段版本，包含晚到孩子列表修复及Core存储端口拆离。79项非UI测试通过（evidence/stage1-unit-summary.json），构建成功。此前99项全套为前一版本历史证据，本阶段未执行UI验收，也未自动安装。

当前SHA256：`a54d4300f26aa1341638c184fd732499d7910f06abb9ab23f292617698b92804`。详见docs/29及用户手动检查清单。

## 第二阶段当前候选包

当前zip已更新为第二阶段页面与业务收尾版，SHA256 `fc0b32ae9f4eb25fe71cbed7594302dbffecde73bf61c222ea4e59ac7bbbabe9`。81项非UI测试通过，见evidence/stage2-unit-summary.json；未自动安装、未执行UI验收。改动与用户检查清单见docs/30。此前版本hash及99项UI全套为历史记录。

## 信息架构改版当前包

三Tab及详情/账户整体改版，82项非UI通过，字段专项通过，签名构建成功。SHA256 `3fa3769bdefe9f331a601477565b182fbf117e013f1cde9f0497d72090714dbb`。见docs/31；未自动安装，交互待用户手动检查。

## 当前开发候选包：统一成绩时间线

84项非UI通过，签名构建及校验通过。SHA256 `cf8f121e16cc00a81e1a1f2c2752a423b02dea51cd82b2f847d32697284fea3f`。此为部分实施版，完整未完成项见docs/34，不能作为docs/33全部完成声明；未自动安装。
