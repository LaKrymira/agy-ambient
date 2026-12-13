#include "ParticleEngine.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace agy {

namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kTwoPi = 6.28318530717958647692f;
constexpr float kRadToDeg = 57.2957795130823208768f;

double nowSec() {
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

} // namespace

Direct2DParticleEngine::Direct2DParticleEngine()
    : lastTickSec_(nowSec()), rng_(static_cast<uint32_t>(GetTickCount64() ^ GetCurrentProcessId())) {}

Direct2DParticleEngine::~Direct2DParticleEngine() {
    shutdown();
}

bool Direct2DParticleEngine::initialize() {
    if (!factory_) {
        HRESULT hr = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, factory_.GetAddressOf());
        if (FAILED(hr) || !factory_) return false;
    }
    if (!roundStroke_) {
        D2D1_STROKE_STYLE_PROPERTIES sp = D2D1::StrokeStyleProperties(
            D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_LINE_JOIN_ROUND
        );
        factory_->CreateStrokeStyle(sp, nullptr, 0, &roundStroke_);
    }
    buildUnitGeometries();
    return ensureRenderTarget();
}

void Direct2DParticleEngine::shutdown() {
    releaseRenderTarget();
    releaseBackBuffer();
    sakuraUnitGeo_.Reset();
    starUnitGeo_.Reset();
    roundStroke_.Reset();
    factory_.Reset();
}

void Direct2DParticleEngine::buildUnitGeometries() {
    if (!factory_) return;

    if (!sakuraUnitGeo_) {
        ComPtr<ID2D1PathGeometry> geo;
        if (SUCCEEDED(factory_->CreatePathGeometry(&geo))) {
            ComPtr<ID2D1GeometrySink> sink;
            if (SUCCEEDED(geo->Open(&sink))) {
                // Soft notched sakura petal silhouette in unit scale (matching Swift sakuraPetalPath)
                sink->BeginFigure(D2D1::Point2F(0.0f, -0.85f), D2D1_FIGURE_BEGIN_FILLED);
                sink->AddBezier(D2D1::BezierSegment(
                    D2D1::Point2F(0.92f, -0.45f),
                    D2D1::Point2F(0.82f, 0.45f),
                    D2D1::Point2F(0.16f, 0.78f)
                ));
                sink->AddLine(D2D1::Point2F(0.0f, 0.56f));
                sink->AddLine(D2D1::Point2F(-0.16f, 0.78f));
                sink->AddBezier(D2D1::BezierSegment(
                    D2D1::Point2F(-0.82f, 0.45f),
                    D2D1::Point2F(-0.92f, -0.45f),
                    D2D1::Point2F(0.0f, -0.85f)
                ));
                sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                if (SUCCEEDED(sink->Close())) {
                    sakuraUnitGeo_ = geo;
                }
            }
        }
    }

    if (!starUnitGeo_) {
        ComPtr<ID2D1PathGeometry> geo;
        if (SUCCEEDED(factory_->CreatePathGeometry(&geo))) {
            ComPtr<ID2D1GeometrySink> sink;
            if (SUCCEEDED(geo->Open(&sink))) {
                const float ir = 0.16f;
                sink->BeginFigure(D2D1::Point2F(0.0f, -1.0f), D2D1_FIGURE_BEGIN_FILLED);
                sink->AddLine(D2D1::Point2F(ir, -ir));
                sink->AddLine(D2D1::Point2F(1.0f, 0.0f));
                sink->AddLine(D2D1::Point2F(ir, ir));
                sink->AddLine(D2D1::Point2F(0.0f, 1.0f));
                sink->AddLine(D2D1::Point2F(-ir, ir));
                sink->AddLine(D2D1::Point2F(-1.0f, 0.0f));
                sink->AddLine(D2D1::Point2F(-ir, -ir));
                sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                if (SUCCEEDED(sink->Close())) {
                    starUnitGeo_ = geo;
                }
            }
        }
    }
}

bool Direct2DParticleEngine::ensureRenderTarget() {
    if (rt_) return true;
    if (!factory_) return false;
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f, 96.0f,
        D2D1_RENDER_TARGET_USAGE_NONE,
        D2D1_FEATURE_LEVEL_DEFAULT
    );
    HRESULT hr = factory_->CreateDCRenderTarget(&props, &rt_);
    if (FAILED(hr) || !rt_) return false;
    rt_->SetAntialiasMode(D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    rt_->CreateSolidColorBrush(D2D1::ColorF(1.0f, 1.0f, 1.0f, 1.0f), &solidBrush_);
    rt_->CreateLayer(nullptr, &clipLayer_);
    return solidBrush_ != nullptr;
}

void Direct2DParticleEngine::releaseRenderTarget() {
    clipLayer_.Reset();
    solidBrush_.Reset();
    rt_.Reset();
}

bool Direct2DParticleEngine::ensureBackBuffer(int w, int h) {
    if (w <= 0 || h <= 0) return false;
    if (memDC_ && dibBitmap_ && dibW_ == w && dibH_ == h) return true;

    releaseBackBuffer();
    HDC screenDC = GetDC(nullptr);
    memDC_ = CreateCompatibleDC(screenDC);
    ReleaseDC(nullptr, screenDC);
    if (!memDC_) return false;

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = w;
    bmi.bmiHeader.biHeight = -h; // Top-down 32-bit BGRA
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    dibBitmap_ = CreateDIBSection(memDC_, &bmi, DIB_RGB_COLORS, &dibBits_, nullptr, 0);
    if (!dibBitmap_ || !dibBits_) {
        releaseBackBuffer();
        return false;
    }
    oldBitmap_ = SelectObject(memDC_, dibBitmap_);
    dibW_ = w;
    dibH_ = h;
    std::memset(dibBits_, 0, static_cast<size_t>(w) * static_cast<size_t>(h) * 4);
    return true;
}

void Direct2DParticleEngine::releaseBackBuffer() {
    if (memDC_) {
        if (oldBitmap_) {
            SelectObject(memDC_, oldBitmap_);
            oldBitmap_ = nullptr;
        }
        DeleteDC(memDC_);
        memDC_ = nullptr;
    }
    if (dibBitmap_) {
        DeleteObject(dibBitmap_);
        dibBitmap_ = nullptr;
    }
    dibBits_ = nullptr;
    dibW_ = 0;
    dibH_ = 0;
}

void Direct2DParticleEngine::setConfig(const AmbientConfig& cfg) {
    bool resetNeeded = (cfg.preset != config_.preset || cfg.scope != config_.scope);
    config_ = cfg;
    if (resetNeeded) {
        needsParticleReset_ = true;
        needsBorderReset_ = true;
    }
    RectF z = activeParticleZoneRect();
    if (!z.empty()) adjustParticlePopulation(z);
}

void Direct2DParticleEngine::setUiaSnapshot(const UIATrackingSnapshot& snap) {
    uiaSnap_ = snap;
    auto newAnchor = snap.anchorRect();
    if (newAnchor.has_value()) {
        if (currentAnchorRect_.has_value()) {
            const RectF& prev = *currentAnchorRect_;
            const RectF& na = *newAnchor;
            float dx = std::fabs(na.x - prev.x);
            float dy = std::fabs(na.y - prev.y);
            float dw = std::fabs(na.width - prev.width);
            float dh = std::fabs(na.height - prev.height);
            currentAnchorRect_ = na;
            float s = dpiScale_;
            bool isVerticalTypingGrowth = (dx <= 10.0f * s && dy <= 110.0f * s && dw <= 16.0f * s && dh <= 110.0f * s);
            if (!isVerticalTypingGrowth) {
                if ((dx + dy + dw + dh) > 12.0f * s) needsParticleReset_ = true;
                if ((dx + dy + dw + dh) > 48.0f * s) needsBorderReset_ = true;
            }
        } else {
            currentAnchorRect_ = newAnchor;
            needsParticleReset_ = true;
            needsBorderReset_ = true;
        }
    } else {
        currentAnchorRect_.reset();
        borderPetals_.clear();
        borderFireflies_.clear();
        needsBorderReset_ = true;
    }
}

void Direct2DParticleEngine::setViewport(int width, int height, float dpiScale) {
    bool changed = (std::abs(width - width_) > 24 || std::abs(height - height_) > 24);
    width_ = width;
    height_ = height;
    dpiScale_ = std::max(0.75f, dpiScale);
    if (changed) needsParticleReset_ = true;
}

