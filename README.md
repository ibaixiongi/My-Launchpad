# My Launchpad

适用于 Apple Silicon 和 macOS 27 的离线应用启动台，支持分页网格、文件夹、标签、隐藏应用和本地备份。

## 从源码运行

1. 在安装了 macOS 27 SDK 的 Xcode 中打开 `My Launchpad.xcodeproj`。
2. 在工程的 Signing 设置中选择自己的开发团队，让主程序与内嵌助手使用同一团队签名。
3. 选择共享 scheme `My Launchpad` 和目标 My Mac，构建并运行。首次打开时按引导设置布局及全局快捷键。登录助手由系统「登录项与扩展」管理。

应用将布局写入 `~/Library/Application Support/My Launchpad/`。若这台 Mac 已经使用其他 My Launchpad 构建，请先备份配置；两个构建默认使用相同的数据目录和安装名称。

源码结构、测试和归档命令见[开发维护说明](AGENTS.md)。
