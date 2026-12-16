# Ambient Studio (`agy-ambient`)

面向 **Google Antigravity 2.0** 的零侵入桌面输入框粒子特效、主题边框特效与原生全屏待机画布套件（原生鼠标穿透悬浮伴侣 + 官方 SEP-1865 MCP App 插件），原生提供 **macOS (`arm64`)** 与 **Windows 10/11 (`x64`)** 两个独立版本。

> **零侵入设计原则**：绝不修改 Antigravity 客户端本体或 `app.asar`，不破坏应用签名与登录态，不探测未公开调试端口，也不在聊天文字上方悬浮遮挡式底图。

## 两个平台版本一览

| 维度 | macOS 版 (`arm64`) | Windows 版 (`x64`) |
| :--- | :--- | :--- |
| **源码目录** | [`overlay/macos/`](overlay/macos) + [`scripts/macos/`](scripts/macos) | [`overlay/windows/`](overlay/windows) + [`scripts/windows/`](scripts/windows) |
| **GitHub Release 预编译包** | `agy-ambient-v2.4.0-macos-arm64.tar.gz` / `.zip`（已发布） | `agy-ambient-v2.4.0-windows-x64.zip`（已通过 GitHub Actions MSVC x64 编译与 4/4 测试发布） |
| **原生悬浮内核** | Swift + AppKit + CoreGraphics (`AmbientOverlay.app`, ~527 KB) | Win32 C++17 + Direct2D + `UpdateLayeredWindow` (`agy-ambient-overlay.exe`, ~500 KB，静态 `/MT` 零运行库依赖) |
| **输入框精准锁定** | macOS 辅助功能 (`AXUIElement` + `AXObserver`)，直连继承 Antigravity 授权 | Windows UI Automation (`IUIAutomation`)，**开箱即用、免额外系统隐私授权** |
| **窗口防压底与穿透** | WindowServer `cgLayer = 1` (`normal + 1`) + `ignoresMouseEvents` | `WS_EX_LAYERED \| TRANSPARENT \| NOACTIVATE \| TOPMOST` + `SetWinEventHook` + `PerMonitorV2` DPI |
| **系统适配** | macOS 13+ Apple Silicon、系统深浅色与 Reduce Motion | Windows 10/11 x64、高分屏缩放、`AppsUseLightTheme` 深浅色与系统动画设置 |
| **共享插件层** | 共同使用 [`shared/config.js`](shared/config.js)、[`plugin/server.js`](plugin/server.js) 与 [`plugin/ui/studio.html`](plugin/ui/studio.html) | 同左（自动识别 `win32` / `darwin` 平台态） |

## 核心特性（双平台对等）

- **四套克制原生风季节预设 + 主题边框特效**
  - **冬日霜雪（`frost`）**：三层景深微雪、冰晶玻璃冻结边框、角落树枝状霜花与微型冰凌。
  - **樱吹雪（`sakura`）**：落樱飘落并沿输入框圆角上沿与边角真实层叠堆积；鼠标轻拂时微风吹散堆积花瓣起舞，再由新飘落花瓣缓缓补齐。
  - **夏夜萤火（`firefly`）**：暖金呼吸光晕边框、沿框停驻流萤（光标靠近轻盈惊起）与双轨游曳光尾。
  - **极简星尘（`stardust`）**：银蓝细丝边框、双星轨珠光流光与角落 4 芒星尘晶粒。
- **精准锁定输入框 & 绝不串屏**
  - 实时锁定 Antigravity 真实聊天输入框卡片，采用圆角硬裁切蒙版（左右 `10dp` · 上方 `18dp` · 下方 `8dp`），切至设置 / 插件 / Ambient Studio 等无聊天框页面或切换其他应用时立即清空并隐匿（零像素绘制）。
  - 多点防遮挡检测兼容中文输入法候选条，多行打字换行时平滑跟随输入框高度而不重置当前粒子与堆积樱瓣。
