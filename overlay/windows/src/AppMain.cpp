#include "Config.hpp"
#include "ParticleEngine.hpp"
#include "UIATracker.hpp"
#include "WindowTracker.hpp"

#include <shellapi.h>

#include <algorithm>
#include <cstdio>
#include <cwchar>
#include <iostream>
#include <sstream>
#include <string>

namespace agy {

namespace {

constexpr UINT WM_TRAYICON = WM_APP + 1;
constexpr UINT WM_UIA_UPDATED = WM_APP + 2;

constexpr UINT_PTR TIMER_RENDER = 1;
constexpr UINT_PTR TIMER_WINDOW_POLL = 2;
constexpr UINT_PTR TIMER_UIA_POLL = 3;
constexpr UINT_PTR TIMER_CONFIG_POLL = 4;
constexpr UINT_PTR TIMER_STATUS_HEARTBEAT = 5;
constexpr UINT_PTR TIMER_WARMUP_1 = 6;
constexpr UINT_PTR TIMER_WARMUP_2 = 7;

constexpr UINT ID_TRAY_ENABLED = 1001;
constexpr UINT ID_TRAY_PRESET_FROST = 1002;
constexpr UINT ID_TRAY_PRESET_SAKURA = 1003;
constexpr UINT ID_TRAY_PRESET_FIREFLY = 1004;
constexpr UINT ID_TRAY_PRESET_STARDUST = 1005;
constexpr UINT ID_TRAY_SCOPE_COMPOSER = 1006;
constexpr UINT ID_TRAY_SCOPE_WINDOW = 1007;
constexpr UINT ID_TRAY_BORDER = 1008;
constexpr UINT ID_TRAY_BREEZE = 1009;
constexpr UINT ID_TRAY_QUIT = 1099;

class OverlayController {
public:
    OverlayController(const std::wstring& stateDir, bool standalonePreview)
        : store_(stateDir), standalone_(standalonePreview) {}

    ~OverlayController() {
        cleanup();
    }

    int run(HINSTANCE hInst) {
        instance_ = this;
        hInst_ = hInst;

        store_.terminateExistingInstanceIfNeeded();
        store_.writePidFile();
        config_ = store_.readConfig();

        if (!engine_.initialize()) {
            publishStatus(false);
            store_.removePidFileIfOwned();
            return 1;
        }
        engine_.setConfig(config_);
        engine_.setThemeAndMotion(
            AntigravityWindowTracker::isWindowDarkMode(),
            AntigravityWindowTracker::isSystemReduceMotionEnabled()
        );

        if (!createOverlayWindow()) {
            publishStatus(false);
            store_.removePidFileIfOwned();
            return 1;
        }

        setupTrayIcon();

        if (standalone_) {
            RECT sr{ 120, 120, 1200, 840 };
            latestTrack_.antigravityRunning = true;
            latestTrack_.antigravityFrontmost = true;
            latestTrack_.targetHwnd = overlayHwnd_;
            latestTrack_.targetRect = sr;
            latestTrack_.hasTargetFrame = true;
            latestTrack_.dpi = GetDpiForWindow(overlayHwnd_);

            latestUia_.generation = 1;
            latestUia_.uiaReady = true;
            latestUia_.pageMode = PageMode::ActiveChat;
            latestUia_.geometrySource = GeometrySource::Card;
            latestUia_.editableRect = RectF{ 254.0f, 620.0f, 612.0f, 40.0f };
            latestUia_.verifiedCardRect = RectF{ 240.0f, 614.0f, 640.0f, 92.0f };
            latestUia_.summary = "独立预览模式";
            engine_.setUiaSnapshot(latestUia_);
            applyVisibilityAndBounds();
        } else {
            uiaTracker_.start(overlayHwnd_, WM_UIA_UPDATED);
            installWinEventHooks();
            refreshWindowAndProbe(true);
            SetTimer(overlayHwnd_, TIMER_WINDOW_POLL, 140, nullptr);
            SetTimer(overlayHwnd_, TIMER_UIA_POLL, 220, nullptr);
        }

        SetTimer(overlayHwnd_, TIMER_CONFIG_POLL, 320, nullptr);
        SetTimer(overlayHwnd_, TIMER_STATUS_HEARTBEAT, 2000, nullptr);
        publishStatus(true);

        MSG msg{};
        while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        cleanup();
        return 0;
    }

private:
    static OverlayController* instance_;