void Direct2DParticleEngine::setThemeAndMotion(bool isDark, bool systemReduceMotion) {
    isDark_ = isDark;
    systemReduceMotion_ = systemReduceMotion;
    reduceMotionActive_ = config_.reduceMotionRespect && systemReduceMotion_;
}

bool Direct2DParticleEngine::hasTrustedComposerMatch() const {
    return uiaSnap_.uiaReady
        && (uiaSnap_.pageMode == PageMode::ActiveChat || uiaSnap_.pageMode == PageMode::WelcomeStandby)
        && currentAnchorRect_.has_value();
}

RectF Direct2DParticleEngine::strictComposerMaskRect() const {
    if (!hasTrustedComposerMatch() || !currentAnchorRect_.has_value()) return { 0, 0, 0, 0 };
    const RectF& a = *currentAnchorRect_;
    float s = dpiScale_;
    RectF halo{
        a.x - 10.0f * s,
        a.y - 18.0f * s,
        a.width + 20.0f * s,
        a.height + 26.0f * s
    };
    RectF bounds{ 0.0f, 0.0f, static_cast<float>(width_), static_cast<float>(height_) };
    RectF clipped = halo.intersected(bounds);
    if (clipped.width <= 40.0f * s || clipped.height <= 20.0f * s) return { 0, 0, 0, 0 };
    return clipped;
}

RectF Direct2DParticleEngine::activeParticleZoneRect() const {
    if (width_ <= 40 || height_ <= 40) return { 0, 0, 0, 0 };
    if (config_.scope == "window") {
        return { 0.0f, 0.0f, static_cast<float>(width_), static_cast<float>(height_) };
    }
    return strictComposerMaskRect();
}

void Direct2DParticleEngine::clearOnLoss(HWND hwnd, POINT winOrigin) {
    currentAnchorRect_.reset();
    particles_.clear();
    borderPetals_.clear();
    borderFireflies_.clear();
    needsParticleReset_ = true;
    needsBorderReset_ = true;
    if (hwnd && width_ > 0 && height_ > 0 && ensureBackBuffer(width_, height_)) {
        std::memset(dibBits_, 0, static_cast<size_t>(dibW_) * static_cast<size_t>(dibH_) * 4);
        HDC screenDC = GetDC(nullptr);
        POINT ptSrc{ 0, 0 };
        SIZE szWnd{ dibW_, dibH_ };
        BLENDFUNCTION blend{ AC_SRC_OVER, 0, 0, AC_SRC_ALPHA };
        UpdateLayeredWindow(hwnd, screenDC, &winOrigin, &szWnd, memDC_, &ptSrc, 0, &blend, ULW_ALPHA);
        ReleaseDC(nullptr, screenDC);
    }
}

float Direct2DParticleEngine::randRange(float a, float b) {
    std::uniform_real_distribution<float> dist(a, b);
    return dist(rng_);
}

int Direct2DParticleEngine::randInt(int a, int b) {
    std::uniform_int_distribution<int> dist(a, b);
    return dist(rng_);
}

