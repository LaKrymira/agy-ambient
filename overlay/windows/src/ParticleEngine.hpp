#pragma once

#include "Config.hpp"
#include "UIATracker.hpp"

#include <d2d1.h>
#include <wrl/client.h>

#include <optional>
#include <random>
#include <vector>

namespace agy {

class Direct2DParticleEngine {
public:
    Direct2DParticleEngine();
    ~Direct2DParticleEngine();

    Direct2DParticleEngine(const Direct2DParticleEngine&) = delete;
    Direct2DParticleEngine& operator=(const Direct2DParticleEngine&) = delete;

    bool initialize();
    void shutdown();

    void setConfig(const AmbientConfig& cfg);
    void setUiaSnapshot(const UIATrackingSnapshot& snap);
    void setViewport(int width, int height, float dpiScale);
    void setThemeAndMotion(bool isDark, bool systemReduceMotion);

    bool hasTrustedComposerMatch() const;
    bool reduceMotionActive() const { return reduceMotionActive_; }

    void clearOnLoss(HWND hwnd, POINT winOrigin);
    void stepFrame(bool hostVisible, POINT winOrigin);
    void renderToWindow(HWND hwnd, POINT winOrigin, BYTE masterAlpha);

private:
    struct Particle {
        float x = 0.0f;
        float y = 0.0f;
        float vx = 0.0f;
        float vy = 0.0f;
        float breezeVx = 0.0f;
        float breezeVy = 0.0f;
        float size = 2.0f;
        float depth = 0.5f;
        float phase = 0.0f;
        float freq = 1.0f;
        float rotation = 0.0f;
        float rotSpeed = 0.0f;
        float tumble = 0.0f;
        float tumbleSpeed = 0.0f;
        float alpha = 0.5f;
        int variant = 0;
    };

    struct BorderSakuraPetal {
        float u = 0.5f;
        bool isBottom = false;
        float pileHeight = 0.0f;
        float size = 4.0f;
        float rotation = 0.0f;
        float tumble = 0.0f;
        int variant = 0;
        float alpha = 0.0f;
        float targetAlpha = 0.85f;
        float flutterPhase = 0.0f;
        float flutterSpeed = 1.5f;
        float age = 0.0f;
    };

    struct BorderFirefly {
        float t = 0.0f;
        float radialOffset = 0.0f;
        float size = 2.0f;
        float phase = 0.0f;
        float freq = 1.6f;
        int variant = 0;
        float alpha = 0.0f;
        float respawnCooldown = 0.0f;
    };

    struct PerimPoint {
        float x = 0.0f;
        float y = 0.0f;
        float nx = 0.0f;
        float ny = 0.0f;
        float cornerness = 0.0f;
        bool isTop = false;
        bool isBottom = false;
    };

    enum class SpawnEdge { Random, Top, Bottom };

    bool ensureRenderTarget();
    bool ensureBackBuffer(int w, int h);
    void releaseBackBuffer();
    void releaseRenderTarget();
    void buildUnitGeometries();

    RectF strictComposerMaskRect() const;
    RectF activeParticleZoneRect() const;

    int targetParticleCount(const RectF& zone) const;
    void resetParticles(const RectF& zone);
    void adjustParticlePopulation(const RectF& zone);
    Particle spawnParticle(const RectF& zone, SpawnEdge edge);

    int targetBorderPetalCap() const;
    void resetBorderDecorations();
    void seedBorderDecorations(const RectF& card);
    void settleSakuraPetal(float u, const Particle& src);
    void stepBorderDecorations(float dt, const RectF& card, bool hasCursor, float cx, float cy, float breezePower);

    static float roundedTopLedgeY(float x, const RectF& card, float cornerR);
    static PerimPoint roundedRectPerimeterPoint(const RectF& rect, float cornerR, float t);
    static float smoothstep(float e0, float e1, float x);
    float zoneEdgeAlpha(float px, float py, const RectF& zone, const std::optional<RectF>& editableInner) const;

    void drawAtmosphereMist(const RectF& zone, float masterOpacity);
    void drawComposerBorderEffect(const RectF& card, float strength);
    void drawFrozenBorderEffect(const RectF& card, float cornerR, float strength);
    void drawSakuraBorderPileEffect(const RectF& card, float cornerR, float strength);
    void drawFireflyBorderEffect(const RectF& card, float cornerR, float strength);
    void drawStardustBorderEffect(const RectF& card, float cornerR, float strength);

    void drawFrostParticle(const Particle& p, float alpha);
    void drawSakuraPetal(const Particle& p, float alpha);
    void drawFirefly(const Particle& p, float alpha);
    void drawStardust(const Particle& p, float alpha);

    void drawRadialGlow(float cx, float cy, float rx, float ry,
                        float r0, float g0, float b0, float a0,
                        float r1, float g1, float b1, float a1,
                        float midStop = 0.28f, float midAlphaScale = 0.35f);
    void drawFireflyGlow(float cx, float cy, float size, float alpha, bool warm);
    void drawFourPointStar(float cx, float cy, float radius, float rotationRad,
                           float r, float g, float b, float alpha);
    void drawSakuraShape(float cx, float cy, float size, float rotationRad,
                         float scaleX, float scaleY, float r, float g, float b, float alpha);

    float randRange(float a, float b);
    int randInt(int a, int b);

    AmbientConfig config_;
    UIATrackingSnapshot uiaSnap_;
    std::optional<RectF> currentAnchorRect_;

    int width_ = 0;
    int height_ = 0;
    float dpiScale_ = 1.0f;
    bool isDark_ = true;
    bool systemReduceMotion_ = false;
    bool reduceMotionActive_ = false;

    std::vector<Particle> particles_;
    std::vector<BorderSakuraPetal> borderPetals_;
    std::vector<BorderFirefly> borderFireflies_;
    bool needsParticleReset_ = true;
    bool needsBorderReset_ = true;

    float elapsed_ = 0.0f;
    double lastTickSec_ = 0.0;
    bool hasLastCursor_ = false;
    float lastCursorX_ = 0.0f;
    float lastCursorY_ = 0.0f;
    float smoothCursorVx_ = 0.0f;
    float smoothCursorVy_ = 0.0f;
    bool hasCurrentCursor_ = false;
    float currentCursorX_ = 0.0f;
    float currentCursorY_ = 0.0f;

    std::mt19937 rng_;

    // GDI DIB + Direct2D 1.0 resources
    HDC memDC_ = nullptr;
    HBITMAP dibBitmap_ = nullptr;
    HGDIOBJ oldBitmap_ = nullptr;
    void* dibBits_ = nullptr;
    int dibW_ = 0;
    int dibH_ = 0;

    Microsoft::WRL::ComPtr<ID2D1Factory> factory_;
    Microsoft::WRL::ComPtr<ID2D1DCRenderTarget> rt_;
    Microsoft::WRL::ComPtr<ID2D1SolidColorBrush> solidBrush_;
    Microsoft::WRL::ComPtr<ID2D1Layer> clipLayer_;
    Microsoft::WRL::ComPtr<ID2D1StrokeStyle> roundStroke_;
    Microsoft::WRL::ComPtr<ID2D1PathGeometry> sakuraUnitGeo_;
    Microsoft::WRL::ComPtr<ID2D1PathGeometry> starUnitGeo_;
};

} // namespace agy