- **原生全屏「待机画布」独立页**
  - 内置 SEP-1865 MCP App 控制面板（侧边栏 `aux_pane` + 全局 `global` 视图），支持 4 套内置氛围底图与本地壁纸导入（PNG/JPG/WEBP/GIF/AVIF，上限 6 MiB），配合柔焦模糊、护眼压暗、极简光学时钟、季节粒子与沉浸隐藏——底图由原生 HTML/CSS 渲染于文字与时钟之下。

---

## 安装指南（按系统选择）

前置条件（双平台通用）：**Google Antigravity 2.0** + **Node.js ≥ 18**。

### macOS 版 (`arm64`)

#### 方式一：下载 GitHub Release 预编译包（免 `swiftc`）

前往 [Releases](https://github.com/LaKrymira/agy-ambient/releases) 下载 `agy-ambient-v2.4.0-macos-arm64.tar.gz`（或 `.zip`）：

```bash
tar -xzf agy-ambient-v2.4.0-macos-arm64.tar.gz
cd agy-ambient-v2.4.0-macos-arm64
./install-release.sh
```

#### 方式二：从源码编译安装（需要 Xcode Command Line Tools）

```bash
git clone https://github.com/LaKrymira/agy-ambient.git
cd agy-ambient
./scripts/macos/install.sh   # 或兼容入口 ./scripts/install.sh
```

- **打包归档**：`./scripts/macos/pack.sh`（输出至 `dist/`）
- **卸载**：`./scripts/macos/uninstall.sh`（加 `--purge-state` 连同本地配置一并移除）

---

### Windows 版 (`x64`)

#### 方式一：下载 GitHub Release 预编译包（推荐 · 免 C++ 编译器）

前往 [Releases](https://github.com/LaKrymira/agy-ambient/releases) 下载 `agy-ambient-v2.4.0-windows-x64.zip`，解压后在解压目录打开 PowerShell 执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-release.ps1
```

#### 方式二：从源码编译安装（需要 Visual Studio Build Tools C++ 桌面开发工具集）

在 PowerShell 中执行（`build.ps1` 会自动通过 `vswhere.exe` 定位并加载 Visual Studio x64 编译环境）：

```powershell
git clone https://github.com/LaKrymira/agy-ambient.git
cd agy-ambient
powershell -ExecutionPolicy Bypass -File .\scripts\windows\install.ps1
```

- **构建 Windows 预编译发布包**：`powershell -ExecutionPolicy Bypass -File .\scripts\windows\pack.ps1`（输出 `dist/agy-ambient-v2.4.0-windows-x64.zip` 及 `SHA256SUMS-windows.txt`）
- **卸载**：`powershell -ExecutionPolicy Bypass -File .\scripts\windows\uninstall.ps1`（加 `-PurgeState` 连同本地配置一并移除）
- **实时 UIA 诊断**：`& "$env:USERPROFILE\.gemini\config\plugins\agy-ambient\bin\agy-ambient-overlay.exe" --dump-uia`

---

### 在 Antigravity 中启用

1. 打开 Antigravity，在左侧栏 **Plugins → Ambient Studio** 或侧边栏 **`+` → Ambient Studio** 打开控制面板；
2. 点击 **启动悬浮特效**：
   - **macOS**：自动继承 Antigravity 辅助功能权限（如尚未勾选，按面板引导在「系统设置 → 隐私与安全性 → 辅助功能」勾选 **Antigravity** 即可）；
   - **Windows**：UI Automation 自动就绪，无需额外系统隐私授权；
3. 切换至顶栏 **待机画布** 标签页可设置自定义本地壁纸并开启沉浸待机画面。

## 项目结构

```text
agy-ambient/
├── overlay/
│   ├── macos/                         # macOS 原生 Swift 悬浮伴侣（AXUIElement + CoreGraphics）
│   │   ├── Sources/
│   │   │   ├── AccessibilityTracker.swift
│   │   │   ├── AppMain.swift
│   │   │   ├── Config.swift
│   │   │   ├── ParticleEngine.swift
│   │   │   └── WindowTracker.swift
│   │   └── build.sh
│   └── windows/                       # Windows 原生 Win32 C++17 悬浮伴侣（IUIAutomation + Direct2D）
│       ├── src/
│       │   ├── AppMain.cpp
│       │   ├── Config.hpp / Config.cpp
│       │   ├── ParticleEngine.hpp / ParticleEngine.cpp
│       │   ├── UIATracker.hpp / UIATracker.cpp
│       │   └── WindowTracker.hpp / WindowTracker.cpp
│       ├── app.manifest               # PerMonitorV2 高分屏清单
│       └── build.ps1                  # MSVC cl.exe 静态 /MT 编译脚本
├── shared/
│   └── config.js                      # 跨平台配置规范化、原子写入与本地底图安全编码
├── plugin/
│   ├── plugin.json                    # 官方插件清单（v2.4.0）
│   ├── mcp_config.json                # 通用 MCP Stdio 服务端声明（挂载为 agy-ambient_ui）
│   ├── server.js                      # 零依赖跨平台 Node.js MCP Server（darwin / win32 自动适配）
│   ├── ui/studio.html                 # 单文件 Apple 质感 MCP App（输入框特效工坊 + 原生全屏待机画布）
│   ├── assets/logo.svg                # 明暗双主题自适应矢量图标
│   ├── skills/ambient-effects/SKILL.md
│   └── README.md
├── scripts/
│   ├── macos/                         # macOS 安装 / 打包 / 卸载脚本
│   ├── windows/                       # Windows 安装 / 打包 / 卸载 PowerShell 脚本
│   └── install.sh / pack.sh / uninstall.sh  # macOS 兼容转发入口
├── tests/
│   ├── config.test.js                 # 共享配置与图片校验单测
│   └── server.test.js                 # 跨平台真实 stdio JSON-RPC 2.0 与原生伴侣启停端到端测试
├── .github/
│   └── workflows/
│       └── ci-release.yml             # GitHub Actions 双平台 CI（macos-latest + windows-latest）与自动 Release 发布
├── LICENSE                            # MIT License
└── README.md
```

## 开源协议

基于 [MIT License](LICENSE) 开源。

## 更新记录

### 2026-12-16（v2.4.0 补齐 Windows x64 预编译版与双平台 GitHub Actions CI/Release）
- **更新内容**：
  1. **新增双平台 GitHub Actions 构建与发布流水线（`.github/workflows/ci-release.yml`）**：并行在 `macos-latest` (`arm64`) 与 `windows-latest` (`x64`) 上编译、运行 4/4 全量集成测试、打包预编译归档、并对免编译安装脚本（`install-release.sh` / `install-release.ps1`）执行独立目录端到端冒烟验收；推送 `v*` 标签时自动合并统一 `SHA256SUMS.txt` 并更新 GitHub Release。
  2. **修复 Windows 实机 CI 暴露的编译与 COM 生命周期问题**：闭合 `AppMain.cpp` 匿名命名空间花括号并在 `Config.hpp` 中保护 `NOMINMAX`/`WIN32_LEAN_AND_MEAN` 宏重定义，实现 MSVC `/W4` **0 警告 0 报错** 编译出 `500 KB` 静态 `/MT` `agy-ambient-overlay.exe`；引入 RAII `ComMtaScope` 修复 `UIATracker.cpp` 中 `CoUninitialize()` 早于 `ComPtr<IUIAutomation>` 释放导致 `--self-check` 退出访问冲突（`0xC0000005`）的缺陷。
  3. **加固 Windows 构建与安装脚本并发布双平台 Release `v2.4.0`**：`overlay/windows/build.ps1` 新增 `vswhere.exe` + `Enter-VsDevShell` 自动定位 VS x64 工具链并修复 `/Fo:` 含空格路径尾斜杠转义；`scripts/windows/{install,pack,uninstall}.ps1` 改用空安全的 PID 读取与原生无 BOM UTF-8 `mcp_config.json` 写入；清理 `tests/server.test.js` 请求超时定时器句柄（测试耗时由 12.5s 降至 <0.7s）；正式补齐并发布 `agy-ambient-v2.4.0-windows-x64.zip` 至 GitHub Release `v2.4.0`。
- **实现方法或所使用的工具**：
  - 使用 GitHub Actions `windows-latest`（MSVC `cl.exe /std:c++17 /O2 /MT /W4` + `mt.exe` + Windows PowerShell 5.1）与 `macos-latest`（Swift + `codesign`）完成双平台自动化编译、4/4 `node --test` 集成测试、`--self-check` 与免编译安装器实测验收；
  - 使用 `git` 与 GitHub CLI（`gh run view`、`gh api`、`gh release view`）追踪修复全部 CI 缺陷并发布双平台统一 Release 资产与校验和。

### 2026-12-16（v2.4.0：双平台目录区分、新增 Windows 原生源码与发布 macOS v2.4.0 归档）
- **更新内容**：
  1. **仓库双平台清晰分层**：将原有 macOS Swift 伴侣与脚本归位至 `overlay/macos/` 与 `scripts/macos/`（保留根 `scripts/*.sh` 兼容入口），新增独立的 Windows 原生源码目录 `overlay/windows/` 与 PowerShell 脚本目录 `scripts/windows/`。
  2. **编写 Windows 原生 Win32 C++17 悬浮伴侣源码（`overlay/windows/`）**：零第三方库设计（MSVC 静态 CRT `/MT`），涵盖 `PerMonitorV2` 高分屏感知、`DWMWA_EXTENDED_FRAME_BOUNDS` 窗口追踪、`SetWinEventHook` 前景/最小化/移动监听、`IUIAutomation` MTA 后台三策略输入框卡片锁定与多点防遮挡、`Direct2D` (`ID2D1DCRenderTarget` + `UpdateLayeredWindow`) 四套粒子与主题边框特效、系统托盘菜单及 `--self-check` / `--dump-uia`（待在 Windows 环境编译实测）。
  3. **升级跨平台共享层并发布 macOS `v2.4.0` 预编译包**：`shared/config.js` 增加 Windows 原子写入重试；`plugin/server.js`、`plugin/ui/studio.html` 与 `tests/server.test.js` 自动识别 `darwin` / `win32`；本机打包验收并发布 GitHub Release `v2.4.0`（附带 `agy-ambient-v2.4.0-macos-arm64.tar.gz`、`.zip` 与 `SHA256SUMS.txt`）。
- **实现方法或所使用的工具**：
  - 使用 C++17 + Windows SDK 接口编写 `overlay/windows/src/*.{hpp,cpp}`、`app.manifest`、`build.ps1` 与 `scripts/windows/{install,pack,uninstall}.ps1`；
  - 在 macOS 本机通过 `./scripts/macos/pack.sh` 完成 Swift 暂存编译（527 KB `arm64`，零警告、`codesign --verify --deep --strict` 通过）、`node --test` 4/4 全量验收及双格式解压 `--self-check` 冒烟校验；
  - 使用 `git` 与 GitHub CLI（`gh release create`、`gh repo edit`）完成 `main`、`v2.4.0` 标签推送及 macOS `arm64` Release 资产发布。

### 2026-12-11（v2.3.1 开源打包与 GitHub 发布）
- **更新内容**：
  1. 完成仓库开源脱敏与跨机器可移植改造：将 `plugin/mcp_config.json` 改为通用 `"command": "node"`，升级 `scripts/install.sh` 自动探测本机 Node.js ≥ 18（兼容 Homebrew / nvm / Volta / fnm / `~/.local/node`）并在部署副本中写入解析后的绝对路径，解决 macOS GUI 进程精简 `PATH` 找不到 `node` 的问题。
  2. 新增 `.gitignore`、MIT `LICENSE` 与全自动发布打包脚本 `scripts/pack.sh`（暂存编译、运行 4/4 全量测试、内置免 `swiftc` 安装脚本 `install-release.sh`、输出不含 AppleDouble 垃圾文件的 `.tar.gz` 与 `.zip` 及 `SHA256SUMS.txt`，并对解压产物执行 `codesign --verify --deep --strict` 与 `--self-check` 双重冒烟验收）。
  3. 完善面向开源用户的 `README.md` 文档，初始化 Git 仓库并推送至公开仓库 `LaKrymira/agy-ambient`，同步发布 GitHub Release `v2.3.1`。
- **实现方法或所使用的工具**：
  - 使用 `scripts/install.sh` 与 `scripts/pack.sh`（`swiftc`、`codesign`、`ditto`、`COPYFILE_DISABLE=1 tar`、`zip -y -X`、`shasum -a 256`、`node --test`）完成本地验证与多格式归档打包；
  - 使用 `git` 与 GitHub CLI（`gh repo create`、`gh release create`）完成代码推送、标签创建与 Release 预编译资产发布。

### 2026-12-10（v2.3.1：修复点击输入框或打字时特效消失的问题）
- **更新内容**：
  1. **根治点击输入框瞬间特效被主窗口压底消失的 Z-Order 缺陷**：将 `overlayWindow.level` 由 `.normal`（`cgLayer = 0`）升级为 `NSWindow.Level(rawValue: normal + 1)`（实测精确对应 WindowServer `cgLayer = 1`）并配合无焦点抢占的 `orderFrontRegardless()`——既使悬浮窗永远处于 Antigravity 主窗口（`layer = 0`）之上、点击与输入零消失零闪烁，又严格低于浮动面板（`layer = 3`）、弹窗（`layer = 8`）、Dock（`layer = 20`）、菜单栏（`layer = 24`）及右键菜单/中文输入法候选条（`layer = 101+`）。
  2. **全面加固打字与中文输入法期间的无障碍追踪稳定性**：
     - `isComposerUnoccluded` 由正中心单点命中升级为 3–5 点分布检测，避免中文输入法候选条或提示浮层碰巧盖住输入框中心时误隐藏；
     - `AXObserver` 对打字高频 `AXLayoutChanged` 增加 `90ms` 节流并优先走 O(1) 缓存元素实时复核（元素销毁或被遮挡时立刻回落全树扫描），同时将焦点回溯扩展至 4 层父节点、在 `countComposerControls` 中跳过已输入文本子树（防长文案耗尽节点预算）、支持多行输入卡片高度至 `380px` 并移除已无用的 15 点欢迎页 IPC 探针；
     - 在 `ParticleEngine.swift` 中识别纵向换行增高，平滑抬升边框特效而不再清空当前飘落粒子与堆积樱瓣。
- **实现方法或所使用的工具**：
  - 使用 Swift `CGWindowListCopyWindowInfo` 实机排查窗口 Z 轴排序，定位到同属 `layer = 0` 导致点击后被 WindowServer 压至主窗口后的根因，并验证 `rawValue = normal + 1` 在本机精确映射 `cgLayer = 1`；
  - 修改 `overlay/Sources/{AppMain,AccessibilityTracker,ParticleEngine}.swift`、`overlay/build.sh`、`plugin/{server.js,plugin.json}` 及 `tests/server.test.js`，通过 `scripts/install.sh` 暂存编译（527 KB `arm64`，零警告、`codesign --verify --deep --strict` 通过）、`node --test` 4/4 通过、`RefreshMcpServers` 热重载与实机 `CGWindowListCopyWindowInfo` 验证（确认 `Ambient Studio Overlay` 稳定在 `layer = 1` 且 `accessibilityGranted: true`）。

### 2026-12-10（v2.3.0：方案 A 收束边界——彻底移除主窗口悬浮底图，底图仅保留原生待机画布）
- **更新内容**：
  1. **彻底移除所有盖在 Antigravity 主窗口上的悬浮底图与空闲全窗幕布**：从 `ParticleEngine.swift`、`AppMain.swift`、`Config.swift` 与 `build.sh` 中完整移除 `drawWelcomeBackdrop`、`drawIdleStandbyCurtain`、`drawBackdropArtwork`、主窗 8 秒预览（`previewBackdrop`）及 `CoreImage` 图像解码/模糊管线（`arm64` 二进制体积由 568 KB 缩减至 528 KB），悬浮窗不再遮挡 Antigravity 原生页面文字，专注于输入框周边粒子与四套主题边框特效。
  2. **精简配置模型、MCP 工具与 Studio 前端界面**：`shared/config.js` 与 `plugin/server.js` 清理已退役的 `welcomeBackdrop*` / `idleCurtain*` / `previewUntil` 字段与 `preview_backdrop` 动作（自动向后兼容迁移旧版 `config.json`）；`plugin/ui/studio.html` 移除了首屏悬浮底图卡片与主窗预览按钮，改为清爽的「待机画布」直达入口卡片，自定义壁纸（支持 6 MiB 本地选图/路径、模糊、护眼压暗、极简时钟与粒子）完全保留在原生 HTML/CSS「待机画布」页中、天然位于文字与时钟之下。
  3. **同步技能与测试用例**：更新 `plugin/plugin.json`、`plugin/skills/ambient-effects/SKILL.md` 及 `tests/{config,server}.test.js` 验证旧配置清洗迁移与纯粹输入框悬浮层生命周期。
- **实现方法或所使用的工具**：
  - 使用 Apple Swift `6.3.2` 编译并经 `codesign --verify --deep --strict` 校验 `AmbientOverlay.app`（移除 `-framework CoreImage`，产出 528 KB `arm64` 二进制，零警告）；
  - 运行 `scripts/install.sh` 完成暂存编译、`node --test` 4/4 全量单测与直连启动集成测试、规范部署至 `~/.gemini/config/plugins/agy-ambient/` 与 `--self-check`；
  - 调用 `RefreshMcpServers` 热重载 `agy-ambient_ui`，并通过真实 `ambient_set_effects { enabled: true, autoStartOverlay: true }` 实测确认 v2.3.0 悬浮伴侣自动继承 `accessibilityGranted: true`、旧配置字段已清洗且用户已上传的自定义待机画布壁纸完整保留。

### 2026-12-10（v2.2.0：直连宿主授权、硬裁切严格锁定文本框与无障碍追踪加固）
- **更新内容**：
  1. **根治「一直显示待授权」与重编译掉授权问题**：联合 Codex 只读审计定位根因后，将 `plugin/server.js` 由 `/usr/bin/open -g -n -a` 改为直接子进程启动已部署的可执行文件（`detached: false` + `unref()`），直接继承已带官方签名的 `Antigravity.app` 宿主辅助功能授权，实测启动后即刻返回 `accessibilityGranted: true` 且后续升级重编译不再因 ad-hoc CDHash 变化失效；同时修正已停止进程读取陈旧 `overlay.status.json` 导致 Studio 误显示「待授权」的问题，改为四态实时显示（未启动 / 检测中 / 待授权 / 已授权 + 几何源）。
  2. **彻底修复粒子溢散到聊天区与其他界面**：在 `ParticleEngine.swift` 的 `composer` 作用域内彻底移除未授权底部通栏兜底，并施加 **CoreGraphics 硬裁切圆角蒙版**严格锁死在真实测得的文本框外沿（左右 `10pt`、上方 `18pt`、下方 `8pt`，主动忽略旧版 `230/44` 宽松参数）；同时柔化穿过文本输入内区的粒子不透明度，统一樱花花瓣圆角顶沿碰撞与落定坐标，并在非聊天页/未授权/预热期立即清空画布并 `orderOut`（绘制零像素）。
  3. **加固 `AccessibilityTracker.swift` 与构建分发链路**：新增 `AXManualAccessibility` 激活后 `110ms / 320ms` 预热重试、单发合并与 `generation` 防脏回调机制、窗口原点+尺寸精确匹配、严格中心遮挡命中校验、无硬编码猜测的 7 层控件佐证卡片测量（输出 `geometrySource: card | editable`）及正向欢迎页探针判定；`build.sh` 与 `install.sh` 改为临时暂存目录编译、严格 `codesign --verify`、对暂存包强制运行端到端启动测试并清理工作区重复 `.app` 副本。
- **实现方法或所使用的工具**：
  - 结合 `antigravity-codex-monitor`（Codex 只读代码审计）与本机实时 `codesign -dvvv`、`AXIsProcessTrusted` 诊断完成联合定位；
  - 修改 `plugin/server.js`、`overlay/Sources/{Config,AccessibilityTracker,ParticleEngine,AppMain}.swift`、`plugin/ui/studio.html`、`overlay/build.sh`、`scripts/install.sh` 及 `tests/server.test.js`；
  - 通过 `scripts/install.sh` 完成暂存编译（568 KB `arm64`，零警告、`codesign --verify --deep --strict` 通过）、`node --test` 4/4 全量单测与直连启动集成测试、`RefreshMcpServers` 热重载，并通过真实 `agy-ambient_ui / ambient_control_overlay { action: "start" }` 实测确认长驻进程 `accessibilityGranted: true`。

### 2026-12-10（v2.1.0：四套输入框主题边框特效与外层圆角卡片自动包裹）
- **更新内容**：
  1. **新增四套输入框主题边框特效（与季节预设联动，支持开关与强度微调）**：冬日霜雪（冰蓝玻璃冻结边框、四角加厚有机霜花、36 簇树枝状冰晶霜花与底角微冰凌）、樱吹雪（实时飘落堆积与鼠标微风吹散）、夏夜萤火（暖金呼吸光晕边框、14 枚停驻流萤与 2 枚反向拖尾游曳流萤）、极简星尘（银蓝细丝边框、双星轨流光与角落 4 芒星芒晶粒）。
  2. **升级输入框外层卡片识别**：将 `AccessibilityTracker.swift` 的父容器向上查找层级由 3 层扩展至 7 层，确保边框特效完整包裹含底部工具栏在内的整张圆角输入框卡片。
  3. **同步 Ambient Studio v2.1 控制与预览**：新增 `borderEffect` / `borderEffectStrength` 配置并在实时预览画布同步绘制四套主题边框效果。
- **实现方法或所使用的工具**：
  - 在 Swift `ParticleEngine.swift` 实现圆角矩形参数化周长采样 `roundedRectPerimeterPoint` 与交互式物理状态机，经 `scripts/install.sh` 编译签名并通过 `node --test` 4/4 验收。

### 2026-12-10（v2.0.0：辅助功能精准锁定输入框、层级修复与新对话空白页自定义底图）
- **更新内容**：新增 `AccessibilityTracker.swift` 通过 macOS 官方辅助功能 API 精准锁定聊天输入框并在非聊天界面自动隐匿；封装 `AmbientOverlay.app` 标准菜单栏应用包；支持 `axHints` 热校准与 `--dump-ax` 诊断。
- **实现方法或所使用的工具**：链接 `ApplicationServices` 框架编译签名 `AmbientOverlay.app`，升级 Schema v2 配置模型与 MCP App 界面并通过 `node --test` 全量验收。

### 2026-12-10（v1.0.0）
- **更新内容**：初始构建 `agy-ambient v1.0.0`，包含 macOS 原生 Swift 零侵入鼠标穿透粒子悬浮层（冬日霜雪 / 樱吹雪 / 夏夜萤火 / 极简星尘、光标微风）与 Antigravity 原生 MCP App 插件（侧边栏控制台 + 全屏待机底图画布 + `ambient-effects` 对话控制技能）。
- **实现方法或所使用的工具**：使用 Apple Swift 与零外部依赖 Node.js 实现 SEP-1865 MCP App 服务端与单文件 HTML/Canvas 前端，通过原子 JSON 文件实现毫秒级热同步并通过 `node --test` 验收。