float Direct2DParticleEngine::smoothstep(float e0, float e1, float x) {
    if (e1 == e0) return (x >= e1) ? 1.0f : 0.0f;
    float t = std::clamp((x - e0) / (e1 - e0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

int Direct2DParticleEngine::targetParticleCount(const RectF& zone) const {
    float s = dpiScale_;
    float normArea = (zone.width / s) * (zone.height / s);
    float areaFactor = std::clamp(normArea / (720.0f * 110.0f), 0.45f, 2.2f);
    double base = 36.0;
    if (config_.preset == "frost") base = 48.0;
    else if (config_.preset == "sakura") base = 24.0;
    else if (config_.preset == "firefly") base = 18.0;
    double reduceScale = reduceMotionActive_ ? 0.55 : 1.0;
    int count = static_cast<int>(std::llround(base * config_.density * static_cast<double>(areaFactor) * reduceScale));
    return std::clamp(count, 8, 140);
}

void Direct2DParticleEngine::resetParticles(const RectF& zone) {
    int count = targetParticleCount(zone);
    particles_.clear();
    particles_.reserve(static_cast<size_t>(count));
    for (int i = 0; i < count; ++i) {
        particles_.push_back(spawnParticle(zone, SpawnEdge::Random));
    }
}

void Direct2DParticleEngine::adjustParticlePopulation(const RectF& zone) {
    if (zone.width <= 20.0f || zone.height <= 20.0f) return;
    int target = targetParticleCount(zone);
    while (static_cast<int>(particles_.size()) < target) {
        particles_.push_back(spawnParticle(zone, SpawnEdge::Random));
    }
    if (static_cast<int>(particles_.size()) > target + 20) {
        particles_.resize(static_cast<size_t>(target + 20));
    }
}

Direct2DParticleEngine::Particle Direct2DParticleEngine::spawnParticle(const RectF& zone, SpawnEdge edge) {
    float s = dpiScale_;
    float depth = randRange(0.25f, 1.0f);
    float x = randRange(zone.left(), zone.right());
    float y = 0.0f;
    switch (edge) {
        case SpawnEdge::Random: y = randRange(zone.top(), zone.bottom()); break;
        case SpawnEdge::Top:    y = zone.top() - randRange(0.0f, 8.0f * s); break;
        case SpawnEdge::Bottom: y = zone.bottom() + randRange(0.0f, 8.0f * s); break;
    }

    Particle p;
    p.x = x;
    p.y = y;
    p.depth = depth;
    p.phase = randRange(0.0f, kTwoPi);

    if (config_.preset == "frost") {
        bool isCrystal = depth > 0.80f && randRange(0.0f, 1.0f) < 0.45f;
        p.vx = randRange(-4.0f, 6.0f) * depth * s;
        p.vy = (14.0f + depth * 28.0f) * randRange(0.85f, 1.18f) * s;
        p.size = (isCrystal ? randRange(3.8f, 5.6f) : (1.0f + depth * 2.2f + randRange(0.0f, 0.6f))) * s;
        p.freq = randRange(0.7f, 1.8f);
        p.rotation = randRange(0.0f, kTwoPi);
        p.rotSpeed = randRange(-0.9f, 0.9f);
        p.alpha = 0.30f + depth * 0.60f;
        p.variant = isCrystal ? 2 : (depth > 0.55f ? 1 : 0);
    } else if (config_.preset == "sakura") {
        p.vx = (6.0f + depth * 12.0f) * randRange(0.6f, 1.35f) * s;
        p.vy = (13.0f + depth * 22.0f) * randRange(0.8f, 1.2f) * s;
        p.size = (3.8f + depth * 3.6f) * s;
        p.freq = randRange(0.9f, 2.1f);
        p.rotation = randRange(0.0f, kTwoPi);
        p.rotSpeed = randRange(-1.4f, 1.4f);
        p.tumble = randRange(0.0f, kTwoPi);
        p.tumbleSpeed = randRange(1.1f, 2.4f);
        p.alpha = 0.38f + depth * 0.50f;
        p.variant = randInt(0, 2);
    } else if (config_.preset == "firefly") {
        p.vx = randRange(-5.0f, 5.0f) * s;
        p.vy = (5.0f + depth * 10.0f) * randRange(0.6f, 1.25f) * s;
        p.size = (1.6f + depth * 2.1f) * s;
        p.freq = randRange(0.55f, 1.35f);
        p.tumble = randRange(0.0f, kTwoPi);
        p.tumbleSpeed = randRange(1.4f, 2.8f);
        p.alpha = 0.42f + depth * 0.52f;
        p.variant = randInt(0, 1);
    } else {
        bool isGlint = depth > 0.72f && randRange(0.0f, 1.0f) < 0.38f;
        p.vx = randRange(-4.0f, 5.0f) * depth * s;
        p.vy = (5.0f + depth * 11.0f) * randRange(0.75f, 1.25f) * s;
        p.size = (isGlint ? randRange(3.0f, 4.6f) : (0.9f + depth * 1.4f)) * s;
        p.freq = randRange(0.6f, 1.6f);
        p.rotation = randRange(0.0f, kTwoPi);
        p.rotSpeed = randRange(-0.35f, 0.35f);
        p.tumble = randRange(0.0f, kTwoPi);
        p.tumbleSpeed = randRange(0.9f, 2.1f);
        p.alpha = 0.28f + depth * 0.62f;
        p.variant = isGlint ? 2 : randInt(0, 1);
    }
    return p;
}

int Direct2DParticleEngine::targetBorderPetalCap() const {
    int cap = static_cast<int>(std::llround(20.0 + 30.0 * config_.borderEffectStrength));
    return std::clamp(cap, 16, 54);
}

void Direct2DParticleEngine::resetBorderDecorations() {
    borderPetals_.clear();
    borderFireflies_.clear();
}

void Direct2DParticleEngine::seedBorderDecorations(const RectF& /*card*/) {
    float s = dpiScale_;
    if (config_.preset == "sakura" && borderPetals_.empty()) {
        int seedCount = std::max(10, static_cast<int>(std::llround(static_cast<double>(targetBorderPetalCap()) * 0.56)));
        for (int i = 0; i < seedCount; ++i) {
            float u = (i % 3 == 0) ? randRange(0.015f, 0.20f)
                    : (i % 3 == 1) ? randRange(0.80f, 0.985f)
                                   : randRange(0.18f, 0.82f);
            bool isBottom = (i % 7 == 0) && (u < 0.16f || u > 0.84f);
            float edgeWeight = (u < 0.22f || u > 0.78f) ? 1.0f : 0.45f;
            BorderSakuraPetal bp;
            bp.u = u;
            bp.isBottom = isBottom;
            bp.pileHeight = randRange(0.0f, 5.2f * edgeWeight) * s;
            bp.size = randRange(3.9f, 6.4f) * s;
            bp.rotation = randRange(-0.95f, 0.95f);
            bp.tumble = randRange(0.0f, kTwoPi);
            bp.variant = randInt(0, 2);
            bp.alpha = randRange(0.55f, 0.88f);
            bp.targetAlpha = randRange(0.68f, 0.92f);
            bp.flutterPhase = randRange(0.0f, kTwoPi);
            bp.flutterSpeed = randRange(0.9f, 2.1f);
            borderPetals_.push_back(bp);
        }
    } else if (config_.preset == "firefly" && borderFireflies_.empty()) {
        const int count = 14;
        for (int i = 0; i < count; ++i) {
            float baseT = (static_cast<float>(i) + randRange(0.15f, 0.85f)) / static_cast<float>(count);
            BorderFirefly bf;
            bf.t = baseT;
            bf.radialOffset = randRange(-1.5f, 5.5f) * s;
            bf.size = randRange(1.8f, 3.2f) * s;
            bf.phase = randRange(0.0f, kTwoPi);
            bf.freq = randRange(1.1f, 2.4f);
            bf.variant = randInt(0, 1);
            bf.alpha = 1.0f;
            borderFireflies_.push_back(bf);
        }
    }
}

void Direct2DParticleEngine::settleSakuraPetal(float u, const Particle& src) {
    float s = dpiScale_;
    int cap = targetBorderPetalCap();
    if (static_cast<int>(borderPetals_.size()) >= cap) {
        if (!borderPetals_.empty()) borderPetals_.erase(borderPetals_.begin());
    }
    int nearby = 0;
    for (const auto& bp : borderPetals_) {
        if (!bp.isBottom && std::fabs(bp.u - u) < 0.045f) ++nearby;
    }
    float edgeBias = (u < 0.22f || u > 0.78f) ? 1.15f : 0.72f;
    float pileH = std::min(7.5f * s, static_cast<float>(nearby) * 1.55f * edgeBias * s + randRange(0.0f, 1.4f * s));
    BorderSakuraPetal bp;
    bp.u = std::clamp(u, 0.012f, 0.988f);
    bp.isBottom = false;
    bp.pileHeight = pileH;
    bp.size = std::clamp(src.size, 3.8f * s, 6.8f * s);
    bp.rotation = randRange(-0.85f, 0.85f);
    bp.tumble = src.tumble;
    bp.variant = src.variant;
    bp.alpha = 0.25f;
    bp.targetAlpha = randRange(0.70f, 0.94f);
    bp.flutterPhase = randRange(0.0f, kTwoPi);
    bp.flutterSpeed = randRange(1.0f, 2.2f);
    borderPetals_.push_back(bp);
}

// Top-down coordinates: top edge is card.top(); corners curve DOWNWARD (+Y) from card.top()
float Direct2DParticleEngine::roundedTopLedgeY(float x, const RectF& card, float cornerR) {
    if (x < card.left() + cornerR) {
        float dx = (card.left() + cornerR) - x;
        float dy = std::sqrt(std::max(0.0f, cornerR * cornerR - dx * dx));
        return (card.top() + cornerR) - dy;
    }
    if (x > card.right() - cornerR) {
        float dx = x - (card.right() - cornerR);
        float dy = std::sqrt(std::max(0.0f, cornerR * cornerR - dx * dx));
        return (card.top() + cornerR) - dy;
    }
    return card.top();
}

// Clockwise perimeter sampling in top-down screen coordinates (start: top-left after corner)
Direct2DParticleEngine::PerimPoint Direct2DParticleEngine::roundedRectPerimeterPoint(const RectF& rect, float cornerR, float t) {
    float r = std::min(cornerR, std::min(rect.width, rect.height) * 0.48f);
    float straightW = std::max(0.0f, rect.width - 2.0f * r);
    float straightH = std::max(0.0f, rect.height - 2.0f * r);
    float arcLen = 0.5f * kPi * r;
    float total = 2.0f * straightW + 2.0f * straightH + 4.0f * arcLen;
    if (total <= 0.001f) {
        return { rect.midX(), rect.midY(), 0.0f, -1.0f, 0.0f, true, false };
    }

    float wrapped = std::fmod(t, 1.0f);
    if (wrapped < 0.0f) wrapped += 1.0f;
    float d = wrapped * total;

    // 1. Top edge (left -> right), normal = (0, -1)
    if (d <= straightW) {
        float u = (straightW > 0.0f) ? (d / straightW) : 0.5f;
        float cornerness = std::max(0.0f, 1.0f - std::min(u, 1.0f - u) / 0.22f);
        return { rect.left() + r + d, rect.top(), 0.0f, -1.0f, cornerness, true, false };
    }
    d -= straightW;

    // 2. Top-right arc (-pi/2 -> 0)
    if (d <= arcLen) {
        float ang = -0.5f * kPi + (d / std::max(arcLen, 0.001f)) * (0.5f * kPi);
        float cx = rect.right() - r;
        float cy = rect.top() + r;
        return { cx + std::cos(ang) * r, cy + std::sin(ang) * r, std::cos(ang), std::sin(ang), 1.0f, ang < -0.35f, false };
    }
    d -= arcLen;

    // 3. Right edge (top -> bottom), normal = (+1, 0)
    if (d <= straightH) {
        float u = (straightH > 0.0f) ? (d / straightH) : 0.5f;
        float cornerness = std::max(0.0f, 1.0f - std::min(u, 1.0f - u) / 0.35f);
        return { rect.right(), rect.top() + r + d, 1.0f, 0.0f, cornerness * 0.75f, false, false };
    }
    d -= straightH;

    // 4. Bottom-right arc (0 -> +pi/2)
    if (d <= arcLen) {
        float ang = (d / std::max(arcLen, 0.001f)) * (0.5f * kPi);
        float cx = rect.right() - r;
        float cy = rect.bottom() - r;
        return { cx + std::cos(ang) * r, cy + std::sin(ang) * r, std::cos(ang), std::sin(ang), 1.0f, false, ang > 0.35f };
    }
    d -= arcLen;

    // 5. Bottom edge (right -> left), normal = (0, +1)
    if (d <= straightW) {
        float u = (straightW > 0.0f) ? (d / straightW) : 0.5f;
        float cornerness = std::max(0.0f, 1.0f - std::min(u, 1.0f - u) / 0.22f);
        return { rect.right() - r - d, rect.bottom(), 0.0f, 1.0f, cornerness * 0.85f, false, true };
    }
    d -= straightW;

    // 6. Bottom-left arc (+pi/2 -> +pi)
    if (d <= arcLen) {
        float ang = 0.5f * kPi + (d / std::max(arcLen, 0.001f)) * (0.5f * kPi);
        float cx = rect.left() + r;
        float cy = rect.bottom() - r;
        return { cx + std::cos(ang) * r, cy + std::sin(ang) * r, std::cos(ang), std::sin(ang), 1.0f, false, ang < (kPi - 0.35f) };
    }
    d -= arcLen;

    // 7. Left edge (bottom -> top), normal = (-1, 0)
    if (d <= straightH) {
        float u = (straightH > 0.0f) ? (d / straightH) : 0.5f;
        float cornerness = std::max(0.0f, 1.0f - std::min(u, 1.0f - u) / 0.35f);
        return { rect.left(), rect.bottom() - r - d, -1.0f, 0.0f, cornerness * 0.75f, false, false };
    }
    d -= straightH;

    // 8. Top-left arc (+pi -> +3pi/2)
    float ang = kPi + (d / std::max(arcLen, 0.001f)) * (0.5f * kPi);
    float cx = rect.left() + r;
    float cy = rect.top() + r;
    return { cx + std::cos(ang) * r, cy + std::sin(ang) * r, std::cos(ang), std::sin(ang), 1.0f, ang > (kPi + 0.35f), false };
}

void Direct2DParticleEngine::stepBorderDecorations(float dt, const RectF& card, bool hasCursor, float cx, float cy, float breezePower) {
    seedBorderDecorations(card);
    float s = dpiScale_;
    float cornerR = std::min(16.0f * s, card.height * 0.28f);

    if (config_.preset == "sakura") {
        float cursorSpeed = std::hypot(smoothCursorVx_, smoothCursorVy_);
        for (int idx = static_cast<int>(borderPetals_.size()) - 1; idx >= 0; --idx) {
            auto& bp = borderPetals_[static_cast<size_t>(idx)];
            bp.age += dt;
            if (bp.alpha < bp.targetAlpha) {
                bp.alpha = std::min(bp.targetAlpha, bp.alpha + dt * 1.9f);
            }

            if (hasCursor && config_.cursorBreeze && !reduceMotionActive_ && breezePower > 0.01f) {
                float px = card.left() + bp.u * card.width;
                float py = bp.isBottom
                    ? (card.bottom() + 1.0f * s + bp.pileHeight * 0.5f)
                    : (roundedTopLedgeY(px, card, cornerR) - 1.2f * s - bp.pileHeight);
                float dx = px - cx;
                float dy = py - cy;
                float dist = std::hypot(dx, dy);
                if (dist < 62.0f * s && (cursorSpeed > 52.0f * s || dist < 24.0f * s)) {
                    float dirX = (dist > 1.0f) ? (dx / dist) : randRange(-1.0f, 1.0f);
                    Particle scattered;
                    scattered.x = px;
                    scattered.y = py - 2.0f * s;
                    scattered.vx = (dirX * 26.0f * s + smoothCursorVx_ * 0.26f) * breezePower;
                    scattered.vy = randRange(12.0f, 20.0f) * s;
                    scattered.breezeVx = std::clamp(dirX * 55.0f * s + smoothCursorVx_ * 0.35f, -150.0f * s, 150.0f * s);
                    scattered.breezeVy = -std::clamp(std::fabs(smoothCursorVy_) * 0.30f + randRange(38.0f, 76.0f) * s, 28.0f * s, 110.0f * s);
                    scattered.size = bp.size;
                    scattered.depth = 0.85f;
                    scattered.phase = randRange(0.0f, kTwoPi);
                    scattered.freq = randRange(1.2f, 2.2f);
                    scattered.rotation = bp.rotation;
                    scattered.rotSpeed = randRange(-3.4f, 3.4f);
                    scattered.tumble = bp.tumble;
                    scattered.tumbleSpeed = randRange(2.2f, 4.0f);
                    scattered.alpha = bp.alpha;
                    scattered.variant = bp.variant;
                    if (particles_.size() < 150) particles_.push_back(scattered);
                    borderPetals_.erase(borderPetals_.begin() + idx);
                }
            }
        }
    } else if (config_.preset == "firefly") {
        for (auto& bf : borderFireflies_) {
            if (bf.respawnCooldown > 0.0f) {
                bf.respawnCooldown = std::max(0.0f, bf.respawnCooldown - dt);
                bf.alpha = std::max(0.0f, bf.alpha - dt * 3.8f);
                if (bf.respawnCooldown == 0.0f) {
                    bf.t = randRange(0.0f, 1.0f);
                    bf.radialOffset = randRange(-1.5f, 5.5f) * s;
                }
            } else {
                bf.alpha = std::min(1.0f, bf.alpha + dt * 1.6f);
                if (hasCursor && config_.cursorBreeze && !reduceMotionActive_ && breezePower > 0.01f) {
                    PerimPoint sample = roundedRectPerimeterPoint(card, cornerR, bf.t);
                    float fx = sample.x + sample.nx * bf.radialOffset;
                    float fy = sample.y + sample.ny * bf.radialOffset;
                    if (std::hypot(fx - cx, fy - cy) < 42.0f * s) {
                        bf.respawnCooldown = randRange(1.8f, 3.6f);
                        Particle startled;
                        startled.x = fx;
                        startled.y = fy;
                        startled.vx = sample.nx * 24.0f * s + randRange(-12.0f, 12.0f) * s;
                        startled.vy = randRange(16.0f, 30.0f) * s;
                        startled.breezeVx = sample.nx * 32.0f * s;
                        startled.breezeVy = -26.0f * s;
                        startled.size = bf.size;
                        startled.depth = 0.9f;
                        startled.phase = randRange(0.0f, kTwoPi);
                        startled.freq = randRange(0.8f, 1.6f);
                        startled.tumble = bf.phase;
                        startled.tumbleSpeed = bf.freq;
                        startled.alpha = 0.85f;
                        startled.variant = bf.variant;
                        if (particles_.size() < 140) particles_.push_back(startled);
                    }
                }
            }
        }
    }
}

void Direct2DParticleEngine::stepFrame(bool hostVisible, POINT winOrigin) {
    double now = nowSec();
    float dt = std::clamp(static_cast<float>(now - lastTickSec_), 1.0f / 120.0f, 0.05f);
    lastTickSec_ = now;

    reduceMotionActive_ = config_.reduceMotionRespect && systemReduceMotion_;
    if (!hostVisible) return;

    RectF zone = activeParticleZoneRect();
    if (zone.width <= 20.0f || zone.height <= 20.0f) return;

    if (needsParticleReset_) {
        resetParticles(zone);
        needsParticleReset_ = false;
    } else {
        adjustParticlePopulation(zone);
    }

    if (needsBorderReset_) {
        resetBorderDecorations();
        needsBorderReset_ = false;
    }

    float motionFactor = reduceMotionActive_ ? 0.18f : 1.0f;
    float speedScale = static_cast<float>(config_.speed) * motionFactor;
    elapsed_ += dt * motionFactor;

    float s = dpiScale_;
    hasCurrentCursor_ = false;
    if (config_.cursorBreeze && !reduceMotionActive_) {
        POINT pt{};
        if (GetCursorPos(&pt)) {
            float lx = static_cast<float>(pt.x - winOrigin.x);
            float ly = static_cast<float>(pt.y - winOrigin.y);
            if (zone.inset(-60.0f * s, -60.0f * s).contains(lx, ly)) {
                hasCurrentCursor_ = true;
                currentCursorX_ = lx;
                currentCursorY_ = ly;
                if (hasLastCursor_) {
                    float instVx = std::clamp((lx - lastCursorX_) / std::max(dt, 0.008f), -480.0f * s, 480.0f * s);
                    float instVy = std::clamp((ly - lastCursorY_) / std::max(dt, 0.008f), -480.0f * s, 480.0f * s);
                    smoothCursorVx_ = smoothCursorVx_ * 0.72f + instVx * 0.28f;
                    smoothCursorVy_ = smoothCursorVy_ * 0.72f + instVy * 0.28f;
                }
                lastCursorX_ = lx;
                lastCursorY_ = ly;
                hasLastCursor_ = true;
            } else {
                smoothCursorVx_ *= 0.85f;
                smoothCursorVy_ *= 0.85f;
                hasLastCursor_ = false;
            }
        }
    } else {
        smoothCursorVx_ = 0.0f;
        smoothCursorVy_ = 0.0f;
        hasLastCursor_ = false;
    }

    float breezePower = static_cast<float>(config_.breezeStrength);
    bool hasCard = hasTrustedComposerMatch() && currentAnchorRect_.has_value();
    bool borderEnabled = config_.borderEffect && config_.borderEffectStrength > 0.01 && hasCard;

    for (auto& p : particles_) {
        float prevY = p.y;

        if (config_.preset == "frost") {
            float sway = std::sin(elapsed_ * p.freq + p.phase) * (7.0f + 10.0f * p.depth) * s;
            p.x += (p.vx + sway + p.breezeVx) * dt * speedScale;
            p.y += (p.vy + p.breezeVy * 0.35f) * dt * speedScale;
            p.rotation += p.rotSpeed * dt * speedScale;
        } else if (config_.preset == "sakura") {
            float gust = (std::sin(elapsed_ * 0.75f + p.phase) * 14.0f + std::cos(elapsed_ * p.freq + p.phase) * 10.0f) * s;
            p.x += (p.vx + gust + p.breezeVx) * dt * speedScale;
            p.y += (p.vy + p.breezeVy * 0.4f) * dt * speedScale;
            p.rotation += p.rotSpeed * dt * speedScale;
            p.tumble += p.tumbleSpeed * dt * speedScale;

            if (borderEnabled && p.x >= currentAnchorRect_->left() + 6.0f * s
                && p.x <= currentAnchorRect_->right() - 6.0f * s
                && std::fabs(p.breezeVy) < 22.0f * s) {
                const RectF& card = *currentAnchorRect_;
                float cornerR = std::min(16.0f * s, card.height * 0.28f);
                float ledgeY = roundedTopLedgeY(p.x, card, cornerR);
                // Falling downward (+Y) across ledgeY
                if (prevY <= ledgeY + 2.0f * s && p.y >= ledgeY - 4.0f * s) {
                    float u = (p.x - card.left()) / std::max(card.width, 1.0f);
                    float cornerBias = (u < 0.22f || u > 0.78f) ? 0.36f : 0.16f;
                    if (randRange(0.0f, 1.0f) < cornerBias) {
                        settleSakuraPetal(u, p);
                        p = spawnParticle(zone, SpawnEdge::Top);
                    }
                }
            }
        } else if (config_.preset == "firefly") {
            float driftX = (std::sin(elapsed_ * p.freq + p.phase) * 14.0f + std::cos(elapsed_ * 0.42f + p.phase * 1.7f) * 7.0f) * s;
            float driftY = std::cos(elapsed_ * (p.freq * 0.85f) + p.phase) * 9.0f * s;
            p.x += (p.vx + driftX + p.breezeVx) * dt * speedScale;
            p.y += (-p.vy + driftY + p.breezeVy) * dt * speedScale;
        } else {
            float shimmerDrift = std::sin(elapsed_ * p.freq + p.phase) * 6.0f * s;
            p.x += (p.vx + shimmerDrift + p.breezeVx) * dt * speedScale;
            p.y += (-p.vy + p.breezeVy * 0.45f) * dt * speedScale;
            p.rotation += p.rotSpeed * dt * speedScale;
        }

        if (hasCurrentCursor_ && breezePower > 0.01f) {
            float dx = p.x - currentCursorX_;
            float dy = p.y - currentCursorY_;
            float distSq = dx * dx + dy * dy;
            float rad = 95.0f * s;
            if (distSq > 1.0f && distSq < rad * rad) {
                float dist = std::sqrt(distSq);
                float falloff = 1.0f - dist / rad;
                float sm = falloff * falloff * breezePower * (0.45f + 0.55f * p.depth);
                float pushX = (dx / dist) * 38.0f * s * sm + smoothCursorVx_ * 0.22f * sm;
                float pushY = (dy / dist) * 26.0f * s * sm + smoothCursorVy_ * 0.18f * sm;
                p.breezeVx = std::clamp(p.breezeVx + pushX * dt * 8.0f, -120.0f * s, 120.0f * s);
                p.breezeVy = std::clamp(p.breezeVy + pushY * dt * 8.0f, -100.0f * s, 100.0f * s);
            }
        }
        float damp = std::pow(0.08f, dt);
        p.breezeVx *= damp;
        p.breezeVy *= damp;

        float pad = 10.0f * s;
        if (config_.preset == "firefly" || config_.preset == "stardust") {
            if (p.y < zone.top() - pad) p = spawnParticle(zone, SpawnEdge::Bottom);
            else if (p.y > zone.bottom() + pad) p = spawnParticle(zone, SpawnEdge::Top);
        } else {
            if (p.y > zone.bottom() + pad) p = spawnParticle(zone, SpawnEdge::Top);
        }
        if (p.x < zone.left() - pad) p.x = zone.right() + pad * 0.4f;
        if (p.x > zone.right() + pad) p.x = zone.left() - pad * 0.4f;
    }

    if (borderEnabled && currentAnchorRect_.has_value()) {
        stepBorderDecorations(dt, *currentAnchorRect_, hasCurrentCursor_, currentCursorX_, currentCursorY_, breezePower);
    }
}

float Direct2DParticleEngine::zoneEdgeAlpha(float px, float py, const RectF& zone, const std::optional<RectF>& editableInner) const {
    float s = dpiScale_;
    float baseFade = 1.0f;
    if (config_.scope == "window") {
        float topFade = smoothstep(zone.top(), zone.top() + 30.0f * s, py);
        float bottomFade = 1.0f - smoothstep(zone.bottom() - 26.0f * s, zone.bottom(), py);
        baseFade = topFade * bottomFade;
    } else {
        float fadeLeft = smoothstep(zone.left(), zone.left() + 12.0f * s, px);
        float fadeRight = 1.0f - smoothstep(zone.right() - 12.0f * s, zone.right(), px);
        float fadeTop = smoothstep(zone.top(), zone.top() + 14.0f * s, py);
        float fadeBottom = 1.0f - smoothstep(zone.bottom() - 10.0f * s, zone.bottom(), py);
        baseFade = fadeLeft * fadeRight * fadeTop * fadeBottom;
    }

    if (editableInner.has_value() && editableInner->width > 40.0f * s && editableInner->height > 16.0f * s) {
        RectF safeInner = editableInner->inset(8.0f * s, 4.0f * s);
        if (safeInner.contains(px, py)) {
            return baseFade * 0.20f;
        }
    }
    return baseFade;
}

void Direct2DParticleEngine::renderToWindow(HWND hwnd, POINT winOrigin, BYTE masterAlpha) {
    if (!hwnd || width_ <= 0 || height_ <= 0) return;
    if (!ensureBackBuffer(width_, height_) || !ensureRenderTarget()) return;

    RECT rc{ 0, 0, dibW_, dibH_ };
    if (FAILED(rt_->BindDC(memDC_, &rc))) return;

    rt_->BeginDraw();
    rt_->SetTransform(D2D1::Matrix3x2F::Identity());
    rt_->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));

    if (config_.enabled) {
        RectF zone = activeParticleZoneRect();
        if (zone.width > 20.0f && zone.height > 20.0f) {
            float masterOpacity = static_cast<float>(config_.opacity);
            bool isStrictComposer = (config_.scope == "composer");
            bool pushedClip = false;

            if (isStrictComposer && factory_ && clipLayer_) {
                float clipCorner = std::min(22.0f * dpiScale_, zone.height * 0.34f);
                ComPtr<ID2D1RoundedRectangleGeometry> clipGeo;
                if (SUCCEEDED(factory_->CreateRoundedRectangleGeometry(
                        D2D1::RoundedRect(D2D1::RectF(zone.left(), zone.top(), zone.right(), zone.bottom()), clipCorner, clipCorner),
                        &clipGeo))) {
                    rt_->PushLayer(
                        D2D1::LayerParameters(D2D1::InfiniteRect(), clipGeo.Get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE),
                        clipLayer_.Get()
                    );
                    pushedClip = true;
                }
            }

            if (config_.frostGlow > 0.01) {
                RectF glowZone = currentAnchorRect_.value_or(zone);
                drawAtmosphereMist(glowZone, masterOpacity);
            }

            if (config_.borderEffect && config_.borderEffectStrength > 0.01
                && hasTrustedComposerMatch() && currentAnchorRect_.has_value()
                && currentAnchorRect_->width > 120.0f * dpiScale_
                && currentAnchorRect_->height > 22.0f * dpiScale_) {
                drawComposerBorderEffect(*currentAnchorRect_, static_cast<float>(config_.borderEffectStrength));
            }

            std::optional<RectF> editInner = isStrictComposer ? uiaSnap_.editableRect : std::nullopt;
            for (const auto& p : particles_) {
                float edgeFade = zoneEdgeAlpha(p.x, p.y, zone, editInner);
                float a = p.alpha * edgeFade * masterOpacity;
                if (a <= 0.01f) continue;

                if (config_.preset == "frost") drawFrostParticle(p, a);
                else if (config_.preset == "sakura") drawSakuraPetal(p, a);
                else if (config_.preset == "firefly") drawFirefly(p, a);
                else drawStardust(p, a);
            }

            if (pushedClip) {
                rt_->PopLayer();
            }
        }
    }

    HRESULT hr = rt_->EndDraw();
    if (hr == D2DERR_RECREATE_TARGET) {
        releaseRenderTarget();
        return;
    }

    HDC screenDC = GetDC(nullptr);
    POINT ptSrc{ 0, 0 };
    SIZE szWnd{ dibW_, dibH_ };
    BLENDFUNCTION blend{ AC_SRC_OVER, 0, masterAlpha, AC_SRC_ALPHA };
    UpdateLayeredWindow(hwnd, screenDC, &winOrigin, &szWnd, memDC_, &ptSrc, 0, &blend, ULW_ALPHA);
    ReleaseDC(nullptr, screenDC);
}

void Direct2DParticleEngine::drawRadialGlow(
    float cx, float cy, float rx, float ry,
    float r0, float g0, float b0, float a0,
    float r1, float g1, float b1, float a1,
    float midStop, float midAlphaScale
) {
    if (a0 <= 0.004f || rx <= 0.5f || ry <= 0.5f) return;
    D2D1_GRADIENT_STOP stops[3] = {
        { 0.0f, D2D1::ColorF(r0, g0, b0, a0) },
        { midStop, D2D1::ColorF(r1, g1, b1, a0 * midAlphaScale) },
        { 1.0f, D2D1::ColorF(r1, g1, b1, a1) },
    };
    ComPtr<ID2D1GradientStopCollection> col;
    if (FAILED(rt_->CreateGradientStopCollection(stops, 3, &col))) return;
    ComPtr<ID2D1RadialGradientBrush> brush;
    if (FAILED(rt_->CreateRadialGradientBrush(
            D2D1::RadialGradientBrushProperties(D2D1::Point2F(cx, cy), D2D1::Point2F(0, 0), rx, ry),
            col.Get(), &brush))) return;
    rt_->FillEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), rx, ry), brush.Get());
}

