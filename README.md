# My Launchpad

**[下载最新版（DMG）](https://github.com/ibaixiongi/My-Launchpad/releases/latest)**

**系统要求**：配备 Apple 芯片（M 系列）的 Mac，运行 macOS 27 或更高版本。

My Launchpad 是一款离线应用启动台，支持分页网格、文件夹、标签、隐藏应用和本地备份。

## 下载安装

1. 打开上方下载链接，在最新版的 **Assets** 中选择以 `arm64.dmg` 结尾的安装包。
2. 双击 DMG，将 **My Launchpad** 拖入 **Applications（应用程序）** 文件夹。
3. 在访达中推出磁盘映像，从「应用程序」打开 **My Launchpad**，按引导设置布局和快捷键。

应用将布局写入 `~/Library/Application Support/My Launchpad/`。若这台 Mac 已经使用其他 My Launchpad 构建，请先备份配置；两个构建默认使用相同的数据目录和安装名称。

## 首次打开

v0.1.0 使用临时签名，尚未经过 Apple 公证。首次打开时，macOS 可能提示无法验证开发者，或无法检查应用是否包含恶意软件，并阻止启动。

如果确认安装包来自本仓库的 Releases、与发布页列出的 SHA-256 一致，并决定继续使用，可在尝试打开后，前往「系统设置」→「隐私与安全性」→「安全性」，按提示为 **My Launchpad** 选择「仍要打开」。如果系统明确提示应用已损坏或将损害电脑，请停止安装。[Apple 关于安全提示的说明](https://support.apple.com/zh-cn/102445)

## 从源码运行

1. 在安装了 macOS 27 SDK 的 Xcode 中打开 `My Launchpad.xcodeproj`。
2. 在工程的 Signing 设置中选择自己的开发团队，让主程序与内嵌助手使用同一团队签名。
3. 选择共享 scheme `My Launchpad` 和目标 My Mac，构建并运行。首次打开时按引导设置布局及全局快捷键。登录助手由系统「登录项与扩展」管理。

源码结构、测试和归档命令见[开发维护说明](AGENTS.md)。

## 许可证

本项目采用 [MIT 许可证](LICENSE)。