    StateStore store_;
    AntigravityWindowTracker winTracker_;
    UIATracker uiaTracker_;
    Direct2DParticleEngine engine_;
    bool standalone_ = false;

    HINSTANCE hInst_ = nullptr;
    HWND overlayHwnd_ = nullptr;
    NOTIFYICONDATAW nid_{};
    bool trayInstalled_ = false;
    HWINEVENTHOOK hookForeground_ = nullptr;
    HWINEVENTHOOK hookMinimize_ = nullptr;
    HWINEVENTHOOK hookMoveSize_ = nullptr;

    AmbientConfig config_;
    TrackedWindowState latestTrack_;
    UIATrackingSnapshot latestUia_;
    uint64_t probeGen_ = 0;
    uint64_t warmupGen_ = 0;
    bool isOverlayShown_ = false;
    bool renderTimerRunning_ = false;
    int fadeAlpha_ = 0;
    bool cleanedUp_ = false;

    bool createOverlayWindow() {
        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = &OverlayController::wndProc;
        wc.hInstance = hInst_;
        wc.lpszClassName = L"AgyAmbientOverlayWindow";
        RegisterClassExW(&wc);

        DWORD exStyle = WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
        overlayHwnd_ = CreateWindowExW(
            exStyle,
            L"AgyAmbientOverlayWindow",
            L"Ambient Studio Overlay",
            WS_POPUP,
            0, 0, 800, 600,
            nullptr, nullptr, hInst_, this
        );
        return overlayHwnd_ != nullptr;
    }

    void setupTrayIcon() {
        nid_.cbSize = sizeof(nid_);
        nid_.hWnd = overlayHwnd_;
        nid_.uID = 1;
        nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        nid_.uCallbackMessage = WM_TRAYICON;
        nid_.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
        wcsncpy_s(nid_.szTip, L"Antigravity Ambient Studio v2.4", _TRUNCATE);
        trayInstalled_ = (Shell_NotifyIconW(NIM_ADD, &nid_) != FALSE);
    }

    void removeTrayIcon() {
        if (trayInstalled_) {
            Shell_NotifyIconW(NIM_DELETE, &nid_);
            trayInstalled_ = false;
        }
    }

    void installWinEventHooks() {
        hookForeground_ = SetWinEventHook(
            EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
            nullptr, &OverlayController::winEventProc, 0, 0, WINEVENT_OUTOFCONTEXT
        );
        hookMinimize_ = SetWinEventHook(
            EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND,
            nullptr, &OverlayController::winEventProc, 0, 0, WINEVENT_OUTOFCONTEXT
        );
        hookMoveSize_ = SetWinEventHook(
            EVENT_SYSTEM_MOVESIZEEND, EVENT_SYSTEM_MOVESIZEEND,
            nullptr, &OverlayController::winEventProc, 0, 0, WINEVENT_OUTOFCONTEXT
        );
    }

    void uninstallWinEventHooks() {
        if (hookForeground_) { UnhookWinEvent(hookForeground_); hookForeground_ = nullptr; }
        if (hookMinimize_) { UnhookWinEvent(hookMinimize_); hookMinimize_ = nullptr; }
        if (hookMoveSize_) { UnhookWinEvent(hookMoveSize_); hookMoveSize_ = nullptr; }
    }

    static void CALLBACK winEventProc(
        HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD
    ) {
        if (instance_ && instance_->overlayHwnd_) {
            instance_->refreshWindowAndProbe(false);
        }
    }

    void refreshWindowAndProbe(bool force) {
        if (standalone_) return;
        TrackedWindowState st = winTracker_.currentSnapshot(overlayHwnd_);
        bool targetChanged = (st.antigravityFrontmost != latestTrack_.antigravityFrontmost
                              || st.antigravityPID != latestTrack_.antigravityPID
                              || st.targetHwnd != latestTrack_.targetHwnd);
        bool rectChanged = (st != latestTrack_);
        latestTrack_ = st;

        if (targetChanged) {
            ++probeGen_;
            uiaTracker_.invalidateCache(true);
        }

        if (force || targetChanged) {
            if (st.antigravityFrontmost && st.hasTargetFrame && st.targetHwnd) {
                uiaTracker_.probeAsync(
                    probeGen_, st.antigravityPID, st.targetHwnd, st.targetRect,
                    st.dpiScale(), true, config_.axHints, true
                );
            } else {
                latestUia_ = UIATrackingSnapshot{};
                latestUia_.generation = probeGen_;
                latestUia_.uiaReady = true;
                latestUia_.pageMode = PageMode::Inactive;
                latestUia_.summary = "UIA 已就绪 · 等待 Antigravity 激活";
                engine_.setUiaSnapshot(latestUia_);
            }
        }

        if (force || targetChanged || rectChanged) {
            applyVisibilityAndBounds();
            publishStatus(true);
        }
    }

