# 链接解析下载器 · iOS 版（LinkDL）

[原项目 MoyerZhang-Claude/link-downloader](https://github.com/MoyerZhang-Claude/link-downloader) 的 iOS 移植版本：粘贴分享链接，解析出视频 / 音频的真实直链，选择清晰度后下载，自动合并音视频并保存到相册。

- 前端：SwiftUI（iOS 16.0+，iPhone / iPad 通用）
- 解析内核：内嵌 **CPython 3.14**（[beeware/Python-Apple-support](https://github.com/beeware/Python-Apple-support) 的 `Python.xcframework`，3.14-b15）+ **yt-dlp 2026.12.12**
- 下载 / 合并 / 相册：原生 `URLSession`、`AVFoundation`（`AVMutableComposition` + `AVAssetExportSession`）、`PhotoKit`
- 构建：GitHub Actions（`macos-15`）自动产出**未签名 `.ipa`**

> 本仓库是 GPL-3.0 衍生作品，遵循 GPL-3.0 协议开源，详见文末「许可与致谢」。

---

## 功能

- 粘贴视频链接或整段分享文案（自动提取链接；单独粘贴 B 站 BV 号也能识别）
- 支持 yt-dlp 能解析的数千个站点（B 站、YouTube、抖音、微博、小红书等），解析结果直接复用 yt-dlp 的格式列表
- 三种下载方式：
  - **音视频合一**直链：下载完即可播放
  - **分轨自动合并**：画面（H.264 / H.265 的 MP4）与声音（m4a / aac）分开下载，再用系统 AVFoundation 合并成一个 MP4
  - **仅音频**：下载 m4a 等音频文件
- 下载进度、速度、取消 / 重试；多任务同时下载
- 下载完成后：
  - 文件保存到「文件」App → 我的 iPhone → 链接解析下载器 → `Downloads`
  - 视频可自动存入系统相册（可在设置里关闭，也可手动单独保存）
- 播放列表（合集）识别：列出条目，点选后再解析单个视频
- 解析历史、已完成下载记录（重启后仍可分享 / 存相册 / 删除）
- 内置诊断页：查看内嵌 Python、yt-dlp、OpenSSL、CA 证书、提取器数量

## 仓库结构

```
.github/workflows/build-ipa.yml   GitHub Actions：拉依赖 → 生成图标/工程 → 构建 → 打包 IPA → 模拟器自检
ios/
  project.yml                     XcodeGen 工程描述（目标、Info.plist、构建设置、Python 安装脚本阶段）
  LinkDL/                         SwiftUI 应用源码
    LinkDLApp.swift               入口
    AppStore.swift                解析状态、历史、诊断
    DownloadManager.swift         下载队列、进度、合并调度、记录持久化
    PythonBridge.swift            Swift ↔ 内嵌 CPython 桥（通过 python_bridge.c）
    python_bridge.c / .h          初始化 CPython 3.14 并调用 ld_ios.py
    MediaMerger.swift             AVFoundation 合并音视频
    PhotoSaver.swift              PhotoKit 保存相册
    Models.swift / Theme.swift / Components.swift
    HomeView.swift / ResultViews.swift / DownloadsView.swift / HistoryView.swift / SettingsView.swift
    SelfTestView.swift            --selftest 启动参数：模拟器自检模式（CI 用）
    Assets.xcassets               图标（构建时由脚本生成）与颜色
  app/
    ld_ios.py                     iOS 端 Python 桥：parse() / ping()，返回 JSON
  scripts/
    prepare.sh                    下载 Python.xcframework、yt-dlp、certifi CA 证书
    make_icon.py                  纯 Python 生成全套 AppIcon PNG
    install_python.sh             Xcode 构建脚本：把标准库、App 代码、扩展 framework 装进 .app
tools/
  dev_test.py                     本地开发调试：不打包 App，直接调用 ld_ios.py 验证解析
```

> `ios/Python.xcframework`、`ios/app/yt_dlp`、`ios/app/certifi`、`ios/LinkDL.xcodeproj` 和图标 PNG 都是**生成物**，不入库，由 `prepare.sh` / `make_icon.py` / `xcodegen` 生成。

## 获取 IPA（GitHub Actions）

1. **直接下载**（main 分支每次构建成功后自动更新的滚动 Release）：
   - 发布页：<https://github.com/yiwusanba/jiangjieshi-ios/releases/latest>
   - 直链：<https://github.com/yiwusanba/jiangjieshi-ios/releases/latest/download/LinkDL-1.0.0-unsigned.ipa>
   - 校验值：`LinkDL-1.0.0-unsigned.ipa` 旁边的 `SHA256SUMS.txt`
2. 也可以打开仓库的 **Actions → Build IPA**，选择最近一次成功的运行，在页面底部 **Artifacts** 下载 `LinkDL-ipa`。
3. 推送 `v*` 标签（例如 `v1.0.0`）时，工作流还会自动创建 GitHub Release 并附上 IPA。

工作流做的事情：

1. `ios/scripts/prepare.sh`：下载 Python-Apple-support `3.14-b15`、yt-dlp `2026.12.12`、certifi CA 证书
2. `ios/scripts/make_icon.py`：生成 AppIcon
3. `xcodegen generate`：生成 `LinkDL.xcodeproj`
4. `xcodebuild` Release（`iphoneos`，`CODE_SIGNING_ALLOWED=NO`）构建未签名 App
5. 检查 App 包内 Python 运行时 / yt-dlp / 证书是否齐全，打包成 `Payload/LinkDL.app` 的未签名 IPA 并上传
6. 在 iOS 模拟器里安装并运行自检（`--selftest`）：启动内嵌 Python、导入 yt-dlp、尝试解析一个 B 站视频，输出 `LD_SELFTEST_RESULT: PASS/FAIL`（这一步失败不影响已产出的 IPA）

## 安装未签名 IPA

`.ipa` **没有签名**，不能直接装到真机，需要用自己的 Apple ID 重签：

- **Sideloadly**（Windows / macOS）：把 IPA 拖进去，填 Apple ID，连接设备后 Start
- **AltStore / SideStore**：通过 AltServer 安装并自动续签
- **爱思助手**：工具箱 → IPA 签名 / 自签安装
- 有 Mac + Xcode 的话，也可用 `ios/` 下的工程改 Bundle ID 与 Team 后直接真机运行

注意：

- 免费 Apple ID 签名有效期 7 天，到期需重新签名；开发者账号为 1 年
- 应用最低要求 **iOS 16.0**
- 首次保存到相册时会请求「添加照片」权限；文件可在「文件」App 的「我的 iPhone → 链接解析下载器」中找到

## 本地构建（macOS）

需要 Xcode 15+、XcodeGen、Python 3.9+（仅用于生成图标和准备依赖）：

```bash
# 1. 准备依赖（Python.xcframework / yt-dlp / certifi）
bash ios/scripts/prepare.sh

# 2. 生成图标
python3 ios/scripts/make_icon.py

# 3. 生成 Xcode 工程
cd ios
xcodegen generate

# 4. 真机未签名构建
xcodebuild -project LinkDL.xcodeproj -scheme LinkDL -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

模拟器自检（验证内嵌 Python 是否工作）：

```bash
xcrun simctl boot "iPhone 16" || true
xcrun simctl install booted ios/build/sim/Build/Products/Debug-iphonesimulator/LinkDL.app
xcrun simctl launch --console booted com.videodl.ios --selftest
```

本地只调 Python 解析逻辑、不构建 App：

```bash
# 先执行 bash ios/scripts/prepare.sh 准备好 ios/app/yt_dlp 与 ios/app/certifi
python3 tools/dev_test.py "https://www.bilibili.com/video/BV1GJ411x7h7"
```

## 工作原理

```
SwiftUI (输入链接)
   │  PythonBridge.call("parse", text)
   ▼
python_bridge.c ── PyGILState_Ensure → import ld_ios → ld_ios.parse(text)
   │                                   └─ 初始化时设 PYTHONHOME、SSL_CERT_FILE，搜索路径 = stdlib + lib-dynload + app
   ▼
ld_ios.py ── yt-dlp extract_info(download=False)
   │  整理格式：音视频合一 / 「画面+声音」自动合并 / 仅音频；错误转成中文提示
   ▼
JSON ── Swift Codable (ParseResponse / MediaFormat)
   │
   ▼
DownloadManager（URLSession 原生下载，带 http_headers）
   ├─ transport == "direct" → 直接移动到 Documents/Downloads
   └─ transport == "merge"  → 先下载画面，再下载声音 → MediaMerger（AVAssetExportSession）→ MP4
                                   │
                                   └─ 完成后写 CompletedRecord；若开启「自动保存到相册」→ PhotoSaver → PHPhotoLibrary
```

关于内嵌 Python 运行时：

- `Python.xcframework` 只提供 Python.framework 本体；标准库、`lib-dynload` 里的 `.so` 由 `install_python.sh` 在构建阶段装进 `.app`：
  - 标准库 → `.app/python/lib/python3.14`
  - 扩展模块（`*.so`）→ 只能以动态库形式加载，逐个转成 `.app/Frameworks/<模块名>.framework`，原位置留 `.fwork` 占位文件（与官方 briefcase-iOS-Xcode-template / testbed 一致）
- 这个脚本挂在 XcodeGen 的 `preBuildScripts`，在 `Embed Frameworks` 与最终签名之前执行
- Python-Apple-support 的 OpenSSL 没有内置根证书，所以 App 内打包了 certifi 的 `cacert.pem` 并设置 `SSL_CERT_FILE`，保证 HTTPS 访问正常

## 已知限制

- **不支持在 App 内登录网站**：需要登录 / 会员 / 验证码的内容无法解析（与安卓版相同的取舍）
- **高清分轨限制**：设备端只合并 H.264 / H.265 的 MP4 系画面 + m4a / aac 声音。B 站 1080P+ 常见的 VP9 / AV1 分轨、以及 YouTube 的高清 VP9 / AV1 画面无法在设备上合并，界面会给出提示并只列出可用选项
- **不支持 m3u8 / DASH 分片流媒体、直播录制**
- 下载需要保持 App 在前台；未实现后台传输
- 未签名 IPA 必须重签后安装，且免费账号 7 天过期
- 不包含广告、不做任何绕过付费 / 版权保护的功能

## 免责声明

本应用仅供学习、研究与个人备份使用，与任何视频平台无关。请遵守你所在地区的法律法规以及各平台的服务条款，仅下载你有权保存的内容。因使用本软件产生的一切后果由使用者自行承担。

## 许可与致谢

- 本项目遵循 **GNU General Public License v3.0**（见 [LICENSE](LICENSE)），是以下项目的衍生作品：
  - [MoyerZhang-Claude/link-downloader](https://github.com/MoyerZhang-Claude/link-downloader)（GPL-3.0）——功能设计与解析逻辑来源
- [yt-dlp](https://github.com/yt-dlp/yt-dlp)（Unlicense）——解析内核
- [Python-Apple-support](https://github.com/beeware/Python-Apple-support)（BSD-3-Clause）——iOS 版 CPython 3.14 运行时，基于 [Python](https://www.python.org/)（PSF License）
- [certifi](https://github.com/certifi/python-certifi)（MPL-2.0）——CA 证书包
