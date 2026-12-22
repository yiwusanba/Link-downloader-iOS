# 链接解析下载器 · iOS 版（LinkDL）

[原项目 MoyerZhang-Claude/link-downloader](https://github.com/MoyerZhang-Claude/link-downloader) 的 iOS 移植版本：粘贴分享链接，解析出视频 / 音频的真实直链或图文作品的图片，选择清晰度后下载，自动合并音视频并保存到相册。

- 前端：SwiftUI（iOS 16.0+，iPhone / iPad 通用）
- 解析内核：内嵌 **CPython 3.14**（[beeware/Python-Apple-support](https://github.com/beeware/Python-Apple-support) 的 `Python.xcframework`，3.14-b15）+ **yt-dlp 2026.12.12**
- 下载 / 合并 / 相册：原生 `URLSession`、`AVFoundation`（`AVMutableComposition` + `AVAssetExportSession`）、`PhotoKit`
- 构建：GitHub Actions（`macos-15`）自动产出**未签名 `.ipa`**

> 本仓库是 GPL-3.0 衍生作品，遵循 GPL-3.0 协议开源，详见文末「许可与致谢」。

---

## 功能

- 粘贴视频链接或整段分享文案（自动提取链接；单独粘贴 B 站 BV 号或 **av 号**（如 `av170001`）也能识别；号码不存在时会提示检查是否输入正确）
- 支持 yt-dlp 能解析的数千个站点（B 站、YouTube、抖音、微博、小红书等），解析结果直接复用 yt-dlp 的格式列表
- 三种下载方式：
  - **音视频合一**直链：下载完即可播放
  - **分轨自动合并**：画面（H.264 / H.265 的 MP4）与声音（m4a / aac）分开下载，再用系统 AVFoundation 合并成一个 MP4
  - **仅音频**：下载 m4a 等音频文件
- 选择画质时显示每个格式**预计占用的存储空间**（`占用约 66.6 MB`；由真实文件大小或码率×时长估算，估算值带「约」）
- 下载进度、速度、**平滑后的预计剩余时间**（8 秒滑动平均 + 自适应平滑，按 5 秒 / 15 秒 / 1 分钟粒度显示，避免数值乱跳）、取消 / 重试；多任务同时下载
- 下载完成后：
  - 文件保存到「文件」App → 我的 iPhone → 链接解析下载器 → `Downloads`
  - 视频可自动存入系统相册（可在设置里关闭，也可手动单独保存）
- 播放列表（合集）识别：列出条目，点选后再解析单个视频
- 图文作品（抖音图文）：展示图片预览网格，可一键下载全部无水印图片（每张一个下载任务，存相册时 WebP 自动转 JPEG），并可单独下载背景音乐
- 解析历史、已完成下载记录（重启后仍可分享 / 存相册 / 删除）
- 内置诊断页：查看内嵌 Python、yt-dlp、OpenSSL、CA 证书、提取器数量
- **登录与 Cookie**（设置 → 登录与 Cookie）：
  - 应用内网页登录：抖音、YouTube、哔哩哔哩、X、TikTok，**默认强制使用桌面版（PC）网页**（桌面 Safari UA + 桌面排版），也能按需一键切回手机版；登录后一键保存 Cookie 只存在本机
  - 导入电脑浏览器导出的 `cookies.txt`（Netscape 格式）：从「文件」选择，或直接粘贴文本
  - 解析时 Cookie 自动交给 yt-dlp（有 YouTube 登录 Cookie 时自动切换到已登录客户端），下载媒体时按域名自动补 `Cookie` 请求头
  - 解析失败若是「需要登录 / 人机验证」，失败卡片上会直接出现「去登录 / 导入 Cookie」按钮
- **抖音免登录解析**：`www.douyin.com/video/…`、`www.douyin.com/note/…`、`v.douyin.com` 短链、`modal_id=…` 链接优先走内置的分享页解析：视频直接列出 **无水印 1080P / 720P / 540P** 直链（失败时回退 yt-dlp）；**图文作品**会识别为图文（不再误判成视频），可预览并一键下载全部 **无水印图片**（WebP 原图，保存相册时自动转成 JPEG），还能单独下载**背景音乐**（MP3）

## 抖音无需登录，YouTube 需要 Cookie

| 平台 | 需要登录吗 | 说明 |
| --- | --- | --- |
| 抖音 | 不需要 | 公开视频与图文走内置分享页解析（读取 `iesdouyin.com/share/video/<id>/` 的 `_ROUTER_DATA`），不需要 Cookie、不依赖签名接口；图文作品会识别 `images` 图片列表（无水印 WebP）与 `video.play_addr.uri` 里的背景音乐 MP3 |
| YouTube | 视情况 | 公开视频一般可直接解析；若提示「需要登录或人机验证」（共享代理 IP 常见），到「设置 → 登录与 Cookie」保存登录状态 |
| 哔哩哔哩 / X / TikTok | 部分内容 | 会员、年龄限制或仅登录可见的内容，登录后解析 |

### 两种保存登录状态的方式

1. **应用内登录**（推荐给抖音、哔哩哔哩、X、TikTok）
   「设置 → 登录与 Cookie」→ 点平台 → 在内置网页里登录 → 点右上角「保存登录状态」。
   内置网页**默认强制桌面版（PC）网页**（`WKWebView` 设置桌面版 Safari 的 `customUserAgent` 与桌面排版模式），网站会返回电脑版页面，兼容只支持 PC 版登录的站点；如果某个网站只支持手机版，可以在页面顶部点「改用手机版」切换。内置网页使用临时数据存储，保存后只把 Cookie 写入本机的 `cookies.json`。
2. **导入 `cookies.txt`**（推荐给 YouTube）
   Google 经常禁止 App 内置网页登录（提示「此浏览器或应用可能不安全」，强制桌面版也无法绕过）。在电脑浏览器安装
   「Get cookies.txt LOCALLY」扩展 → 登录 <https://www.youtube.com> → 导出 `cookies.txt` →
   传到手机（微信 / 隔空投送 / iCloud 云盘）→ 在「登录与 Cookie」里从「文件」导入，或复制内容后粘贴导入。

> Cookie 只保存在本机 `Application Support/LinkDL/cookies.json`，不会上传。点「清除全部登录状态」可随时删除。
> 登录 Cookie 有效期由平台决定（YouTube 的登录状态通常可维持较长时间）；过期后重新保存即可。

## 仓库结构

```
.github/workflows/build-ipa.yml   GitHub Actions：拉依赖 → 生成图标/工程 → 构建 → 打包 IPA → 模拟器自检
CHANGELOG.md                      每个版本的更新公告（Release 正文来源）
ios/
  project.yml                     XcodeGen 工程描述（目标、Info.plist、构建设置、Python 安装脚本阶段）
  LinkDL/                         SwiftUI 应用源码
    LinkDLApp.swift               入口
    AppStore.swift                解析状态、历史、诊断
    DownloadManager.swift         下载队列、进度、合并调度、记录持久化
    PythonBridge.swift            Swift ↔ 内嵌 CPython 桥（通过 python_bridge.c）
    CookieVault.swift             登录 Cookie 仓库：Netscape 解析 / 导出、持久化、按域名匹配 Cookie 头
    LoginView.swift               登录与 Cookie 页面、应用内 WKWebView 登录（强制桌面版 PC 网页）、粘贴导入
    python_bridge.c / .h          初始化 CPython 3.14 并调用 ld_ios.py
    MediaMerger.swift             AVFoundation 合并音视频
    PhotoSaver.swift              PhotoKit 保存相册（视频 / 图片，WebP 图片自动转 JPEG）
    Models.swift / Theme.swift / Components.swift
    HomeView.swift / ResultViews.swift / DownloadsView.swift / HistoryView.swift / SettingsView.swift
    SelfTestView.swift            --selftest 启动参数：模拟器自检模式（CI 用）
    Assets.xcassets               图标（构建时由脚本生成）与颜色
  app/
    ld_ios.py                     iOS 端 Python 桥：parse() / ping() / selftest() / set_cookies()，返回 JSON
  scripts/
    prepare.sh                    下载 Python.xcframework、yt-dlp、certifi CA 证书
    make_icon.py                  纯 Python 生成全套 AppIcon PNG
    install_python.sh             Xcode 构建脚本：把标准库、App 代码、扩展 framework 装进 .app
tools/
  dev_test.py                     本地开发调试：不打包 App，直接调用 ld_ios.py 验证解析
```

> `ios/Python.xcframework`、`ios/app/yt_dlp`、`ios/app/certifi`、`ios/LinkDL.xcodeproj` 和图标 PNG 都是**生成物**，不入库，由 `prepare.sh` / `make_icon.py` / `xcodegen` 生成。

## 获取 IPA（GitHub Actions）

1. **直接下载**（main 分支每次构建成功后都会自动上传到 Releases）：
   - 发布页：<https://github.com/yiwusanba/Link-downloader-iOS/releases/latest>
   - 直链：<https://github.com/yiwusanba/Link-downloader-iOS/releases/latest/download/LinkDL-1.0.9-unsigned.ipa>
   - 校验值：`LinkDL-1.0.9-unsigned.ipa` 旁边的 `SHA256SUMS.txt`
   - 每次构建会同时发布两个 Release：带版本号的 **`v1.0.9`**（历史版本可回看下载）和滚动的 **`latest-build`**（始终指向最新一次构建）
2. 也可以打开仓库的 **Actions → Build IPA**，选择最近一次成功的运行，在页面底部 **Artifacts** 下载 `LinkDL-ipa`。
3. 推送 `v*` 标签（例如 `v1.0.9`）时，工作流也会自动创建/更新对应的 GitHub Release 并附上 IPA。

工作流做的事情：

1. 校验 `ios/project.yml` 里的版本号与工作流 `VERSION` 一致（不一致会直接报错）
2. `ios/scripts/prepare.sh`：下载 Python-Apple-support `3.14-b15`、yt-dlp `2026.12.12`、certifi CA 证书
3. `ios/scripts/make_icon.py`：生成 AppIcon
4. `xcodegen generate`：生成 `LinkDL.xcodeproj`
5. `xcodebuild` Release（`iphoneos`，`CODE_SIGNING_ALLOWED=NO`）构建未签名 App
6. 检查 App 包内 Python 运行时 / yt-dlp / 证书是否齐全，打包成 `Payload/LinkDL.app` 的未签名 IPA 并上传 Artifact、发布到 Releases（`v1.0.9` + `latest-build`）
7. 在 iOS 模拟器里安装并运行自检（`--selftest`）：启动内嵌 Python、导入 yt-dlp、离线验证格式分类（X/Twitter 直链、分轨合并、抖音视频与图文合成数据）、B 站 BV 号 / av 号识别、格式文件大小字段、Cookie 仓库与 yt-dlp 读取 `cookiefile`，输出 `LD_SELFTEST_RESULT: PASS/FAIL`（这一步失败不影响已产出的 IPA）

> Release 的正文只放 `CHANGELOG.md` 里当前版本的「更新公告」小节（不再附带提交号、Bundle ID 等模板信息）。发版前先在 `CHANGELOG.md` 添加对应版本小节，否则版本校验会直接报错。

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
python3 tools/dev_test.py "av170001"
```

## 工作原理

```
SwiftUI (输入链接)
   │  PythonBridge.parse(text)：先把 CookieVault 的 Cookie 写成临时 cookies.txt → ld_ios.set_cookies(path)
   ▼
python_bridge.c ── PyGILState_Ensure → import ld_ios → ld_ios.parse(text)
   │                                   └─ 初始化时设 PYTHONHOME、SSL_CERT_FILE，搜索路径 = stdlib + lib-dynload + app
   ▼
ld_ios.py ── 抖音链接 → 分享页解析（iesdouyin.com/share/video/<id>/ 的 _ROUTER_DATA）
   │           ├─ 视频 → aweme/v1/play 无水印直链（1080P / 720P / 540P）
   │           └─ 图文（images 非空）→ 无水印 WebP 图片列表 + video.play_addr.uri 里的背景音乐 MP3
   │         └─ 其他链接 → yt-dlp extract_info(download=False)，opts 里带 cookiefile（如有 Cookie）
   │  输入提取：链接 / 单独粘贴的 B 站 BV 号或 av 号（av170001 → https://www.bilibili.com/video/av170001）
   │  整理格式：音视频合一 / 「画面+声音」自动合并 / 仅音频；返回 filesize / approx 供界面展示占用空间；错误转成中文提示（need_login 标记需要登录）
   ▼
JSON ── Swift Codable (ParseResponse / MediaFormat)
   │
   ▼
DownloadManager（URLSession 原生下载，带 http_headers；无 Cookie 头时按域名补 CookieVault 的 Cookie）
   ├─ transport == "direct" → 直接移动到 Documents/Downloads
   ├─ kind == "photo"（图文）→ 每张图片一个任务存入 Documents/Downloads；存相册时 WebP 转 JPEG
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

- **登录有前提**：应用内登录已强制使用桌面版（PC）网页，但 YouTube 等 Google 系服务仍可能检测到内置网页而拒绝登录（需改用导入 `cookies.txt`），部分账号还会触发人机验证 / PO Token 检查；共享代理 IP 被风控时即使有 Cookie 也可能失败。抖音已内置免登录分享页解析（视频与图文都支持），但私密、仅好友可见的作品不支持
- **高清分轨限制**：设备端只合并 H.264 / H.265 的 MP4 系画面 + m4a / aac 声音。B 站 1080P+ 常见的 VP9 / AV1 分轨、以及 YouTube 的高清 VP9 / AV1 画面无法在设备上合并，界面会给出提示并只列出可用选项
- **不支持 m3u8 / DASH 分片流媒体、直播录制**
- **文件大小是估算值**：画质列表里的「占用约 X MB」多数由 yt-dlp 的 `filesize` / `filesize_approx` 或「码率 × 时长」得出，下载时界面会用服务器返回的真实 Content-Length 修正进度和剩余时间；个别平台提取器没有给出码率时显示「大小未知」
- **下载需要保持 App 在前台**；未实现后台传输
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
