<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="photos/Orbit-macOS-Dark-1024x1024@1x.png">
    <source media="(prefers-color-scheme: light)" srcset="photos/Orbit-macOS-Default-1024x1024@1x.png">
    <img src="photos/Orbit-macOS-Default-1024x1024@1x.png" alt="Orbit logo" width="128" height="128">
  </picture>
</p>

<h1 align="center">Orbit</h1>

<p align="center">
  <strong>A radial, gesture-first app switcher and file hub for macOS.</strong>
</p>

<p align="center">
  <a href="#features">Features</a> •
  <a href="#installation">Installation</a> •
  <a href="#screenshots">Screenshots</a> •
  <a href="#usage">Usage</a> •
  <a href="#tech-highlights">Tech</a> •
  <a href="#support-orbit">Support</a> •
  <a href="#contributing">Contributing</a> •
  <a href="#license">License</a> •
  <a href="#中文说明">中文</a>
</p>

Orbit is a native, menu bar companion that surfaces your running apps around the cursor,
so you can jump, manage, and share without leaving your flow. Your apps, files and clipboard stay on-device.
The only request Orbit makes on its own looks for updates about once a day, or hourly while a check fails. It asks
`orbit-update-proxy.deckclip.app` and `orbit-update-proxy-cn.deckclip.app`, which repeat what GitHub publishes, and GitHub itself if both fail. You can turn it off in Settings.

## Features
- Radial app switcher that appears at your cursor and focuses apps instantly.
- Long-press a modifier key (default: Option ⌥) to summon Orbit anywhere.
- Keyboard navigation: Tab/arrows, 1-9, and first-letter cycling for quick targeting.
- Drag an app into the vortex and release to request a normal quit.
- Drop files on an app to open them there, on AirDrop to share them, or hold until the trash prompt appears.
- Clipboard ring with a preview of the selected item, powered by [Deck](https://deckclip.app).
- Trackpad haptics while you move between cards and drag them to the center.
- Customizable card size/material, launch-at-login, and menu bar controls.
- Built-in updates that install only builds signed by the same developer.

## Installation
### Manual Download
Download the latest `.dmg` from [Releases](https://github.com/yuzeguitarist/Orbit/releases).

### Homebrew (coming)
```bash
brew install --cask orbit
```

### Source
Open `Orbit.xcodeproj` in Xcode to build. If the Metal compiler is missing, install the Metal Toolchain in Xcode Settings under Components.
Or use the packaged `.dmg` from Releases.

### Install
1) Download the latest `.dmg` from Releases.
2) Open the DMG and drag `Orbit.app` to Applications.
3) Open Orbit. It is signed with a Developer ID and notarized by Apple, so it opens normally.
4) Permissions: grant Accessibility (and Input Monitoring if prompted) in
   System Settings -> Privacy & Security so global hotkeys work. Switch back to an app after granting access so Orbit can retry.
5) Updating from 1.6 or earlier: Orbit now uses a new signature. In System Settings ->
   Privacy & Security -> Accessibility, remove the old Orbit entry with "-", then add Orbit again.
6) Uninstall: quit Orbit, delete `Applications/Orbit.app`. To erase data, delete
   `~/Library/Containers/com.yuzeguitar.Orbit` and `~/Library/Preferences/com.yuzeguitar.Orbit.plist`.

## Requirements
- macOS 14.6 (Sonoma) or later.
- Accessibility permission for global hotkey activation.
- AirDrop requires compatible devices with Wi-Fi/Bluetooth enabled.

## Screenshots
| Orbit Ring | File Share (AirDrop) | File Delete |
| --- | --- | --- |
| ![Orbit ring](photos/OrbitRing.png) | ![File share](photos/FileShare.png) | ![File delete](photos/FileDelete.png) |

| App Exit | Settings | Welcome |
| --- | --- | --- |
| ![App exit](photos/AppExit.png) | ![Settings](photos/Settings.png) | ![Welcome](photos/Welcome.png) |