void Direct2DParticleEngine::drawAtmosphereMist(const RectF& zone, float masterOpacity) {
    float gStr = static_cast<float>(config_.frostGlow) * masterOpacity;
    float r = 0.78f, g = 0.89f, b = 1.0f, a = 0.11f;
    if (config_.preset == "frost") {
        if (!isDark_) { r = 0.45f; g = 0.67f; b = 0.96f; a = 0.09f; }
    } else if (config_.preset == "sakura") {
        if (isDark_) { r = 0.98f; g = 0.78f; b = 0.86f; a = 0.09f; }
        else { r = 0.92f; g = 0.62f; b = 0.75f; a = 0.08f; }
    } else if (config_.preset == "firefly") {
        if (isDark_) { r = 0.99f; g = 0.84f; b = 0.48f; a = 0.09f; }
        else { r = 0.90f; g = 0.69f; b = 0.28f; a = 0.07f; }
    } else {
        if (isDark_) { r = 0.76f; g = 0.82f; b = 0.96f; a = 0.08f; }
        else { r = 0.50f; g = 0.58f; b = 0.75f; a = 0.07f; }
    }
    float rx = zone.width * 0.46f;
    float ry = std::min(32.0f * dpiScale_, std::max(16.0f * dpiScale_, zone.height * 0.42f));
    drawRadialGlow(zone.midX(), zone.top(), rx, ry, r, g, b, a * gStr, r, g, b, 0.0f, 0.45f, 0.30f);
}

