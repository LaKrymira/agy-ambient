#pragma once

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace agy {

constexpr const char* kOverlayVersion = "2.4.0";

struct RectF {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;

    float left() const { return x; }
    float top() const { return y; }
    float right() const { return x + width; }
    float bottom() const { return y + height; }
    float midX() const { return x + width * 0.5f; }
    float midY() const { return y + height * 0.5f; }
    bool empty() const { return width <= 0.0f || height <= 0.0f; }

    RectF inset(float dx, float dy) const {
        return { x + dx, y + dy, width - dx * 2.0f, height - dy * 2.0f };
    }

    bool contains(float px, float py) const {
        return px >= left() && px <= right() && py >= top() && py <= bottom();
    }

    bool intersects(const RectF& other) const {
        return !(right() < other.left() || other.right() < left()
              || bottom() < other.top() || other.bottom() < top());
    }

    RectF intersected(const RectF& other) const {
        float l = (left() > other.left()) ? left() : other.left();
        float t = (top() > other.top()) ? top() : other.top();
        float r = (right() < other.right()) ? right() : other.right();
        float b = (bottom() < other.bottom()) ? bottom() : other.bottom();
        if (r <= l || b <= t) return { 0, 0, 0, 0 };
        return { l, t, r - l, b - t };
    }

    bool operator==(const RectF& o) const {
        return x == o.x && y == o.y && width == o.width && height == o.height;
    }
    bool operator!=(const RectF& o) const { return !(*this == o); }
};

struct AxHintsConfig {
    int minComposerWidth = 220;
    int maxComposerHeight = 340;
    double welcomeCenterMinYRatio = 0.22;
    int maxNodes = 480;
    std::vector<std::string> composerKeywords = {
        "ask", "message", "reply", "chat", "prompt", "anything", "composer",
        "输入", "提问", "发送", "对话"
    };
    std::vector<std::string> ignoreKeywords = {
        "search", "filter", "find", "搜索", "筛选", "查找", "wallpaper", "本地图片路径"
    };
};

struct StandbyConfig {
    std::string backdropPreset = "aurora-night";
    std::string customImagePath;
    int imageBlur = 10;
    double imageDim = 0.28;
    bool showClock = true;
    bool showParticles = true;
};

struct AmbientConfig {
    int version = 2;
    bool enabled = true;
    std::string preset = "frost";
    std::string scope = "composer";
    double density = 0.55;
    double speed = 0.48;
    double opacity = 0.72;
    int composerHeight = 170;
    int composerSidePad = 28;
    int sidebarInset = 260;
    int composerBottomMargin = 12;
    double frostGlow = 0.52;
    bool borderEffect = true;
    double borderEffectStrength = 0.78;
    bool cursorBreeze = true;
    double breezeStrength = 0.55;
    bool reduceMotionRespect = true;
    bool axStrictHide = true;
    AxHintsConfig axHints;
    StandbyConfig standby;
    std::string updatedAt;

    static AmbientConfig clamped(AmbientConfig c);
};

struct OverlayCommandPayload {
    std::string id;
    std::string type;
};

struct OverlayStatusPayload {
    bool running = false;
    uint32_t pid = 0;
    std::string version = kOverlayVersion;
    std::string platform = "win32";
    std::string preset = "frost";
    std::string scope = "composer";
    bool enabled = true;
    bool attached = false;
    bool visible = false;
    bool accessibilityGranted = true;
    std::string pageMode = "inactive";
    std::string geometrySource = "none";
    std::optional<RectF> composerBounds;
    std::optional<RectF> editableBounds;
    std::string axSummary;
    std::vector<std::string> axDebugSample;
    bool reduceMotionActive = false;
    std::optional<RectF> windowBounds;
    std::string updatedAt;
};

// UTF-8 / UTF-16 conversion helpers
std::wstring utf8ToWide(const std::string& s);
std::string wideToUtf8(const std::wstring& w);
std::string toLowerAscii(std::string s);
std::string jsonEscape(const std::string& s);
std::string isoNowUtc();

class StateStore {
public:
    explicit StateStore(const std::wstring& customStateDir);

    std::wstring stateDir() const { return stateDir_; }
    std::wstring configPath() const { return configPath_; }
    std::wstring statusPath() const { return statusPath_; }
    std::wstring commandPath() const { return commandPath_; }
    std::wstring pidPath() const { return pidPath_; }

    AmbientConfig readConfig();
    void writeConfig(const AmbientConfig& cfg);
    void writeStatus(const OverlayStatusPayload& status);
    void writePidFile();
    void removePidFileIfOwned();
    void terminateExistingInstanceIfNeeded();

    // Poll-friendly check called from UI timer (fast metadata check, zero overhead)
    bool pollConfigChange(AmbientConfig& outConfig);
    std::optional<OverlayCommandPayload> pollCommand();

private:
    std::wstring stateDir_;
    std::wstring configPath_;
    std::wstring statusPath_;
    std::wstring commandPath_;
    std::wstring pidPath_;

    uint64_t lastConfigWriteTime_ = 0;
    std::string lastCommandId_;

    bool writeFileAtomic(const std::wstring& path, const std::string& utf8Content);
    std::optional<std::string> readFileUtf8(const std::wstring& path);
    uint64_t getFileMTime(const std::wstring& path);
    void ensureDir();
};

} // namespace agy
