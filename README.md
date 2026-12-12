# Ambient Studio (`agy-ambient`)

面向 **macOS (Apple Silicon `arm64`) Google Antigravity 2.0** 的零侵入桌面输入框粒子特效、主题边框特效与原生全屏待机画布套件（原生 Swift 鼠标穿透悬浮伴侣 + 官方 SEP-1865 MCP App 插件）。

> **零侵入设计原则**：绝不修改 `/Applications/Antigravity.app` 本体或 `app.asar`，不破坏应用签名与登录态，不探测未公开调试端口，也不在聊天文字上方悬浮遮挡式底图。

## 核心特性

- **四套克制原生风季节预设 + 主题边框特效**
  - **冬日霜雪（`frost`）**：三层景深微雪、冰晶玻璃冻结边框、角落树枝状霜花与微型冰凌。
  - **樱吹雪（`sakura`）**：落樱飘落并沿输入框圆角上沿与边角真实层叠堆积；鼠标轻拂时微风吹散堆积花瓣起舞，再由新飘落花瓣缓缓补齐。
  - **夏夜萤火（`firefly`）**：暖金呼吸光晕边框、沿框停驻流萤（光标靠近轻盈惊起）与双轨游曳光尾。
  - **极简星尘（`stardust`）**：银蓝细丝边框、双星轨珠光流光与角落 4 芒星尘晶粒。
- **精准锁定输入框 & 绝不串屏**
  - 通过 macOS 官方辅助功能 API（`AXUIElement` + `AXObserver`）实时锁定 Antigravity 真实聊天输入框卡片，采用 CoreGraphics 圆角硬裁切蒙版（左右 `10pt` · 上方 `18pt` · 下方 `8pt`），切至设置 / 插件 / Ambient Studio 等无聊天框页面或切换其他应用/桌面空间时立即清空并隐匿（零像素绘制）。
  - 悬浮窗运行于 WindowServer `cgLayer = 1`（`normal + 1`），点击输入框、多行换行或使用中文输入法时绝不被主窗口压底消失，同时严格位于浮动面板（`3`）、弹窗（`8`）、菜单栏（`24`）与输入法候选窗（`101+`）之下。
  - 由 MCP 服务端以普通子进程直接启动（`detached: false`），直接继承已签名 `Antigravity.app` 的辅助功能授权，重编译升级也不会掉授权。
- **原生全屏「待机画布」独立页**
  - 内置 SEP-1865 MCP App 控制面板（侧边栏 `aux_pane` + 全局 `global` 视图），支持 4 套内置氛围底图与本地壁纸导入（PNG/JPG/WEBP/GIF/AVIF，上限 6 MiB），配合柔焦模糊、护眼压暗、极简光学时钟、季节粒子与沉浸隐藏——底图由原生 HTML/CSS 渲染于文字与时钟之下。
- **零外部依赖**
  - 原生 Swift 编译为单文件菜单栏伴侣 `AmbientOverlay.app`（`~527 KB`），Node.js MCP 服务端零 npm 依赖，响应 macOS「减弱动态效果（Reduce Motion）」。

## 环境要求

- **macOS 13.0+**（推荐 Apple Silicon `arm64`）
- **Google Antigravity 2.0** 桌面客户端
- **Node.js ≥ 18**（运行零依赖 MCP 服务端）
- 从源码编译需要 **Xcode Command Line Tools**（`xcode-select --install`，提供 `swiftc`）

## 快速安装

### 方式一：从源码克隆编译安装（推荐）

```bash
git clone https://github.com/LaKrymira/agy-ambient.git
cd agy-ambient
./scripts/install.sh
```

`install.sh` 会自动探测本机 Node.js（≥ 18）、在临时目录编译并严格校验 `AmbientOverlay.app` 签名、运行 4 项单元与 MCP 端到端集成测试，最后规范部署至 `~/.gemini/config/plugins/agy-ambient/`。

### 方式二：下载 GitHub Release 预编译包（无需 `swiftc`）