void Direct2DParticleEngine::drawComposerBorderEffect(const RectF& card, float strength) {
    float cornerR = std::min(16.0f * dpiScale_, card.height * 0.28f);
    if (config_.preset == "frost") drawFrozenBorderEffect(card, cornerR, strength);
    else if (config_.preset == "sakura") drawSakuraBorderPileEffect(card, cornerR, strength);
    else if (config_.preset == "firefly") drawFireflyBorderEffect(card, cornerR, strength);
    else drawStardustBorderEffect(card, cornerR, strength);
}

void Direct2DParticleEngine::drawFrozenBorderEffect(const RectF& card, float cornerR, float strength) {
    float s = dpiScale_;
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(card.left(), card.top(), card.right(), card.bottom()), cornerR, cornerR);

    float oR = isDark_ ? 0.62f : 0.36f, oG = isDark_ ? 0.84f : 0.62f, oB = isDark_ ? 1.0f : 0.94f;
    float mR = isDark_ ? 0.82f : 0.50f, mG = isDark_ ? 0.93f : 0.74f, mB = isDark_ ? 1.0f : 0.97f;
    float cR = isDark_ ? 0.95f : 0.92f, cG = isDark_ ? 0.98f : 0.97f, cB = 1.0f;

    solidBrush_->SetColor(D2D1::ColorF(oR, oG, oB, 0.18f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 7.5f * s, roundStroke_.Get());

    solidBrush_->SetColor(D2D1::ColorF(mR, mG, mB, 0.38f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 3.0f * s, roundStroke_.Get());

    solidBrush_->SetColor(D2D1::ColorF(cR, cG, cB, 0.68f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 1.1f * s, roundStroke_.Get());

    // Organic hoarfrost crust thickest at corners & top ledge
    const int sampleCount = 104;
    for (int i = 0; i < sampleCount; ++i) {
        float t = static_cast<float>(i) / static_cast<float>(sampleCount);
        PerimPoint pt = roundedRectPerimeterPoint(card, cornerR, t);
        float noise = 0.55f + 0.45f * std::sin(t * 79.0f + 0.7f) * std::cos(t * 43.0f + 1.4f);
        float weight = (0.30f + 0.70f * pt.cornerness) * (pt.isTop ? 1.20f : 0.85f);
        float rad = (1.5f + 3.4f * weight * noise) * (0.7f + 0.3f * strength) * s;
        float shimmer = 0.84f + 0.16f * std::sin(elapsed_ * 1.4f + static_cast<float>(i) * 0.7f);
        float cx = pt.x + pt.nx * (rad * 0.18f);
        float cy = pt.y + pt.ny * (rad * 0.18f);
        solidBrush_->SetColor(D2D1::ColorF(cR, cG, cB, 0.28f * strength * weight * shimmer));
        rt_->FillEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), rad, rad), solidBrush_.Get());
    }

    // Branching fern-frost crystals along corners & edges
    const int crystalCount = 36;
    for (int i = 0; i < crystalCount; ++i) {
        float t = (static_cast<float>(i) + 0.35f) / static_cast<float>(crystalCount);
        PerimPoint pt = roundedRectPerimeterPoint(card, cornerR, t);
        if (pt.cornerness < 0.25f && (i % 2 != 0)) continue;
        float baseLen = (6.0f + 8.5f * pt.cornerness + static_cast<float>(i % 3) * 1.6f) * (0.65f + 0.45f * strength) * s;
        float angle = std::atan2(pt.ny, pt.nx) + std::sin(static_cast<float>(i) * 2.7f) * 0.32f;
        float pulse = 0.66f + 0.34f * std::sin(elapsed_ * 1.6f + static_cast<float>(i) * 1.3f);

        float cursorBoost = 0.0f;
        if (hasCurrentCursor_) {
            float d = std::hypot(pt.x - currentCursorX_, pt.y - currentCursorY_);
            if (d < 85.0f * s) cursorBoost = (1.0f - d / (85.0f * s)) * 0.35f;
        }
        float alpha = std::min(0.95f, (0.48f + 0.32f * pt.cornerness) * strength * pulse + cursorBoost);
        solidBrush_->SetColor(D2D1::ColorF(isDark_ ? 0.94f : 0.46f, isDark_ ? 0.98f : 0.70f, isDark_ ? 1.0f : 0.96f, alpha));

        float ex = pt.x + std::cos(angle) * baseLen;
        float ey = pt.y + std::sin(angle) * baseLen;
        rt_->DrawLine(D2D1::Point2F(pt.x, pt.y), D2D1::Point2F(ex, ey), solidBrush_.Get(), 0.85f * s, roundStroke_.Get());

        for (int b = 0; b < 2; ++b) {
            float frac = (b == 0) ? 0.45f : 0.72f;
            float bx = pt.x + std::cos(angle) * baseLen * frac;
            float by = pt.y + std::sin(angle) * baseLen * frac;
            float bl = baseLen * (0.44f - 0.14f * static_cast<float>(b));
            rt_->DrawLine(D2D1::Point2F(bx, by), D2D1::Point2F(bx + std::cos(angle + 0.64f) * bl, by + std::sin(angle + 0.64f) * bl),
                          solidBrush_.Get(), 0.85f * s, roundStroke_.Get());
            rt_->DrawLine(D2D1::Point2F(bx, by), D2D1::Point2F(bx + std::cos(angle - 0.64f) * bl, by + std::sin(angle - 0.64f) * bl),
                          solidBrush_.Get(), 0.85f * s, roundStroke_.Get());
        }
    }

    // Micro-icicles hanging softly downward (+Y) along bottom corners
    const float icicleUs[8] = { 0.03f, 0.06f, 0.10f, 0.14f, 0.86f, 0.90f, 0.94f, 0.97f };
    for (int idx = 0; idx < 8; ++idx) {
        float u = icicleUs[idx];
        float ix = card.left() + u * card.width;
        float len = (5.0f + static_cast<float>(idx % 3) * 2.8f) * strength * s;
        float halfW = (1.5f + static_cast<float>(idx % 2) * 0.55f) * s;
        float iy = card.bottom() - 0.5f * s;

        ComPtr<ID2D1PathGeometry> tri;
        if (SUCCEEDED(factory_->CreatePathGeometry(&tri))) {
            ComPtr<ID2D1GeometrySink> sink;
            if (SUCCEEDED(tri->Open(&sink))) {
                sink->BeginFigure(D2D1::Point2F(ix - halfW, iy), D2D1_FIGURE_BEGIN_FILLED);
                sink->AddLine(D2D1::Point2F(ix + halfW, iy));
                sink->AddLine(D2D1::Point2F(ix, iy + len));
                sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                if (SUCCEEDED(sink->Close())) {
                    solidBrush_->SetColor(D2D1::ColorF(isDark_ ? 0.88f : 0.56f, isDark_ ? 0.96f : 0.78f, 1.0f, 0.44f * strength));
                    rt_->FillGeometry(tri.Get(), solidBrush_.Get());
                }
            }
        }
    }
}

