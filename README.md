# codex斯安威斯坦鼠标拖尾

[中文](#中文) · [English](#english)

## 中文

为 macOS 系统鼠标和 Codex Computer Use 小鼠标绘制绿、蓝、紫渐变残影。两种光标分别设置开关、着色模式、间距、线性密度、大小和长度。Codex 光标闪现时，应用会在两次落点之间补画残影。线性模式按距离等距绘制，非线性模式在落点附近加密。

### 兼容性

- 支持的构建目标为 macOS 13 或更新版本，安装包同时包含 Apple Silicon 和 Intel 版本。实测环境为 Apple Silicon、macOS 26.5.2。
- Codex 拖尾使用本机 Computer Use 光标窗口的位置，适配桌面光标和浮动预览。能使用同一兼容版本的 macOS 原生 Computer Use 时，不同账号应能用相同的拖尾设置得到相同效果。目前在一台 Mac 上用一个账号实测。
- 在 ChatGPT 桌面应用切换到 Codex，从「设置 → Computer Use」检查「Any App」。区域、工作区策略和 macOS 权限会影响功能是否可用。 [Computer Use 设置说明](https://learn.chatgpt.com/docs/computer-use)

### 安装

下载 DMG 后，将「斯安威斯坦」拖到「应用程序」。打开后在窗口顶部切换「系统鼠标」和「Codex 小鼠标」。从 Dock 可以再次打开设置窗口。 [下载最新版](https://github.com/CZniceZZ/codex-sandevistan-cursor-trail/releases/latest)

DMG 中的应用使用临时签名，未经 Apple 公证。Gatekeeper 可能会拦截下载后的应用。可审阅源码后在本机构建。 [Apple 签名与公证说明](https://developer.apple.com/developer-id/)

### 从源码构建

在装有 Xcode Command Line Tools 的 Mac 上，从源码目录运行以下命令即可构建应用。

```sh
./scripts/build.sh
```

应用生成在 `build/斯安威斯坦.app`。运行 `./scripts/build.sh --dmg` 可同时生成安装镜像。

## English

Codex Sandevistan Cursor Trail draws green, blue, and purple trails for the macOS pointer and the small Codex Computer Use pointer. Each pointer has its own toggle, color mode, spacing, linear density, size, and duration. When the Codex pointer jumps, the app fills in the gap. Linear mode spaces echoes evenly along the path, and nonlinear mode places them closer together near the landing point.

### Compatibility

- The universal build targets macOS 13 or later and includes Apple Silicon and Intel binaries. The app was tested on Apple Silicon with macOS 26.5.2.
- The Codex trail follows the local Computer Use pointer window on the desktop and in the floating preview. Accounts with access to the same compatible native macOS Computer Use implementation should see the same effect with matching settings. Testing currently covers one Mac and one account.
- In the ChatGPT desktop app, switch to Codex and check **Any App** under **Settings → Computer Use**. Availability depends on region, workspace policy, and macOS permissions. [Computer Use setup](https://learn.chatgpt.com/docs/computer-use)

### Install

Download the DMG and drag **斯安威斯坦** to **Applications**. Open the app and choose the system pointer or Codex pointer tab. You can reopen settings from the Dock. [Download the latest release](https://github.com/CZniceZZ/codex-sandevistan-cursor-trail/releases/latest)

The app in the DMG uses an ad hoc signature and has not been notarized by Apple. Gatekeeper may block the downloaded app. You can review the source and build it locally. [Apple signing and notarization](https://developer.apple.com/developer-id/)

### Build from source

Install the Xcode Command Line Tools and run the following command from the source directory.

```sh
./scripts/build.sh
```

The app is generated at `build/斯安威斯坦.app`. Use `./scripts/build.sh --dmg` to build the disk image as well.
