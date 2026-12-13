#pragma once

#include "Config.hpp"

#include <cstdint>

namespace agy {

struct TrackedWindowState {
    bool antigravityRunning = false;
    bool antigravityFrontmost = false;
    uint32_t antigravityPID = 0;
    HWND targetHwnd = nullptr;
    RECT targetRect{ 0, 0, 0, 0 }; // Screen-space physical pixels (DWM extended frame bounds)
    bool hasTargetFrame = false;
    UINT dpi = 96;

    float width() const { return static_cast<float>(targetRect.right - targetRect.left); }
    float height() const { return static_cast<float>(targetRect.bottom - targetRect.top); }
    float dpiScale() const { return static_cast<float>(dpi) / 96.0f; }

    bool operator==(const TrackedWindowState& o) const {
        return antigravityRunning == o.antigravityRunning
            && antigravityFrontmost == o.antigravityFrontmost
            && antigravityPID == o.antigravityPID
            && targetHwnd == o.targetHwnd
            && hasTargetFrame == o.hasTargetFrame
            && dpi == o.dpi
            && targetRect.left == o.targetRect.left
            && targetRect.top == o.targetRect.top
            && targetRect.right == o.targetRect.right
            && targetRect.bottom == o.targetRect.bottom;
    }
    bool operator!=(const TrackedWindowState& o) const { return !(*this == o); }
};

class AntigravityWindowTracker {
public:
    TrackedWindowState currentSnapshot(HWND selfOverlayHwnd) const;
    static bool isAntigravityProcess(uint32_t pid);
    static bool isWindowDarkMode();
    static bool isSystemReduceMotionEnabled();
};

} // namespace agy