void Direct2DParticleEngine::drawSakuraBorderPileEffect(const RectF& card, float cornerR, float strength) {
    float s = dpiScale_;
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(card.left(), card.top(), card.right(), card.bottom()), cornerR, cornerR);

    solidBrush_->SetColor(D2D1::ColorF(isDark_ ? 0.99f : 0.90f, isDark_ ? 0.78f : 0.54f, isDark_ ? 0.87f : 0.69f, 0.14f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 5.5f * s, roundStroke_.Get());

    solidBrush_->SetColor(D2D1::ColorF(isDark_ ? 1.0f : 0.93f, isDark_ ? 0.86f : 0.64f, isDark_ ? 0.92f : 0.77f, 0.34f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 1.3f * s, roundStroke_.Get());

    for (const auto& bp : borderPetals_) {
        float px = card.left() + bp.u * card.width;
        float py = bp.isBottom
            ? (card.bottom() + 1.0f * s + bp.pileHeight * 0.5f)
            : (roundedTopLedgeY(px, card, cornerR) - 1.2f * s - bp.pileHeight);
        float flutter = std::sin(elapsed_ * bp.flutterSpeed + bp.flutterPhase) * (reduceMotionActive_ ? 0.02f : 0.09f);
        float sx = 0.62f + 0.34f * std::fabs(std::cos(bp.tumble));
        float a = bp.alpha * strength;
        if (a <= 0.01f) continue;

        float r = 0.99f, g = 0.83f, b = 0.89f;
        if (bp.variant == 0) {
            if (!isDark_) { r = 0.93f; g = 0.65f; b = 0.76f; }
        } else if (bp.variant == 1) {
            if (isDark_) { r = 1.0f; g = 0.93f; b = 0.96f; }
            else { r = 0.96f; g = 0.76f; b = 0.84f; }
        } else {
            if (isDark_) { r = 0.96f; g = 0.72f; b = 0.82f; }
            else { r = 0.87f; g = 0.55f; b = 0.68f; }
        }
        drawSakuraShape(px, py, bp.size, bp.rotation + flutter, sx, 0.84f, r, g, b, a);
    }
}

void Direct2DParticleEngine::drawFireflyBorderEffect(const RectF& card, float cornerR, float strength) {
    float s = dpiScale_;
    float breathe = 0.72f + 0.28f * std::sin(elapsed_ * 1.15f);
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(card.left(), card.top(), card.right(), card.bottom()), cornerR, cornerR);

    solidBrush_->SetColor(D2D1::ColorF(0.99f, 0.82f, 0.42f, 0.14f * strength * breathe));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 6.5f * s, roundStroke_.Get());

    solidBrush_->SetColor(D2D1::ColorF(1.0f, 0.89f, 0.56f, 0.34f * strength * breathe));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 1.4f * s, roundStroke_.Get());

    for (const auto& bf : borderFireflies_) {
        if (bf.alpha <= 0.02f) continue;
        PerimPoint pt = roundedRectPerimeterPoint(card, cornerR, bf.t);
        float drift = std::sin(elapsed_ * (bf.freq * 0.5f) + bf.phase) * 1.4f * s;
        float fx = pt.x + pt.nx * (bf.radialOffset + drift);
        float fy = pt.y + pt.ny * (bf.radialOffset + drift);
        float pulse = 0.26f + 0.74f * std::pow(0.5f + 0.5f * std::sin(elapsed_ * bf.freq + bf.phase), 1.6f);
        drawFireflyGlow(fx, fy, bf.size * (0.85f + 0.25f * strength), bf.alpha * pulse * strength, bf.variant == 0);
    }

    // 2 counter-orbiting perimeter fireflies with glowing tails
    for (int k = 0; k < 2; ++k) {
        float dir = (k == 0) ? 1.0f : -1.0f;
        float speed = (k == 0) ? 0.055f : 0.042f;
        float headT = std::fmod(elapsed_ * speed * dir + static_cast<float>(k) * 0.5f, 1.0f);
        for (int step = 7; step >= 0; --step) {
            float trailT = headT - dir * static_cast<float>(step) * 0.0055f;
            PerimPoint tp = roundedRectPerimeterPoint(card, cornerR, trailT);
            float fade = 1.0f - static_cast<float>(step) / 8.0f;
            drawFireflyGlow(tp.x + tp.nx * 2.0f * s, tp.y + tp.ny * 2.0f * s,
                            (1.1f + 1.5f * fade) * s, fade * fade * 0.78f * strength, k == 0);
        }
    }
}