    void onUiaUpdated() {
        UIATrackingSnapshot snap = uiaTracker_.latestSnapshot();
        if (snap.generation != 0 && snap.generation < probeGen_) return;
        bool changed = (snap != latestUia_);
        latestUia_ = snap;
        engine_.setUiaSnapshot(snap);

        if (snap.needsWarmupRetry && warmupGen_ != probeGen_) {
            warmupGen_ = probeGen_;
            SetTimer(overlayHwnd_, TIMER_WARMUP_1, 110, nullptr);
            SetTimer(overlayHwnd_, TIMER_WARMUP_2, 320, nullptr);
        }
        if (changed) {
            applyVisibilityAndBounds();
            publishStatus(true);
        }
    }

    void applyVisibilityAndBounds() {
        bool hostActive = config_.enabled
            && latestTrack_.antigravityFrontmost
            && latestTrack_.hasTargetFrame
            && latestTrack_.targetHwnd != nullptr;

        bool hasTrustedComposer = latestUia_.uiaReady
            && (latestUia_.pageMode == PageMode::ActiveChat || latestUia_.pageMode == PageMode::WelcomeStandby)
            && latestUia_.anchorRect().has_value();

        bool allowedToRender = (config_.scope == "window") ? true : hasTrustedComposer;
        bool shouldShow = hostActive && allowedToRender;

        if (shouldShow) {
            int w = latestTrack_.targetRect.right - latestTrack_.targetRect.left;
            int h = latestTrack_.targetRect.bottom - latestTrack_.targetRect.top;
            if (w <= 40 || h <= 40) return;

            engine_.setViewport(w, h, latestTrack_.dpiScale());
            SetWindowPos(
                overlayHwnd_,
                HWND_TOPMOST,
                latestTrack_.targetRect.left,
                latestTrack_.targetRect.top,
                w, h,
                SWP_NOACTIVATE | SWP_SHOWWINDOW
            );

            if (!isOverlayShown_) {
                isOverlayShown_ = true;
                fadeAlpha_ = 64;
                engine_.setThemeAndMotion(
                    AntigravityWindowTracker::isWindowDarkMode(),
                    AntigravityWindowTracker::isSystemReduceMotionEnabled()
                );
                POINT origin{ latestTrack_.targetRect.left, latestTrack_.targetRect.top };
                engine_.stepFrame(true, origin);
                engine_.renderToWindow(overlayHwnd_, origin, static_cast<BYTE>(fadeAlpha_));
                startRenderLoop();
            }
        } else if (isOverlayShown_) {
            isOverlayShown_ = false;
            fadeAlpha_ = 0;
            stopRenderLoop();
            POINT origin{ latestTrack_.targetRect.left, latestTrack_.targetRect.top };
            engine_.clearOnLoss(overlayHwnd_, origin);
            ShowWindow(overlayHwnd_, SW_HIDE);
        }
    }

    void startRenderLoop() {
        if (renderTimerRunning_) return;
        UINT intervalMs = engine_.reduceMotionActive() ? 50 : 16;
        SetTimer(overlayHwnd_, TIMER_RENDER, intervalMs, nullptr);
        renderTimerRunning_ = true;
    }

    void stopRenderLoop() {
        if (!renderTimerRunning_) return;
        KillTimer(overlayHwnd_, TIMER_RENDER);
        renderTimerRunning_ = false;
    }

    void onRenderTick() {
        if (!isOverlayShown_) return;
        if (fadeAlpha_ < 255) {
            fadeAlpha_ = std::min(255, fadeAlpha_ + 36);
        }
        POINT origin{ latestTrack_.targetRect.left, latestTrack_.targetRect.top };
        engine_.stepFrame(true, origin);
        engine_.renderToWindow(overlayHwnd_, origin, static_cast<BYTE>(fadeAlpha_));
    }

