# Ambient Studio (`agy-ambient` v2.4.0 · macOS & Windows)

专为 **Google Antigravity 2.0（macOS `arm64` & Windows 10/11 `x64`）** 打造的零侵入输入框粒子特效、主题边框特效与原生全屏待机画布插件：

- **双平台原生零侵入内核**：
  - **macOS (`arm64`)**：Swift + CoreGraphics (`AmbientOverlay.app`)，直连宿主子进程继承 Antigravity 辅助功能授权，`cgLayer = 1` 点击打字不消失；
  - **Windows (`x64`)**：Win32 C++17 + Direct2D (`agy-ambient-overlay.exe`，静态 `/MT` 零运行库依赖)，内置 Windows UI Automation (`IUIAutomation`) 精准锁定，免额外系统隐私授权。
- **四套输入框主题边框特效（随主题联动）**：
  - **冬日霜雪（`frost`）**：冰晶玻璃冻结边框、有机霜花结冰层、角落树枝状冰晶霜花与微型冰凌；
  - **樱吹雪（`sakura`）**：落樱实时飘落并沿文本框圆角上沿与角落自然堆积，鼠标微风扫过时可将堆积花瓣吹散起舞再缓缓补齐；
  - **夏夜萤火（`firefly`）**：暖金呼吸光晕边框、沿框停驻流萤（鼠标靠近轻盈惊起）与双轨游曳光尾；
  - **极简星尘（`stardust`）**：银蓝细丝边框、双星轨珠光流光与角落 4 芒星尘晶粒。
- **原生全屏「待机画布」独立页**：支持上传/指定本地壁纸（最高 6 MiB）或切换 4 套内置氛围底图，由原生 HTML/CSS 渲染于文字与时钟之下，绝不悬浮遮挡聊天内容。

## 更新记录

### 2026-12-16（v2.4.0 双平台预编译版补齐）
- **更新内容**：新增 `.github/workflows/ci-release.yml` 双平台 CI/Release 流水线，在真实 Windows Runner 上以 MSVC `/W4` 零告警编译产出 `500 KB` 静态 `/MT` `agy-ambient-overlay.exe`，修复 `UIATracker.cpp` COM 析构顺序与 PowerShell 脚本细节，通过 Windows 4/4 `node --test` 与 `install-release.ps1` 端到端冒烟并将 `agy-ambient-v2.4.0-windows-x64.zip` 补齐发布至 GitHub Release `v2.4.0`。
- **实现方法或所使用的工具**：通过 GitHub Actions `windows-latest`（MSVC `cl.exe` + `mt.exe` + PowerShell）与 `macos-latest` 并行构建验收并发布双平台 Release 与统一 `SHA256SUMS.txt`。

### 2026-12-16（v2.4.0）
- **更新内容**：按双平台目录清晰区分 macOS (`overlay/macos/`) 与 Windows (`overlay/windows/`)，升级跨平台 MCP Server / Studio UI（自动识别 `darwin` / `win32`），完成 macOS `v2.4.0` 编译测试与 GitHub Release 发布（Windows 端源码与 PowerShell 脚本已就绪，待 Windows 环境构建）。
- **实现方法或所使用的工具**：编写 `overlay/windows/` 原生 C++17 伴侣与 PowerShell 脚本、升级 `plugin/server.js` 与 `plugin/ui/studio.html` 平台适配，本机运行 `./scripts/macos/pack.sh`（Swift 零警告、`codesign` 校验、`node --test` 4/4 通过）并发布 macOS 预编译归档。

### 2026-12-10（v2.3.1）
- **更新内容**：修复点击输入框或打字时特效消失的缺陷：将 macOS 悬浮窗提升至 `cgLayer = 1`，升级多点遮挡检测防中文输入法误判、跳过文本子节点防长输入耗尽控件预算，并支持多行换行平滑跟随不清空粒子与堆积花瓣。
- **实现方法或所使用的工具**：基于 `CGWindowListCopyWindowInfo` 实机排查与 Swift 重编译验证、`node --test` 4/4 通过。