## Usage
- Hold Option by default, or configure a double-tap-and-hold gesture or a custom shortcut. An F key on its own keeps Orbit open until you choose a card or dismiss it.
- Move the pointer towards a card to select it, however far beyond the ring. Move it back to the center to select nothing.
- Release the trigger modifier, click a card or press Enter to confirm. Esc cancels the selection.
- Cmd+Tab starts with the most recently used eligible app. Tab, the arrow keys and initials work across pages. Numbers 1–9 select a card on the current page.
- Scroll with two fingers or the mouse wheel to move between cards one at a time.
- Open Settings from the Orbit menu bar icon or by reopening Orbit. Exclude apps or keep selected running apps available even without a window.
- Tap Shift to switch to the clipboard ring. Click to paste into the original app or press C to copy. This requires an officially signed Orbit and a running Deck with bridge protocol 2. Update Deck first if prompted.
- A card trembles when it reaches the vortex. Drag it back out before releasing to cancel. For files and clipboard items, release over AirDrop to share. Wait for the trash or delete label to remove the item instead.

## Tech Highlights
- SwiftUI + AppKit hybrid with a borderless NSPanel overlay across spaces.
- Global modifier long-press detection using event taps and Accessibility APIs.
- Custom arc layout with staggered spring animations for fan-out motion.
- Drag-and-drop pipeline with NSDragging, NSSharingService (AirDrop), and FileManager.
- Metal shaders draw the vortex and pull the card into a spiral. Reduce Motion keeps the vortex still and fades out the card.

## Support Orbit

<p align="center">
  <strong>If Orbit helps your workflow, you can support development here:</strong>
</p>

<p align="center">
  <a href="https://ko-fi.com/yuzeguitar">
    <img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Ko--fi-FF5E5B?style=for-the-badge&logo=kofi&logoColor=white" alt="Buy Me a Coffee on Ko-fi">
  </a>
</p>

<p align="center">
  Ko-fi is for international supporters.
</p>

<p align="center">
  For supporters in mainland China, you can also use WeChat Pay / Alipay (QR code below).
</p>

<p align="center">
  <img src="photos/buy_me_a_coffee.jpg" alt="WeChat Pay and Alipay QR code" width="320">
</p>

## Contributing
Issues and PRs are welcome. Please keep PRs focused and describe the behavior clearly.
Code and other contributions are accepted under the [Orbit Contributor License Agreement](CLA.md).

## License

The Orbit source is available under the [PolyForm Strict License 1.0.0 with Additional Terms](LICENSE).

- You may read, build and run Orbit for noncommercial purposes and make changes for use on devices you control.
- Redistribution of source or builds and commercial use are prohibited. Changes may be submitted to the official repository under the contributor agreement above.
- Model training, evaluation and related dataset creation are prohibited. See the [AI Usage Policy](AI_USAGE.md) for permitted AI-assisted uses.

Questions or licensing inquiries → orbit@deckclip.app

## 中文说明
Orbit 是一款原生的菜单栏效率工具：长按修饰键即可在鼠标附近展开应用环，
快速切换、管理应用，并支持文件拖拽分享/删除。应用、文件和剪贴板数据只在本地处理，
Orbit 唯一会主动发起的联网是检查更新，大约每天一次，失败时每小时重试，可以在设置中关闭。
检查时先访问转发 GitHub 发布信息的 `orbit-update-proxy.deckclip.app` 和 `orbit-update-proxy-cn.deckclip.app`，都不通时再直连 GitHub。

### 功能特点
- 环形应用切换器：在鼠标附近展示正在运行的应用，一键切换。
- 长按修饰键触发（默认 Option ⌥），可在设置中自定义。
- 支持键盘导航：Tab/方向键、数字 1-9、首字母循环定位。
- 把应用拖入中心旋涡，松手后请求正常退出。
- 把文件放到应用上即可用它打开，放到 AirDrop 上可以共享，继续停留会显示“移到废纸篓”。
- 剪贴板环：中央预览选中的条目，由 [Deck](https://deckclip.app) 提供历史记录。
- 切换卡片、把卡片拖到中心时，触控板会轻震反馈。
- 可调卡片尺寸/材质，支持开机自启动与菜单栏控制。
- 内置更新，只安装由同一开发者签名的版本。

### 安装方式
### 手动下载
从 [Releases](https://github.com/yuzeguitarist/Orbit/releases) 下载最新 `.dmg`。

### Homebrew (coming)
```bash
brew install --cask orbit
```

### 源码
用 Xcode 打开 `Orbit.xcodeproj` 即可构建。若缺少 Metal 编译器，请在 Xcode 设置的 Components 中安装 Metal Toolchain。

### 安装
1) 从 Releases 下载最新 `.dmg`。
2) 打开 DMG，将 `Orbit.app` 拖入 Applications。
3) 打开 Orbit。应用已使用 Developer ID 签名并通过 Apple 公证，可以直接打开。
4) 权限: 在 System Settings -> Privacy & Security 授予 Accessibility
   (如提示 Input Monitoring 也请授权)，授权后切换回其他应用，Orbit 会重新尝试监听。