    void onConfigPollTick() {
        AmbientConfig updated;
        if (store_.pollConfigChange(updated)) {
            config_ = updated;
            engine_.setConfig(config_);
            engine_.setThemeAndMotion(
                AntigravityWindowTracker::isWindowDarkMode(),
                AntigravityWindowTracker::isSystemReduceMotionEnabled()
            );
            applyVisibilityAndBounds();
            publishStatus(true);
        }

        if (auto cmd = store_.pollCommand(); cmd.has_value()) {
            if (cmd->type == "shutdown") {
                PostQuitMessage(0);
            }
        }
    }

    void publishStatus(bool running) {
        OverlayStatusPayload st;
        st.running = running;
        st.pid = GetCurrentProcessId();
        st.version = kOverlayVersion;
        st.platform = "win32";
        st.preset = config_.preset;
        st.scope = config_.scope;
        st.enabled = config_.enabled;
        st.attached = latestTrack_.hasTargetFrame;
        st.visible = running && isOverlayShown_;
        st.accessibilityGranted = latestUia_.uiaReady;
        st.pageMode = pageModeToString(latestUia_.pageMode);
        st.geometrySource = geometrySourceToString(latestUia_.geometrySource);
        st.composerBounds = latestUia_.anchorRect();
        st.editableBounds = latestUia_.editableRect;
        st.axSummary = latestUia_.summary;
        st.axDebugSample = latestUia_.debugSample;
        st.reduceMotionActive = engine_.reduceMotionActive();
        if (latestTrack_.hasTargetFrame) {
            st.windowBounds = RectF{
                static_cast<float>(latestTrack_.targetRect.left),
                static_cast<float>(latestTrack_.targetRect.top),
                latestTrack_.width(),
                latestTrack_.height()
            };
        }
        st.updatedAt = isoNowUtc();
        store_.writeStatus(st);
    }