void Direct2DParticleEngine::drawStardustBorderEffect(const RectF& card, float cornerR, float strength) {
    float s = dpiScale_;
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(card.left(), card.top(), card.right(), card.bottom()), cornerR, cornerR);

    float r = isDark_ ? 0.84f : 0.42f, g = isDark_ ? 0.90f : 0.54f, b = isDark_ ? 1.0f : 0.78f;
    solidBrush_->SetColor(D2D1::ColorF(r, g, b, 0.24f * strength));
    rt_->DrawRoundedRectangle(rr, solidBrush_.Get(), 1.0f * s, roundStroke_.Get());

    for (int k = 0; k < 2; ++k) {
        float dir = (k == 0) ? 1.0f : -1.0f;
        float headT = std::fmod(elapsed_ * (k == 0 ? 0.075f : 0.058f) * dir + static_cast<float>(k) * 0.5f, 1.0f);
        const int segs = 14;
        for (int step = 0; step < segs; ++step) {
            float t0 = headT - dir * static_cast<float>(step) * 0.0055f;
            float t1 = headT - dir * static_cast<float>(step + 1) * 0.0055f;
            PerimPoint p0 = roundedRectPerimeterPoint(card, cornerR, t0);
            PerimPoint p1 = roundedRectPerimeterPoint(card, cornerR, t1);
            float fade = std::pow(1.0f - static_cast<float>(step) / static_cast<float>(segs), 1.6f);
            solidBrush_->SetColor(D2D1::ColorF(isDark_ ? 0.96f : 0.35f, isDark_ ? 0.98f : 0.50f, isDark_ ? 1.0f : 0.80f, 0.72f * fade * strength));
            rt_->DrawLine(D2D1::Point2F(p0.x, p0.y), D2D1::Point2F(p1.x, p1.y), solidBrush_.Get(), (1.0f + 1.4f * fade) * s, roundStroke_.Get());
        }
        PerimPoint hp = roundedRectPerimeterPoint(card, cornerR, headT);
        drawFourPointStar(hp.x, hp.y, 4.2f * strength * s, elapsed_ * 0.7f, r, g, b, 0.82f * strength);
    }

    const float glintTs[6] = { 0.01f, 0.24f, 0.49f, 0.51f, 0.74f, 0.99f };
    for (int idx = 0; idx < 6; ++idx) {
        PerimPoint gp = roundedRectPerimeterPoint(card, cornerR, glintTs[idx]);
        float tw = 0.25f + 0.75f * std::pow(0.5f + 0.5f * std::sin(elapsed_ * (1.4f + static_cast<float>(idx) * 0.3f) + static_cast<float>(idx) * 1.9f), 2.4f);
        drawFourPointStar(gp.x + gp.nx * 1.5f * s, gp.y + gp.ny * 1.5f * s,
                          (2.6f + static_cast<float>(idx % 2) * 1.4f) * strength * s,
                          elapsed_ * 0.25f + static_cast<float>(idx), r, g, b, 0.76f * tw * strength);
    }
}

