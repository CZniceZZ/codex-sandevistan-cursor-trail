# codex斯安威斯坦鼠标拖尾

一款 macOS 拖尾工具，为系统鼠标和 Codex Computer Use 小鼠标绘制绿色、蓝色到紫色的残影。两个光标分别调整开关、配色、间距、密度、大小和长度。设置窗口可从 Dock 打开。

## 兼容性

- 构建目标为 macOS 13 或更新版本。应用是同时包含 Apple Silicon 和 Intel 的通用二进制。拖尾实测环境为 Apple Silicon、macOS 26.5.2。
- 系统鼠标直接使用 macOS 的鼠标坐标。Codex 小鼠标使用本机 Computer Use 光标窗口的位置。不同 ChatGPT 账号能启用同一兼容版本的 macOS 原生 Computer Use 时，使用相同拖尾设置应得到相同效果。当前实测覆盖一台 Mac 和一个账号。
- 在 ChatGPT 桌面应用切换到 Codex 后，从「设置 → Computer Use」检查「Any App」是否可用。原生 Computer Use 受区域、工作区策略和 macOS 权限影响。[Computer Use 设置说明](https://learn.chatgpt.com/docs/computer-use)
- 当前版本适配本机桌面光标和本机浮动预览。Codex 更新后若更改光标窗口的识别特征，需重新验证适配。

## 安装和使用

打开 DMG，将「斯安威斯坦」拖到「应用程序」，然后打开它。窗口顶部可切换「系统鼠标」和「Codex 小鼠标」页签。Codex 小鼠标跳到新落点时，线性模式按密度补齐，非线性模式在落点附近加密。

当前 DMG 内的应用使用临时签名，未经 Apple 公证。下载后，macOS 的 Gatekeeper 可能会拦截启动。可以审阅下面的源码并在本机编译。[Apple Developer ID 与公证说明](https://developer.apple.com/developer-id/)

## 从源码构建

在装有 Xcode Command Line Tools 的 Mac 上，从源码目录运行以下命令。

```sh
./scripts/build.sh
```

生成的应用位于 `build/斯安威斯坦.app`。加上 `--dmg` 可同时构建安装镜像。

```sh
./scripts/build.sh --dmg
```
