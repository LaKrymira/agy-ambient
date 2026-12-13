#pragma once

#include "Config.hpp"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

namespace agy {

enum class PageMode {
    WelcomeStandby,
    ActiveChat,
    NoComposer,
    Unavailable,
    WarmingUp,
    Inactive
};

enum class GeometrySource {
    Card,
    Editable,
    None
};

const char* pageModeToString(PageMode m);
const char* geometrySourceToString(GeometrySource s);

struct UIATrackingSnapshot {
    uint64_t generation = 0;
    bool uiaReady = true;
    PageMode pageMode = PageMode::Inactive;
    GeometrySource geometrySource = GeometrySource::None;
    std::optional<RectF> editableRect;      // Window-local physical pixels (top-down y=0)
    std::optional<RectF> verifiedCardRect;  // Measured enclosing composer card rect
    bool needsWarmupRetry = false;
    std::string summary = "等待 Antigravity 激活";
    std::vector<std::string> debugSample;

    std::optional<RectF> anchorRect() const {
        return verifiedCardRect.has_value() ? verifiedCardRect : editableRect;
    }

    bool operator==(const UIATrackingSnapshot& o) const {
        return generation == o.generation
            && uiaReady == o.uiaReady
            && pageMode == o.pageMode
            && geometrySource == o.geometrySource
            && editableRect == o.editableRect
            && verifiedCardRect == o.verifiedCardRect
            && needsWarmupRetry == o.needsWarmupRetry
            && summary == o.summary;
    }
    bool operator!=(const UIATrackingSnapshot& o) const { return !(*this == o); }
};

class UIATracker {
public:
    UIATracker();
    ~UIATracker();

    UIATracker(const UIATracker&) = delete;
    UIATracker& operator=(const UIATracker&) = delete;

    void start(HWND notifyHwnd, UINT notifyMessage);
    void stop();
    void invalidateCache(bool clearHysteresis);

    void probeAsync(
        uint64_t generation,
        uint32_t pid,
        HWND targetHwnd,
        RECT targetRect,
        float dpiScale,
        bool antigravityFrontmost,
        const AxHintsConfig& hints,
        bool forceFullScan
    );

    UIATrackingSnapshot latestSnapshot() const;

    static bool checkUiaAvailableSync();
    static UIATrackingSnapshot dumpDiagnosticsSync(
        uint32_t pid,
        HWND targetHwnd,
        RECT targetRect,
        float dpiScale,
        const AxHintsConfig& hints
    );

private:
    struct ProbeRequest {
        uint64_t generation = 0;
        uint32_t pid = 0;
        HWND targetHwnd = nullptr;
        RECT targetRect{ 0, 0, 0, 0 };
        float dpiScale = 1.0f;
        bool antigravityFrontmost = false;
        AxHintsConfig hints;
        bool forceFullScan = false;
    };

    void workerLoop();

    HWND notifyHwnd_ = nullptr;
    UINT notifyMsg_ = 0;

    mutable std::mutex mutex_;
    std::condition_variable cv_;
    bool running_ = false;
    bool hasPending_ = false;
    bool clearCacheFlag_ = false;
    bool clearHysteresisFlag_ = false;
    uint64_t latestGen_ = 0;
    ProbeRequest pendingReq_;
    UIATrackingSnapshot latestSnap_;
    std::thread worker_;
};

} // namespace agy
