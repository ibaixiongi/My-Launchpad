# My Launchpad 开发维护

目标为 Apple Silicon 上的 macOS 27。工程使用 Swift 和 Apple 公共框架，离线运行。共享 scheme 为 `My Launchpad`。

## 源码与进程边界

- `MyLaunchpad/` 是主程序。AppKit 管理启动台窗口、输入和自定义分页 NSCollectionView 布局；SwiftUI 承载设置及引导。窗口操作和界面状态在主 actor 上执行。
- `SharedCore/` 保存领域模型、校验、布局、搜索和进程间协议。领域逻辑独立于 UI。扫描、图标处理、索引和编码放在界面线程之外，异步结果须校验版本以丢弃过期结果。
- `MyLaunchpadHelper/` 是应用包内的登录项助手。通过 SMAppService 管理登录项，助手注册全局快捷键，通过打开或重新打开主程序触发切换。快捷键配置原子写入，跨进程通知只提示重新读取，按请求标识匹配注册回执。助手不可读取用户布局。
- `Config/` 保存主程序及助手的 Info.plist 和应用图标。系统集成通过可注入的适配器访问；UI 通过协调器提交布局命令。
- 保持离线和简体中文本地化。禁止使用私有 API、第三方依赖、遥测、云同步和自动更新；禁止修改第三方应用或系统 Launchpad 数据库。日志不得包含应用清单、布局、别名、标签、搜索或启动历史。
- 系统登录项的授权由用户管理；助手不可用时仍可从 Dock 打开。使用公开接口读取壁纸，读取失败时显示本地渐变。无需辅助功能、输入监控或屏幕录制。不得替用户修改 Dock、Mission Control、桌面或安全设置。

## 数据与兼容性

- 正式配置位于 `~/Library/Application Support/My Launchpad/`。SwiftData 实时库使用 `LaunchpadSchemaV1` 和 `LaunchpadMigrationPlan`。版本化 Codable JSON 用于导入、导出与快照。修改格式时保留旧版样本，测试迁移和不支持版本的拒绝路径。
- 发现事件进入 `IdentityReconciliationService`。依次检查兼容的文件及卷标识、规范路径、唯一且兼容的同 Bundle ID 缺失记录。歧义时创建独立记录。新增应用进入未整理区；移动、消失和重现保留身份和原布局，不自动填补空槽。启动时按实际应用路径定位实例。
- 使用 `LaunchpadStateValidator` 校验布局。页面和文件夹均保留空槽，文件夹不能嵌套。移动、交换、网格重排通过布局协调器整体验证并提交。屏幕尺寸只影响展示。普通搜索排除隐藏项，搜索索引只驻留内存。
- 引导游标 `onboardingVersion` 的 0 表示开始，101–105 表示各个恢复位置，1 表示完成。重新引导只重置游标。
- 导入、重置和迁移前创建并验证可恢复快照。配置及快照原子写入，保留最近五份有效自动快照。恢复前隔离验证，保留损坏原件。备份 SwiftData 库时须处理配套 WAL 文件，避免遗漏尚未合并的写入。
- 安装位置为 `/Applications/My Launchpad.app`。主程序与内嵌助手使用同一开发者团队进行 Apple Development 签名。同路径覆盖更新须维持两个产品各自的标识和签名身份，替换前保留应用与已验证的完整配置备份。

## 构建与验证

在工程根目录执行下列命令。签名依赖登录钥匙串内的证书和私钥。真实进程 IPC 和 UI 测试需要已登录的图形会话。行为变化须同步测试，先跑受影响用例，再跑完整 scheme；需要串行回归时向 test 命令添加 `-parallel-testing-enabled NO`。测试只使用临时目录、隔离容器或内存库。多屏、Space、Dock、实体输入、登录及权限行为需要对应实机环境验证。

```sh
xcodebuild build -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-debug
xcodebuild build -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-release
xcodebuild test -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-tests
xcodebuild test -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-tests -only-testing:MyLaunchpadTests
xcodebuild test -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-tests -only-testing:MyLaunchpadTests/IPCHandshakeTests
xcodebuild test -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-ui-tests -only-testing:MyLaunchpadUITests
xcodebuild analyze -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /private/tmp/my-launchpad-analyze
xcodebuild archive -project 'My Launchpad.xcodeproj' -scheme 'My Launchpad' -configuration Release -destination 'generic/platform=macOS' -archivePath /private/tmp/MyLaunchpad.xcarchive -derivedDataPath /private/tmp/my-launchpad-archive
codesign --verify --deep --strict --verbose=2 '/private/tmp/MyLaunchpad.xcarchive/Products/Applications/My Launchpad.app'
```