    void showTrayContextMenu() {
        HMENU menu = CreatePopupMenu();
        if (!menu) return;

        AppendMenuW(menu, MF_STRING | MF_DISABLED | MF_GRAYED, 0, L"Ambient Studio v2.4 (Windows)");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING | (config_.enabled ? MF_CHECKED : 0), ID_TRAY_ENABLED, L"开启悬浮特效");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING | (config_.preset == "frost" ? MF_CHECKED : 0), ID_TRAY_PRESET_FROST, L"冬日霜雪 · 边框冰晶冻结");
        AppendMenuW(menu, MF_STRING | (config_.preset == "sakura" ? MF_CHECKED : 0), ID_TRAY_PRESET_SAKURA, L"樱吹雪 · 樱瓣沿框堆积");
        AppendMenuW(menu, MF_STRING | (config_.preset == "firefly" ? MF_CHECKED : 0), ID_TRAY_PRESET_FIREFLY, L"夏夜萤火 · 流萤沿框停驻");
        AppendMenuW(menu, MF_STRING | (config_.preset == "stardust" ? MF_CHECKED : 0), ID_TRAY_PRESET_STARDUST, L"极简星尘 · 星轨流光镶边");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING | (config_.scope == "composer" ? MF_CHECKED : 0), ID_TRAY_SCOPE_COMPOSER, L"作用范围：严格紧贴聊天输入框");
        AppendMenuW(menu, MF_STRING | (config_.scope == "window" ? MF_CHECKED : 0), ID_TRAY_SCOPE_WINDOW, L"作用范围：柔和全窗飘落");
        AppendMenuW(menu, MF_STRING | (config_.borderEffect ? MF_CHECKED : 0), ID_TRAY_BORDER, L"输入框主题边框特效");
        AppendMenuW(menu, MF_STRING | (config_.cursorBreeze ? MF_CHECKED : 0), ID_TRAY_BREEZE, L"光标微风扰动");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, ID_TRAY_QUIT, L"退出悬浮特效伴侣");

        POINT pt{};
        GetCursorPos(&pt);
        SetForegroundWindow(overlayHwnd_);
        TrackPopupMenu(menu, TPM_BOTTOMALIGN | TPM_LEFTALIGN | TPM_RIGHTBUTTON, pt.x, pt.y, 0, overlayHwnd_, nullptr);
        DestroyMenu(menu);
    }

    void commitMenuConfigChange() {
        config_ = AmbientConfig::clamped(config_);
        store_.writeConfig(config_);
        engine_.setConfig(config_);
        applyVisibilityAndBounds();
        publishStatus(true);
    }

    void handleMenuCommand(UINT id) {
        switch (id) {
            case ID_TRAY_ENABLED: config_.enabled = !config_.enabled; commitMenuConfigChange(); break;
            case ID_TRAY_PRESET_FROST: config_.preset = "frost"; config_.enabled = true; commitMenuConfigChange(); break;
            case ID_TRAY_PRESET_SAKURA: config_.preset = "sakura"; config_.enabled = true; commitMenuConfigChange(); break;
            case ID_TRAY_PRESET_FIREFLY: config_.preset = "firefly"; config_.enabled = true; commitMenuConfigChange(); break;
            case ID_TRAY_PRESET_STARDUST: config_.preset = "stardust"; config_.enabled = true; commitMenuConfigChange(); break;
            case ID_TRAY_SCOPE_COMPOSER: config_.scope = "composer"; commitMenuConfigChange(); break;
            case ID_TRAY_SCOPE_WINDOW: config_.scope = "window"; commitMenuConfigChange(); break;
            case ID_TRAY_BORDER: config_.borderEffect = !config_.borderEffect; commitMenuConfigChange(); break;
            case ID_TRAY_BREEZE: config_.cursorBreeze = !config_.cursorBreeze; commitMenuConfigChange(); break;
            case ID_TRAY_QUIT: PostQuitMessage(0); break;
            default: break;
        }
    }

    void cleanup() {
        if (cleanedUp_) return;
        cleanedUp_ = true;
        stopRenderLoop();
        if (overlayHwnd_) {
            KillTimer(overlayHwnd_, TIMER_WINDOW_POLL);
            KillTimer(overlayHwnd_, TIMER_UIA_POLL);
            KillTimer(overlayHwnd_, TIMER_CONFIG_POLL);
            KillTimer(overlayHwnd_, TIMER_STATUS_HEARTBEAT);
            KillTimer(overlayHwnd_, TIMER_WARMUP_1);
            KillTimer(overlayHwnd_, TIMER_WARMUP_2);
        }
        uninstallWinEventHooks();
        uiaTracker_.stop();
        removeTrayIcon();
        engine_.shutdown();
        if (overlayHwnd_) {
            DestroyWindow(overlayHwnd_);
            overlayHwnd_ = nullptr;
        }
        publishStatus(false);
        store_.removePidFileIfOwned();
        instance_ = nullptr;
    }

    static LRESULT CALLBACK wndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        OverlayController* self = instance_;
        switch (msg) {
            case WM_MOUSEACTIVATE:
                return MA_NOACTIVATE;
            case WM_NCHITTEST:
                return HTTRANSPARENT;
            case WM_TRAYICON:
                if (self && (lParam == WM_RBUTTONUP || lParam == WM_CONTEXTMENU || lParam == WM_LBUTTONUP)) {
                    self->showTrayContextMenu();
                }
                return 0;
            case WM_COMMAND:
                if (self) self->handleMenuCommand(LOWORD(wParam));
                return 0;
            case WM_UIA_UPDATED:
                if (self) self->onUiaUpdated();
                return 0;
            case WM_TIMER:
                if (!self) return 0;
                if (wParam == TIMER_RENDER) self->onRenderTick();
                else if (wParam == TIMER_WINDOW_POLL) self->refreshWindowAndProbe(false);
                else if (wParam == TIMER_UIA_POLL) {
                    if (self->latestTrack_.antigravityFrontmost && self->latestTrack_.hasTargetFrame && self->latestTrack_.targetHwnd) {
                        self->uiaTracker_.probeAsync(
                            self->probeGen_, self->latestTrack_.antigravityPID, self->latestTrack_.targetHwnd,
                            self->latestTrack_.targetRect, self->latestTrack_.dpiScale(), true, self->config_.axHints, false
                        );
                    }
                } else if (wParam == TIMER_CONFIG_POLL) {
                    self->onConfigPollTick();
                } else if (wParam == TIMER_STATUS_HEARTBEAT) {
                    self->publishStatus(true);
                } else if (wParam == TIMER_WARMUP_1 || wParam == TIMER_WARMUP_2) {
                    KillTimer(hwnd, wParam);
                    if (self->latestTrack_.antigravityFrontmost && self->latestTrack_.hasTargetFrame
                        && self->latestTrack_.targetHwnd && self->latestUia_.pageMode == PageMode::WarmingUp) {
                        self->uiaTracker_.probeAsync(
                            self->probeGen_, self->latestTrack_.antigravityPID, self->latestTrack_.targetHwnd,
                            self->latestTrack_.targetRect, self->latestTrack_.dpiScale(), true, self->config_.axHints, true
                        );
                    }
                }
                return 0;
            case WM_DESTROY:
                PostQuitMessage(0);
                return 0;
            default:
                return DefWindowProcW(hwnd, msg, wParam, lParam);
        }
    }
};