void Direct2DParticleEngine::drawFireflyGlow(float cx, float cy, float size, float alpha, bool warm) {
    if (alpha <= 0.01f) return;
    float r1 = warm ? 0.98f : 0.99f;
    float g1 = warm ? 0.78f : 0.86f;
    float b1 = warm ? 0.34f : 0.54f;
    float haloR = size * 4.4f;
    drawRadialGlow(cx, cy, haloR, haloR, 1.0f, 0.97f, 0.78f, alpha, r1, g1, b1, 0.0f, 0.28f, 0.36f);
}

void Direct2DParticleEngine::drawFourPointStar(float cx, float cy, float radius, float rotationRad,
                                               float r, float g, float b, float alpha) {
    if (!starUnitGeo_ || alpha <= 0.01f || radius <= 0.4f) return;
    D2D1::Matrix3x2F prev;
    rt_->GetTransform(&prev);
    rt_->SetTransform(
        D2D1::Matrix3x2F::Scale(radius, radius)
        * D2D1::Matrix3x2F::Rotation(rotationRad * kRadToDeg)
        * D2D1::Matrix3x2F::Translation(cx, cy)
        * prev
    );
    solidBrush_->SetColor(D2D1::ColorF(r, g, b, alpha));
    rt_->FillGeometry(starUnitGeo_.Get(), solidBrush_.Get());
    rt_->SetTransform(prev);
}

void Direct2DParticleEngine::drawSakuraShape(float cx, float cy, float size, float rotationRad,
                                             float scaleX, float scaleY, float r, float g, float b, float alpha) {
    if (!sakuraUnitGeo_ || alpha <= 0.01f || size <= 0.4f) return;
    D2D1::Matrix3x2F prev;
    rt_->GetTransform(&prev);
    rt_->SetTransform(
        D2D1::Matrix3x2F::Scale(size * scaleX, size * scaleY)
        * D2D1::Matrix3x2F::Rotation(rotationRad * kRadToDeg)
        * D2D1::Matrix3x2F::Translation(cx, cy)
        * prev
    );
    solidBrush_->SetColor(D2D1::ColorF(r, g, b, alpha));
    rt_->FillGeometry(sakuraUnitGeo_.Get(), solidBrush_.Get());
    rt_->SetTransform(prev);
}

void Direct2DParticleEngine::drawFrostParticle(const Particle& p, float alpha) {
    float s = dpiScale_;
    if (p.variant == 2) {
        solidBrush_->SetColor(isDark_
            ? D2D1::ColorF(0.92f, 0.96f, 1.0f, alpha * 0.88f)
            : D2D1::ColorF(0.46f, 0.64f, 0.88f, alpha * 0.78f));
        float arm = p.size;
        for (int k = 0; k < 6; ++k) {
            float ang = p.rotation + static_cast<float>(k) * (kPi / 3.0f);
            float ex = p.x + std::cos(ang) * arm;
            float ey = p.y + std::sin(ang) * arm;
            rt_->DrawLine(D2D1::Point2F(p.x, p.y), D2D1::Point2F(ex, ey), solidBrush_.Get(), 0.65f * s, roundStroke_.Get());
            float bx = p.x + std::cos(ang) * arm * 0.58f;
            float by = p.y + std::sin(ang) * arm * 0.58f;
            float bl = arm * 0.28f;
            rt_->DrawLine(D2D1::Point2F(bx, by), D2D1::Point2F(bx + std::cos(ang + 0.62f) * bl, by + std::sin(ang + 0.62f) * bl),
                          solidBrush_.Get(), 0.65f * s, roundStroke_.Get());
            rt_->DrawLine(D2D1::Point2F(bx, by), D2D1::Point2F(bx + std::cos(ang - 0.62f) * bl, by + std::sin(ang - 0.62f) * bl),
                          solidBrush_.Get(), 0.65f * s, roundStroke_.Get());
        }
        return;
    }

    float haloR = p.size * (p.variant == 1 ? 2.0f : 1.4f);
    if (isDark_) {
        drawRadialGlow(p.x, p.y, haloR, haloR, 0.95f, 0.98f, 1.0f, alpha, 0.76f, 0.88f, 1.0f, 0.0f, 0.35f, 0.45f);
    } else {
        drawRadialGlow(p.x, p.y, haloR, haloR, 0.55f, 0.72f, 0.94f, alpha * 0.85f, 0.55f, 0.72f, 0.94f, 0.0f, 0.35f, 0.45f);
    }
}

void Direct2DParticleEngine::drawSakuraPetal(const Particle& p, float alpha) {
    float sx = 0.34f + 0.66f * std::fabs(std::cos(p.tumble));
    float r = 0.99f, g = 0.83f, b = 0.89f;
    if (p.variant == 0) {
        if (!isDark_) { r = 0.93f; g = 0.65f; b = 0.76f; }
    } else if (p.variant == 1) {
        if (isDark_) { r = 1.0f; g = 0.93f; b = 0.96f; }
        else { r = 0.96f; g = 0.76f; b = 0.84f; }
    } else {
        if (isDark_) { r = 0.96f; g = 0.72f; b = 0.82f; }
        else { r = 0.87f; g = 0.55f; b = 0.68f; }
    }
    drawSakuraShape(p.x, p.y, p.size, p.rotation, sx, 1.0f, r, g, b, alpha);
}

void Direct2DParticleEngine::drawFirefly(const Particle& p, float alpha) {
    float pulse = 0.28f + 0.72f * std::pow(0.5f + 0.5f * std::sin(elapsed_ * p.tumbleSpeed + p.tumble), 1.6f);
    float ea = alpha * pulse;
    if (ea <= 0.015f) return;
    drawFireflyGlow(p.x, p.y, p.size, ea, p.variant == 0);
}

void Direct2DParticleEngine::drawStardust(const Particle& p, float alpha) {
    float tw = 0.42f + 0.58f * std::pow(0.5f + 0.5f * std::sin(elapsed_ * p.tumbleSpeed + p.tumble), 2.2f);
    float a = alpha * tw;
    if (a <= 0.015f) return;

    float r = isDark_ ? (p.variant == 1 ? 0.82f : 0.94f) : (p.variant == 1 ? 0.38f : 0.45f);
    float g = isDark_ ? (p.variant == 1 ? 0.89f : 0.96f) : (p.variant == 1 ? 0.50f : 0.52f);
    float b = isDark_ ? 1.0f : (p.variant == 1 ? 0.72f : 0.65f);

    if (p.variant == 2) {
        drawFourPointStar(p.x, p.y, p.size, p.rotation, r, g, b, a);
        return;
    }
    solidBrush_->SetColor(D2D1::ColorF(r, g, b, a));
    rt_->FillEllipse(D2D1::Ellipse(D2D1::Point2F(p.x, p.y), p.size, p.size), solidBrush_.Get());
}

} // namespace agy