1. 前往 [Releases](https://github.com/LaKrymira/agy-ambient/releases) 下载最新 `agy-ambient-v*-macos-arm64.tar.gz`（或 `.zip`）及 `SHA256SUMS.txt`；
2. 解压并运行安装脚本：

```bash
tar -xzf agy-ambient-v2.3.1-macos-arm64.tar.gz
cd agy-ambient-v2.3.1-macos-arm64
./install-release.sh
```

### 启用与授权

1. 打开 Antigravity，在左侧栏 **Plugins → Ambient Studio** 或侧边栏 **`+` → Ambient Studio** 打开控制面板；
2. 点击 **启动悬浮特效**（若系统尚未对 Antigravity 开启辅助功能权限，按面板引导在 **系统设置 → 隐私与安全性 → 辅助功能** 中勾选 **Antigravity** 即可）；
3. 可切换至顶栏 **待机画布** 标签页设置自定义本地壁纸并开启沉浸待机画面。

## 本地打包与卸载

```bash
# 生成带预编译二进制与 SHA-256 校验的 Release 归档（输出至 dist/）
./scripts/pack.sh

# 优雅停止悬浮伴侣并移除插件（保留用户配置与已上传壁纸）
./scripts/uninstall.sh

# 如需连同本地配置与状态目录一并清理
./scripts/uninstall.sh --purge-state
```

## 项目结构

```text
agy-ambient/
├── overlay/
│   ├── Sources/
│   │   ├── AccessibilityTracker.swift # macOS 辅助功能（AXUIElement）精准锁定输入框卡片与非聊天页自动隐匿
│   │   ├── AppMain.swift              # NSApplication 入口、cgLayer=1 层级管理、菜单栏控制、command.json 指令消费与 --dump-ax 诊断
│   │   ├── Config.swift               # Schema v2 配置/状态模型、热校准 axHints 与目录监听
│   │   ├── ParticleEngine.swift       # 四套粒子物理引擎、CoreGraphics 硬裁切紧贴文本框粒子带与四套主题边框特效
│   │   └── WindowTracker.swift        # Antigravity 主窗口几何与窗口编号追踪
│   └── build.sh                       # 编译并签名 macOS 标准菜单栏应用包 AmbientOverlay.app（不链接 CoreImage）
├── shared/
│   └── config.js                      # Node.js 共享配置规范化、原子写入与本地底图安全编码
├── plugin/
│   ├── plugin.json                    # 官方插件清单
│   ├── mcp_config.json                # MCP Stdio 服务端声明（挂载为 agy-ambient_ui）
│   ├── server.js                      # 零依赖 Node.js MCP Server（含直连子进程启停与图床编码）
│   ├── ui/studio.html                 # 单文件 Apple 质感 MCP App（输入框特效工坊 + 原生全屏待机画布）
│   ├── assets/logo.svg                # 明暗双主题自适应矢量图标
│   ├── skills/ambient-effects/SKILL.md
│   └── README.md
├── scripts/
│   ├── install.sh                     # 自动探测 Node.js、编译 Swift、运行验收测试并部署至 ~/.gemini/config/plugins/agy-ambient/
│   ├── pack.sh                        # 打包生成 macOS Release 归档（.tar.gz / .zip / SHA256SUMS.txt）并做解压签名冒烟验证
│   └── uninstall.sh                   # 优雅停止悬浮层并彻底移除插件目录（零系统残留）
├── tests/
│   ├── config.test.js                 # 共享配置与图片校验单测
│   └── server.test.js                 # 真实 stdio JSON-RPC 2.0 与 Swift 启停端到端测试
├── LICENSE                            # MIT License
└── README.md
```

## 开源协议

基于 [MIT License](LICENSE) 开源。

## 更新记录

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
  1. **新增四套输入框主题边框特效（与季节预设联动，支持开关与强度微调）**：
     - **冬日霜雪（`frost`）**：多层冰蓝玻璃冻结光晕边框、四角加厚的有机霜花结冰层、36 簇树枝状冰晶霜花（鼠标靠近泛冷光微闪）与底角微冰凌；
     - **樱吹雪（`sakura`）**：淡绯柔光边框与**实时飘落堆积物理系统**——飘落的樱花瓣触碰输入框上沿后会真实落定并层叠堆积在边角与顶沿；当鼠标微风快速扫过堆积区时，花瓣会被吹散重新起舞飞入空中，随后由新飘落的花瓣缓缓补齐；
     - **夏夜萤火（`firefly`）**：暖金呼吸光晕边框、14 枚沿框停驻流萤（光标靠近轻盈惊起）及 2 枚反向沿圆角边框游曳的拖尾流萤；
     - **极简星尘（`stardust`）**：银蓝细丝边框、2 道反向匀速掠过的珠光星轨流光及角落 4 芒星芒晶粒。
  2. **升级输入框外层卡片识别**：将 `AccessibilityTracker.swift` 的父容器向上查找层级由 3 层扩展至 7 层并增加标准卡片兜底计算，确保边框特效完整包裹含底部工具栏在内的整张 Antigravity 圆角输入框卡片，不横穿发送栏。
  3. **同步 Ambient Studio v2.1 控制与预览**：在 `shared/config.js`、`Config.swift`、`server.js` 与菜单栏新增 `borderEffect` / `borderEffectStrength` 配置与开关，并在 `studio.html` 实时预览画布同步绘制四套主题边框效果。
- **实现方法或所使用的工具**：
  - 在 Swift `ParticleEngine.swift` 实现圆角矩形参数化周长采样 `roundedRectPerimeterPoint`、多层 CoreGraphics 霜花/冰凌/圆角星轨绘制，以及 `BorderSakuraPetal` 堆积与鼠标微风吹散、`BorderFirefly` 停驻惊起物理状态机；
  - 使用 Apple Swift `6.3.2` 重新编译打包 `AmbientOverlay.app`（543 KB `arm64` 主二进制，零警告，`codesign` 保留 `com.agy-ambient.overlay` 标识），通过 `scripts/install.sh`（`ditto` 部署）完成 `node --test` 4/4 全量验收与 `--self-check`（`accessibilityGranted: true` 保持生效）。

### 2026-12-10（v2.0.0：辅助功能精准锁定输入框、层级修复与新对话空白页自定义底图）
- **更新内容**：
  1. **修复非聊天界面特效残留与窗口层级越界**：将悬浮窗由 `.floating` + `.canJoinAllSpaces` 改为 `.normal` + `order(.above, relativeTo: targetWindowNumber)` + `[.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]`，杜绝遮挡应用菜单/弹窗及跨桌面空间串屏；新增 `AccessibilityTracker.swift`，通过 macOS 官方辅助功能 API（`AXUIElement` + `AXObserver` + `AXManualAccessibility`）实时锁定 Antigravity 聊天输入框坐标，切到设置/插件/Ambient Studio 等无聊天框界面自动淡出并暂停渲染（0% 渲染开销），侧栏展开时粒子带自动收缩紧贴文本框。
  2. **打包标准 `.app` 应用包支持稳定授权**：将伴侣封装为 `plugin/bin/AmbientOverlay.app`（`CFBundleIdentifier = com.agy-ambient.overlay`，`LSUIElement = true`，ad-hoc 签名），由 MCP 服务端通过 `/usr/bin/open -g -n -a` 经 LaunchServices 启动，使 macOS TCC 权限归属清晰指向 `Ambient Studio Overlay`；支持通过 `config.json` 中的 `axHints` 热校准匹配参数与 `--dump-ax` 诊断。
  3. **落地「方案 B」新对话空白待机页自动自定义底图**：新增新对话空白页识别与圆角羽化镂空渲染引擎，避开左侧栏、顶部栏与右侧辅助栏，在空白画布自动铺开用户自定义图片（柔焦模糊、压暗护眼、可选极简时钟与季节粒子），同时对聊天输入框区域执行圆角镂空保持 100% 原生清晰锐利；在 Ambient Studio 首屏新增「辅助功能授权状态卡」与「自定义待机底图」快捷卡片（支持 6 MiB 本地选图/路径导入及「主窗预览 8 秒」一键实机预览）。
- **实现方法或所使用的工具**：
  - 使用 Apple Swift `6.3.2`（新增链接 `ApplicationServices` 框架，使用 `AXUIElement`、`AXObserver`、`CGContext` 透明图层 `.clear` 圆角镂空与 `CoreImage` 高斯模糊）编译并通过 `codesign` 打包 `AmbientOverlay.app`（501 KB `arm64` 主二进制，零警告）；
  - 升级 `shared/config.js`（Schema v2 与 v1 自动向后兼容迁移）、`plugin/server.js`（`.app` LaunchServices 启动、`command.json` 单次指令通道与 6 MiB 上传上限）与 `plugin/ui/studio.html`（CSP 合规单文件前端）；
  - 使用 `scripts/install.sh`（`ditto` 保留签名部署）和 `node --test` 完成 4/4 单元测试与真实 stdio MCP + `AmbientOverlay.app` 生命周期端到端验收，并执行 `--self-check` 验证通过。

### 2026-12-10（v1.0.0）
- **更新内容**：初始构建 `agy-ambient v1.0.0`，包含 macOS 原生 Swift 零侵入鼠标穿透粒子悬浮层（冬日霜雪 / 樱吹雪 / 夏夜萤火 / 极简星尘、光标微风、输入框聚焦带柔和渐隐、可选空闲待机幕布）与 Antigravity 原生 MCP App 插件（`aux_pane` 侧边栏控制台 + `global` 全屏待机底图画布 + `ambient-effects` 对话控制技能）。
- **实现方法或所使用的工具**：
  - 使用本机 Apple Swift `6.3.2`（`AppKit` + `CoreGraphics` + `CoreImage` + `QuartzCore`）编译原生 `arm64` 悬浮层二进制 `agy-ambient-overlay`；
  - 使用本机 Node.js 实现零外部依赖 SEP-1865 MCP App Stdio 服务端与自包含单文件 HTML/Canvas 前端；
  - 通过原子 JSON 文件 + `DispatchSource` 文件监听实现毫秒级跨进程配置热同步，并通过 `node --test` 完成配置校验、MCP 协议握手与真实进程启停验收。