OverlayController* OverlayController::instance_ = nullptr;

int runSelfCheckOrDump(const std::wstring& stateDir, bool dumpUia) {
    SetConsoleOutputCP(CP_UTF8);
    StateStore store(stateDir);
    AmbientConfig cfg = store.readConfig();
    AntigravityWindowTracker tracker;
    TrackedWindowState snap = tracker.currentSnapshot(nullptr);
    bool uiaOk = UIATracker::checkUiaAvailableSync();

    std::ostringstream oss;
    oss << "{"
        << "\"accessibilityGranted\":" << (uiaOk ? "true" : "false") << ","
        << "\"antigravityFrontmost\":" << (snap.antigravityFrontmost ? "true" : "false") << ","
        << "\"antigravityRunning\":" << (snap.antigravityRunning ? "true" : "false") << ","
        << "\"hasWindowFrame\":" << (snap.hasTargetFrame ? "true" : "false") << ","
        << "\"ok\":true,"
        << "\"platform\":\"win32\","
        << "\"preset\":\"" << jsonEscape(cfg.preset) << "\","
        << "\"scope\":\"" << jsonEscape(cfg.scope) << "\","
        << "\"uiaReady\":" << (uiaOk ? "true" : "false") << ","
        << "\"version\":\"" << kOverlayVersion << "\"";

    if (dumpUia && snap.antigravityFrontmost && snap.hasTargetFrame && snap.targetHwnd) {
        UIATrackingSnapshot diag = UIATracker::dumpDiagnosticsSync(
            snap.antigravityPID, snap.targetHwnd, snap.targetRect, snap.dpiScale(), cfg.axHints
        );
        oss << ",\"pageMode\":\"" << pageModeToString(diag.pageMode) << "\""
            << ",\"geometrySource\":\"" << geometrySourceToString(diag.geometrySource) << "\""
            << ",\"axSummary\":\"" << jsonEscape(diag.summary) << "\"";
        if (auto c = diag.anchorRect(); c.has_value()) {
            oss << ",\"composerRect\":{\"x\":" << static_cast<int>(c->x)
                << ",\"y\":" << static_cast<int>(c->y)
                << ",\"width\":" << static_cast<int>(c->width)
                << ",\"height\":" << static_cast<int>(c->height) << "}";
        }
        oss << ",\"axDebugSample\":[";
        for (size_t i = 0; i < diag.debugSample.size(); ++i) {
            if (i > 0) oss << ",";
            oss << "\"" << jsonEscape(diag.debugSample[i]) << "\"";
        }
        oss << "]";
    }

    oss << "}\n";
    std::cout << oss.str() << std::flush;
    return 0;
}

} // namespace

} // namespace agy

int wmain(int argc, wchar_t** argv) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

    std::wstring argStateDir;
    bool argStandalone = false;
    bool argSelfCheck = false;
    bool argDumpUia = false;

    for (int i = 1; i < argc; ++i) {
        std::wstring a(argv[i]);
        const std::wstring prefix = L"--state-dir=";
        if (a.rfind(prefix, 0) == 0) {
            argStateDir = a.substr(prefix.size());
        } else if (a == L"--preview-standalone") {
            argStandalone = true;
        } else if (a == L"--self-check") {
            argSelfCheck = true;
        } else if (a == L"--dump-uia" || a == L"--dump-ax") {
            argDumpUia = true;
        }
    }

    if (argSelfCheck || argDumpUia) {
        return agy::runSelfCheckOrDump(argStateDir, argDumpUia);
    }

    // Detach console in daemon GUI mode so no console window ever flashes on desktop
    FreeConsole();

    agy::OverlayController controller(argStateDir, argStandalone);
    return controller.run(GetModuleHandleW(nullptr));
}