5) 从 1.6 或更早版本升级: Orbit 使用了新的签名，请在 System Settings -> Privacy & Security ->
   Accessibility 中用 "-" 删除旧的 Orbit，再重新添加。
6) 卸载: 退出 Orbit，删除 `Applications/Orbit.app`。如需清除数据，删除
   `~/Library/Containers/com.yuzeguitar.Orbit` 和 `~/Library/Preferences/com.yuzeguitar.Orbit.plist`。

### 运行要求
- macOS 14.6 (Sonoma) 或更高版本。
- 需要授予 Accessibility 权限以启用全局快捷键。
- AirDrop 需要兼容设备并开启 Wi-Fi/蓝牙。

### 使用方式
- 默认长按 Option 呼出圆环。也可以设置双击后按住修饰键，或录制自定义快捷键。单独绑定 F 功能键时，松手后圆环会保持打开。
- 朝卡片的方向移动指针即可选中，移到圆环外也有效。移回中心则取消选择。
- 松开触发修饰键、点击卡片或按 Enter 确认。按 Esc 取消选择。
- Cmd+Tab 首选最近使用的可切换应用。Tab、方向键和首字母可跨页选择，数字 1–9 对应当前页的卡片。
- 双指滑动或滚动滚轮，可逐张切换卡片。
- 点击菜单栏的 Orbit 图标或重新打开 Orbit 即可进入设置。可以排除应用，也可以让指定的运行中应用在没有窗口时仍然显示。
- 轻按 Shift 切到剪贴板环，点击卡片粘贴到原应用，按 C 只复制。需要使用官方签名的 Orbit，并运行支持桥接协议 2 的 Deck。遇到更新提示时请先更新 Deck。
- 卡片进入旋涡后会轻颤，松手前拖回外圈可取消。开启“减弱动态效果”后，旋涡静止，卡片淡出。文件和剪贴板条目可在 AirDrop 提示出现时松手共享，继续停留至显示“移到废纸篓”或“删除”后松手才会执行对应操作。

## 支持作者

<p align="center">
  <strong>如果 Orbit 对你有帮助，欢迎通过下面方式支持持续开发：</strong>
</p>

<p align="center">
  <img src="photos/buy_me_a_coffee.jpg" alt="微信/支付宝赞助收款码" width="420">
</p>

<p align="center">
  可使用微信 / 支付宝扫码赞助。
</p>

<p align="center">
  <a href="https://ko-fi.com/yuzeguitar">
    <img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Ko--fi-FF5E5B?style=for-the-badge&logo=kofi&logoColor=white" alt="Ko-fi 赞助">
  </a>
</p>

<p align="center">
  海外用户可使用 Ko-fi 赞助。
</p>

## 许可证

Orbit 源码采用 [PolyForm Strict License 1.0.0 及附加条款](LICENSE) 授权。

- 可以为非商业目的阅读、构建和运行 Orbit，也可以修改后在你控制的设备上使用。
- 禁止商业使用和重新分发源码或构建产物。可以按 [Orbit 贡献者许可协议](CLA.md) 向官方仓库提交修改。
- 禁止用于模型训练、评估及为此创建数据集。允许的 AI 辅助用途见 [AI 使用政策](AI_USAGE.md)。

如有疑问或授权需求，请联系：orbit@deckclip.app

## 支持
- 报告 Bug: https://github.com/yuzeguitarist/Orbit/issues/new?template=bug_report.md
- 功能建议: https://github.com/yuzeguitarist/Orbit/issues/new?template=feature_request.md
- 讨论区: https://github.com/yuzeguitarist/Orbit/discussions

<p align="center">
  Made by <a href="https://github.com/yuzeguitarist">Yuze Pan (潘禹泽)</a>
</p>
