#include "UIATracker.hpp"

#include <objbase.h>
#include <oleauto.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <set>

using Microsoft::WRL::ComPtr;

namespace agy {

const char* pageModeToString(PageMode m) {
    switch (m) {
        case PageMode::WelcomeStandby: return "welcomeStandby";
        case PageMode::ActiveChat: return "activeChat";
        case PageMode::NoComposer: return "noComposer";
        case PageMode::Unavailable: return "denied";
        case PageMode::WarmingUp: return "warmingUp";
        case PageMode::Inactive: return "inactive";
    }
    return "inactive";
}

const char* geometrySourceToString(GeometrySource s) {
    switch (s) {
        case GeometrySource::Card: return "card";
        case GeometrySource::Editable: return "editable";
        case GeometrySource::None: return "none";
    }
    return "none";
}

namespace {

double steadySeconds() {
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
}

std::string bstrToUtf8(BSTR b) {
    if (!b) return "";
    std::wstring w(b, SysStringLen(b));
    return wideToUtf8(w);
}

std::string getElemStr(IUIAutomationElement* elem, HRESULT (__stdcall IUIAutomationElement::*getter)(BSTR*)) {
    if (!elem) return "";
    BSTR raw = nullptr;
    if (SUCCEEDED((elem->*getter)(&raw)) && raw) {
        std::string s = bstrToUtf8(raw);
        SysFreeString(raw);
        return s;
    }
    return "";
}

std::optional<RectF> getLocalRect(IUIAutomationElement* elem, const RECT& winRect) {
    if (!elem) return std::nullopt;
    RECT r{};
    if (FAILED(elem->get_CurrentBoundingRectangle(&r))) return std::nullopt;
    float w = static_cast<float>(r.right - r.left);
    float h = static_cast<float>(r.bottom - r.top);
    if (!std::isfinite(w) || !std::isfinite(h) || w <= 0.0f || h <= 0.0f) return std::nullopt;
    return RectF{
        static_cast<float>(r.left - winRect.left),
        static_cast<float>(r.top - winRect.top),
        w,
        h
    };
}

std::string fmtRect(const RectF& r) {
    char buf[64];
    std::snprintf(buf, sizeof(buf), "(%d,%d,%dx%d)",
                  static_cast<int>(r.x), static_cast<int>(r.y),
                  static_cast<int>(r.width), static_cast<int>(r.height));
    return buf;
}

std::string formatSummary(PageMode mode, const RectF& rect, GeometrySource src) {
    char sizeBuf[48];
    std::snprintf(sizeBuf, sizeof(sizeBuf), "%dx%d",
                  static_cast<int>(rect.width), static_cast<int>(rect.height));
    std::string srcLabel = (src == GeometrySource::Card) ? "完整卡片" : "编辑区";
    switch (mode) {
        case PageMode::WelcomeStandby:
            return std::string("新对话空白页 · UIA 已锁定") + srcLabel + " (" + sizeBuf + ")";
        case PageMode::ActiveChat:
            return std::string("对话页 · UIA 已锁定") + srcLabel + " (" + sizeBuf + ")";
        case PageMode::NoComposer:
            return "当前界面无聊天输入框（特效已自动隐藏）";
        case PageMode::WarmingUp:
            return "正在同步页面 UI Automation 树…";
        case PageMode::Unavailable:
            return "Windows UI Automation 初始化失败";
        case PageMode::Inactive:
            return "等待 Antigravity 激活";
    }
    return "等待 Antigravity 激活";
}

struct ComposerCandidate {
    ComPtr<IUIAutomationElement> element;
    RectF editableRect;
    std::optional<RectF> verifiedCardRect;
    int score = 0;
    std::string role;
    std::string hintTag;
    std::string cardNote;
};

struct CardCheckResult {
    std::optional<RectF> cardRect;
    bool hasControls = false;
    std::string note = "editable-only";
};

class UIAWorkerContext {
public:
    bool init() {
        HRESULT hr = CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&uia_));
        if (FAILED(hr) || !uia_) return false;
        hr = uia_->get_ControlViewWalker(&walker_);
        return SUCCEEDED(hr) && walker_ != nullptr;
    }

    void resetCache(bool clearHysteresis) {
        if (clearHysteresis) {
            cachedElem_.Reset();
            cachedPid_ = 0;
            cachedHwnd_ = nullptr;
            hasLastGood_ = false;
            lastGoodAt_ = 0.0;
        }
    }

    UIATrackingSnapshot probe(
        uint64_t generation,
        uint32_t pid,
        HWND targetHwnd,
        RECT winRect,
        float dpiScale,
        bool frontmost,
        const AxHintsConfig& hints,
        bool forceFullScan
    ) {
        if (!uia_ || !walker_) {
            UIATrackingSnapshot s;
            s.generation = generation;
            s.uiaReady = false;
            s.pageMode = PageMode::Unavailable;
            s.summary = "Windows UI Automation 不可用";
            s.debugSample = { "uia=init-failed" };
            return s;
        }

        if (!frontmost || pid == 0 || !targetHwnd) {
            cachedElem_.Reset();
            hasLastGood_ = false;
            UIATrackingSnapshot s;
            s.generation = generation;
            s.uiaReady = true;
            s.pageMode = PageMode::Inactive;
            s.summary = "等待 Antigravity 激活";
            return s;
        }

        // Check if target window is modal/dialog
        ComPtr<IUIAutomationElement> rootWin;
        if (SUCCEEDED(uia_->ElementFromHandle(targetHwnd, &rootWin)) && rootWin) {
            ComPtr<IUIAutomationWindowPattern> winPat;
            if (SUCCEEDED(rootWin->GetCurrentPatternAs(UIA_WindowPatternId, IID_PPV_ARGS(&winPat))) && winPat) {
                BOOL isModal = FALSE;
                if (SUCCEEDED(winPat->get_CurrentIsModal(&isModal)) && isModal) {
                    cachedElem_.Reset();
                    hasLastGood_ = false;
                    UIATrackingSnapshot s;
                    s.generation = generation;
                    s.uiaReady = true;
                    s.pageMode = PageMode::NoComposer;
                    s.summary = "检测到弹窗/模态框，特效已自动隐匿";
                    s.debugSample = { "window.isModal=true" };
                    return s;
                }
            }
        }

        double now = steadySeconds();
        float winW = static_cast<float>(winRect.right - winRect.left);
        float winH = static_cast<float>(winRect.bottom - winRect.top);
        float sScale = std::max(0.75f, dpiScale);

        // O(1) fast-path live verification of cached composer element (typing & focus friendly)
        if (!forceFullScan && cachedElem_ && cachedPid_ == pid && cachedHwnd_ == targetHwnd) {
            auto verified = evaluateCandidate(cachedElem_.Get(), winRect, winW, winH, sScale, hints);
            if (verified.has_value() && isComposerUnoccluded(*verified, pid, winRect, sScale)) {
                RectF anchor = verified->verifiedCardRect.value_or(verified->editableRect);
                GeometrySource gSrc = verified->verifiedCardRect.has_value() ? GeometrySource::Card : GeometrySource::Editable;
                PageMode mode = classifyPageMode(anchor, winH, hints);

                UIATrackingSnapshot snap;
                snap.generation = generation;
                snap.uiaReady = true;
                snap.pageMode = mode;
                snap.geometrySource = gSrc;
                snap.editableRect = verified->editableRect;
                snap.verifiedCardRect = verified->verifiedCardRect;
                snap.summary = formatSummary(mode, anchor, gSrc);
                snap.debugSample = {
                    "fast-cache:" + cachedRole_ + "@" + fmtRect(verified->editableRect),
                    std::string("geom=") + geometrySourceToString(gSrc) + "(" + verified->cardNote + ")",
                    std::string("mode=") + pageModeToString(mode)
                };
                lastGood_ = snap;
                hasLastGood_ = true;
                lastGoodAt_ = now;
                return snap;
            }
        }

        // Bounded 3-strategy scan
        std::vector<ComposerCandidate> candidates;
        std::vector<std::string> debugSample;
        std::set<std::string> seenRects;

        auto consider = [&](IUIAutomationElement* elem, const char* source) {
            if (!elem) return;
            auto cand = evaluateCandidate(elem, winRect, winW, winH, sScale, hints);
            if (!cand.has_value()) return;
            std::string key = std::to_string(static_cast<int>(cand->editableRect.x / 6.0f)) + ":"
                            + std::to_string(static_cast<int>(cand->editableRect.y / 6.0f)) + ":"
                            + std::to_string(static_cast<int>(cand->editableRect.width / 8.0f));
            if (seenRects.count(key)) return;
            seenRects.insert(key);
            if (debugSample.size() < 5) {
                debugSample.push_back(std::string(source) + ":" + cand->role + "(s=" + std::to_string(cand->score) + ")@" + fmtRect(cand->editableRect));
            }
            candidates.push_back(std::move(*cand));
        };

        // Strategy 1: Currently focused UI element + up to 4 ancestors
        {
            ComPtr<IUIAutomationElement> focused;
            if (SUCCEEDED(uia_->GetFocusedElement(&focused)) && focused) {
                int fPid = 0;
                if (SUCCEEDED(focused->get_CurrentProcessId(&fPid)) && static_cast<uint32_t>(fPid) == pid) {
                    ComPtr<IUIAutomationElement> cur = focused;
                    for (int step = 0; step < 4 && cur; ++step) {
                        consider(cur.Get(), step == 0 ? "focus" : "focusP");
                        ComPtr<IUIAutomationElement> par;
                        if (FAILED(walker_->GetParentElement(cur.Get(), &par))) break;
                        cur = par;
                    }
                }
            }
        }

        // Strategy 2: O(1) hit-test grid across likely composer zones (top-down normalized Y: bottom=0.92, center=0.55)
        const float probePoints[6][2] = {
            { 0.56f, 0.92f }, // Bottom-docked composer
            { 0.42f, 0.92f }, // Bottom composer with open right pane
            { 0.60f, 0.86f }, // Multi-line bottom composer
            { 0.56f, 0.55f }, // Centered welcome composer
            { 0.45f, 0.52f }, // Centered welcome composer with side pane
            { 0.56f, 0.66f }, // Lower-middle welcome composer
        };
        for (const auto& ptNorm : probePoints) {
            POINT pt{};
            pt.x = winRect.left + static_cast<LONG>(winW * ptNorm[0]);
            pt.y = winRect.top + static_cast<LONG>(winH * ptNorm[1]);
            ComPtr<IUIAutomationElement> hit;
            if (SUCCEEDED(uia_->ElementFromPoint(pt, &hit)) && hit) {
                int hPid = 0;
                if (SUCCEEDED(hit->get_CurrentProcessId(&hPid)) && static_cast<uint32_t>(hPid) == pid) {
                    ComPtr<IUIAutomationElement> cur = hit;
                    for (int step = 0; step < 4 && cur; ++step) {
                        consider(cur.Get(), "hit");
                        ComPtr<IUIAutomationElement> par;
                        if (FAILED(walker_->GetParentElement(cur.Get(), &par))) break;
                        cur = par;
                    }
                }
            }
        }

        // Strategy 3: Bounded reverse-order DFS from Antigravity HWND root
        int visited = 0;
        int docsSeen = 0;
        if (rootWin) {
            struct StackItem { ComPtr<IUIAutomationElement> elem; int docDepth; };
            std::vector<StackItem> stack;
            stack.push_back({ rootWin, 0 });

            while (!stack.empty() && visited < hints.maxNodes) {
                StackItem item = std::move(stack.back());
                stack.pop_back();
                ++visited;

                CONTROLTYPEID ct = 0;
                item.elem->get_CurrentControlType(&ct);
                int nextDocDepth = item.docDepth;

                if (ct == UIA_DocumentControlTypeId) {
                    ++docsSeen;
                    if (item.docDepth >= 1) {
                        std::string nm = toLowerAscii(getElemStr(item.elem.Get(), &IUIAutomationElement::get_CurrentName));
                        if (nm.find("ambient studio") != std::string::npos
                            || nm.find("codex") != std::string::npos
                            || nm.rfind("ui://", 0) == 0
                            || nm.rfind("about:", 0) == 0
                            || nm.rfind("blob:", 0) == 0
                            || nm.rfind("data:", 0) == 0) {
                            continue;
                        }
                        if (item.docDepth >= 2) continue;
                    }
                    nextDocDepth = item.docDepth + 1;
                }

                if (ct == UIA_EditControlTypeId || ct == UIA_DocumentControlTypeId || ct == UIA_GroupControlTypeId) {
                    consider(item.elem.Get(), "dfs");
                }

                bool hasStrong = false;
                for (const auto& c : candidates) {
                    if (c.score >= 100) { hasStrong = true; break; }
                }
                if (hasStrong && visited > 95) break;

                // Collect children (prioritize tail since chat composer sits near end of DOM)
                std::vector<ComPtr<IUIAutomationElement>> children;
                ComPtr<IUIAutomationElement> ch;
                if (SUCCEEDED(walker_->GetFirstChildElement(item.elem.Get(), &ch))) {
                    while (ch && children.size() < 64) {
                        children.push_back(ch);
                        ComPtr<IUIAutomationElement> nxt;
                        if (FAILED(walker_->GetNextSiblingElement(ch.Get(), &nxt))) break;
                        ch = nxt;
                    }
                }
                if (children.size() > 36) {
                    for (size_t i = 0; i < 8; ++i) stack.push_back({ children[i], nextDocDepth });
                    for (size_t i = children.size() - 18; i < children.size(); ++i) stack.push_back({ children[i], nextDocDepth });
                } else {
                    for (auto& c : children) stack.push_back({ c, nextDocDepth });
                }
            }
        }

        std::sort(candidates.begin(), candidates.end(), [](const ComposerCandidate& a, const ComposerCandidate& b) {
            return a.score > b.score;
        });

        for (const auto& cand : candidates) {
            if (isComposerUnoccluded(cand, pid, winRect, sScale)) {
                cachedElem_ = cand.element;
                cachedPid_ = pid;
                cachedHwnd_ = targetHwnd;
                cachedRole_ = cand.role;

                RectF anchor = cand.verifiedCardRect.value_or(cand.editableRect);
                GeometrySource gSrc = cand.verifiedCardRect.has_value() ? GeometrySource::Card : GeometrySource::Editable;
                PageMode mode = classifyPageMode(anchor, winH, hints);

                debugSample.push_back("picked:" + cand.role + "(s=" + std::to_string(cand.score) + "," + cand.hintTag + ")@" + fmtRect(cand.editableRect));
                debugSample.push_back(std::string("geom=") + geometrySourceToString(gSrc) + "(" + cand.cardNote + ")");
                debugSample.push_back(std::string("mode=") + pageModeToString(mode));
                if (debugSample.size() > 10) debugSample.resize(10);

                UIATrackingSnapshot snap;
                snap.generation = generation;
                snap.uiaReady = true;
                snap.pageMode = mode;
                snap.geometrySource = gSrc;
                snap.editableRect = cand.editableRect;
                snap.verifiedCardRect = cand.verifiedCardRect;
                snap.summary = formatSummary(mode, anchor, gSrc);
                snap.debugSample = std::move(debugSample);
                lastGood_ = snap;
                hasLastGood_ = true;
                lastGoodAt_ = now;
                return snap;
            }
        }

        bool treeWarmingUp = (rootWin != nullptr && visited <= 12 && candidates.empty());
        if (treeWarmingUp) {
            cachedElem_.Reset();
            hasLastGood_ = false;
            UIATrackingSnapshot snap;
            snap.generation = generation;
            snap.uiaReady = true;
            snap.pageMode = PageMode::WarmingUp;
            snap.needsWarmupRetry = true;
            snap.summary = "正在同步页面 UI Automation 树…";
            debugSample.push_back("visited=" + std::to_string(visited) + " docs=" + std::to_string(docsSeen) + " warmingUp=true");
            snap.debugSample = std::move(debugSample);
            return snap;
        }

        // Short 140ms hysteresis on transient typing relayout when not forced
        if (!forceFullScan && hasLastGood_ && cachedPid_ == pid && cachedHwnd_ == targetHwnd
            && (lastGood_.pageMode == PageMode::ActiveChat || lastGood_.pageMode == PageMode::WelcomeStandby)
            && (now - lastGoodAt_) < 0.14) {
            UIATrackingSnapshot reused = lastGood_;
            reused.generation = generation;
            return reused;
        }

        cachedElem_.Reset();
        hasLastGood_ = false;
        debugSample.push_back("visited=" + std::to_string(visited) + " docs=" + std::to_string(docsSeen) + " mode=noComposer");
        if (debugSample.size() > 10) debugSample.resize(10);

        UIATrackingSnapshot snap;
        snap.generation = generation;
        snap.uiaReady = true;
        snap.pageMode = PageMode::NoComposer;
        snap.summary = "当前界面无聊天输入框（特效已自动隐藏）";
        snap.debugSample = std::move(debugSample);
        return snap;
    }

private:
    ComPtr<IUIAutomation> uia_;
    ComPtr<IUIAutomationTreeWalker> walker_;
    ComPtr<IUIAutomationElement> cachedElem_;
    uint32_t cachedPid_ = 0;
    HWND cachedHwnd_ = nullptr;
    std::string cachedRole_;
    UIATrackingSnapshot lastGood_;
    bool hasLastGood_ = false;
    double lastGoodAt_ = 0.0;

    bool isInsideExcludedIframe(IUIAutomationElement* elem) {
        ComPtr<IUIAutomationElement> cur = elem;
        int docCount = 0;
        for (int step = 0; step < 18 && cur; ++step) {
            CONTROLTYPEID ct = 0;
            cur->get_CurrentControlType(&ct);
            if (ct == UIA_DocumentControlTypeId) {
                ++docCount;
                std::string nm = toLowerAscii(getElemStr(cur.Get(), &IUIAutomationElement::get_CurrentName));
                if (nm.find("ambient studio") != std::string::npos
                    || nm.find("codex") != std::string::npos
                    || nm.rfind("ui://", 0) == 0
                    || nm.rfind("about:", 0) == 0
                    || nm.rfind("blob:", 0) == 0
                    || nm.rfind("data:", 0) == 0) {
                    return true;
                }
            }
            if (ct == UIA_WindowControlTypeId) break;
            ComPtr<IUIAutomationElement> par;
            if (FAILED(walker_->GetParentElement(cur.Get(), &par))) break;
            cur = par;
        }
        return docCount >= 2;
    }

    bool isRectPlausibleComposer(const RectF& r, float winW, float winH, float s, const AxHintsConfig& hints) {
        if (r.width < static_cast<float>(hints.minComposerWidth) * s
            || r.height < 22.0f * s
            || r.height > static_cast<float>(hints.maxComposerHeight) * s
            || r.width > winW * 0.96f) {
            return false;
        }
        if (r.right() <= 20.0f * s || r.left() >= winW - 20.0f * s) return false;
        // Top title bar guard (top-down coords: top < 56*s is title bar; bottom > winH - 10*s is okay down to bottom edge)
        if (r.top() < 56.0f * s || r.bottom() > winH - 4.0f * s) return false;
        if (r.right() < winW * 0.28f && r.width < 320.0f * s) return false;
        return true;
    }

    int countComposerControls(IUIAutomationElement* root, IUIAutomationElement* skipSubtree, int budget) {
        std::vector<ComPtr<IUIAutomationElement>> stack;
        stack.push_back(root);
        int visited = 0;
        int buttons = 0;

        while (!stack.empty() && visited < budget) {
            ComPtr<IUIAutomationElement> node = std::move(stack.back());
            stack.pop_back();
            BOOL same = FALSE;
            if (skipSubtree && SUCCEEDED(uia_->CompareElements(node.Get(), skipSubtree, &same)) && same) {
                continue;
            }
            ++visited;

            CONTROLTYPEID ct = 0;
            node->get_CurrentControlType(&ct);
            if (ct == UIA_ButtonControlTypeId || ct == UIA_MenuItemControlTypeId || ct == UIA_SplitButtonControlTypeId) {
                ++buttons;
                if (buttons >= 2) return buttons;
            }

            ComPtr<IUIAutomationElement> ch;
            int childCount = 0;
            if (SUCCEEDED(walker_->GetFirstChildElement(node.Get(), &ch))) {
                while (ch && childCount < 24) {
                    BOOL skipChild = FALSE;
                    if (!skipSubtree || FAILED(uia_->CompareElements(ch.Get(), skipSubtree, &skipChild)) || !skipChild) {
                        stack.push_back(ch);
                    }
                    ++childCount;
                    ComPtr<IUIAutomationElement> nxt;
                    if (FAILED(walker_->GetNextSiblingElement(ch.Get(), &nxt))) break;
                    ch = nxt;
                }
            }
        }
        return buttons;
    }

    CardCheckResult measureVerifiedComposerCard(
        IUIAutomationElement* elem,
        const RectF& baseRect,
        const RECT& winRect,
        float winW,
        float winH,
        float s
    ) {
        CardCheckResult res;
        ComPtr<IUIAutomationElement> cur;
        if (FAILED(walker_->GetParentElement(elem, &cur))) return res;

        for (int level = 1; level <= 7 && cur; ++level) {
            CONTROLTYPEID ct = 0;
            cur->get_CurrentControlType(&ct);
            if (ct == UIA_DocumentControlTypeId || ct == UIA_WindowControlTypeId) break;

            auto prOpt = getLocalRect(cur.Get(), winRect);
            if (prOpt.has_value()) {
                const RectF& pr = *prOpt;
                if (pr.height > 380.0f * s || pr.width > baseRect.width + 150.0f * s || pr.width > winW * 0.88f) {
                    break;
                }
                bool encloses = pr.left() <= baseRect.left() + 2.0f * s
                             && pr.right() >= baseRect.right() - 2.0f * s
                             && pr.top() <= baseRect.top() + 2.0f * s
                             && pr.bottom() >= baseRect.bottom() - 2.0f * s;
                float maxAllowedH = std::min(380.0f * s, std::max(baseRect.height + 120.0f * s, 148.0f * s));
                if (encloses
                    && pr.width <= baseRect.width + 130.0f * s
                    && pr.height <= maxAllowedH
                    && pr.bottom() <= winH - 2.0f * s) {
                    int ctrlCount = countComposerControls(cur.Get(), elem, 64);
                    if (ctrlCount > 0) {
                        res.hasControls = true;
                        res.cardRect = pr;
                        res.note = "L" + std::to_string(level) + ":" + std::to_string(static_cast<int>(pr.width))
                                 + "x" + std::to_string(static_cast<int>(pr.height)) + ":btn=" + std::to_string(ctrlCount);
                    } else if (!res.cardRect.has_value()
                               && (pr.height >= baseRect.height + 16.0f * s || pr.width >= baseRect.width + 14.0f * s)) {
                        res.cardRect = pr;
                        res.note = "L" + std::to_string(level) + ":" + std::to_string(static_cast<int>(pr.width))
                                 + "x" + std::to_string(static_cast<int>(pr.height)) + ":wrap";
                    }
                }
            }

            ComPtr<IUIAutomationElement> par;
            if (FAILED(walker_->GetParentElement(cur.Get(), &par))) break;
            cur = par;
        }
        return res;
    }

    std::optional<ComposerCandidate> evaluateCandidate(
        IUIAutomationElement* elem,
        const RECT& winRect,
        float winW,
        float winH,
        float s,
        const AxHintsConfig& hints
    ) {
        if (!elem) return std::nullopt;

        BOOL offscreen = FALSE;
        if (SUCCEEDED(elem->get_CurrentIsOffscreen(&offscreen)) && offscreen) return std::nullopt;

        CONTROLTYPEID ct = 0;
        if (FAILED(elem->get_CurrentControlType(&ct))) return std::nullopt;
        if (ct != UIA_EditControlTypeId && ct != UIA_GroupControlTypeId && ct != UIA_DocumentControlTypeId) {
            return std::nullopt;
        }

        std::string ariaRole = toLowerAscii(getElemStr(elem, &IUIAutomationElement::get_CurrentAriaRole));
        if (ariaRole == "searchbox") return std::nullopt;

        BOOL focusable = FALSE;
        elem->get_CurrentIsKeyboardFocusable(&focusable);

        bool isEditableValue = false;
        {
            ComPtr<IUIAutomationValuePattern> valPat;
            if (SUCCEEDED(elem->GetCurrentPatternAs(UIA_ValuePatternId, IID_PPV_ARGS(&valPat))) && valPat) {
                BOOL readOnly = TRUE;
                if (SUCCEEDED(valPat->get_CurrentIsReadOnly(&readOnly)) && !readOnly) {
                    isEditableValue = true;
                }
            }
        }

        if (ct != UIA_EditControlTypeId) {
            if (!isEditableValue && ariaRole != "textbox") {
                return std::nullopt;
            }
            if (!focusable) return std::nullopt;
        }

        if (isInsideExcludedIframe(elem)) return std::nullopt;

        auto localOpt = getLocalRect(elem, winRect);
        if (!localOpt.has_value() || !isRectPlausibleComposer(*localOpt, winW, winH, s, hints)) {
            return std::nullopt;
        }
        const RectF& localRect = *localOpt;

        std::string name = toLowerAscii(getElemStr(elem, &IUIAutomationElement::get_CurrentName));
        std::string helpText = toLowerAscii(getElemStr(elem, &IUIAutomationElement::get_CurrentHelpText));
        std::string className = toLowerAscii(getElemStr(elem, &IUIAutomationElement::get_CurrentClassName));
        std::string autoId = toLowerAscii(getElemStr(elem, &IUIAutomationElement::get_CurrentAutomationId));
        std::string meta = name + " " + helpText + " " + className + " " + autoId + " " + ariaRole;

        for (const auto& bad : hints.ignoreKeywords) {
            if (!bad.empty() && meta.find(toLowerAscii(bad)) != std::string::npos) {
                return std::nullopt;
            }
        }
        if (meta.find("monaco") != std::string::npos
            || meta.find("codemirror") != std::string::npos
            || meta.find("xterm") != std::string::npos
            || meta.find("terminal") != std::string::npos) {
            return std::nullopt;
        }

        bool matchedKeyword = false;
        std::string hintTag = "ctx";
        for (const auto& kw : hints.composerKeywords) {
            if (!kw.empty() && meta.find(toLowerAscii(kw)) != std::string::npos) {
                matchedKeyword = true;
                hintTag = kw;
                break;
            }
        }

        CardCheckResult cardCheck = measureVerifiedComposerCard(elem, localRect, winRect, winW, winH, s);
        if (!matchedKeyword && !cardCheck.hasControls) {
            return std::nullopt;
        }

        int score = 0;
        std::string roleStr = (ct == UIA_EditControlTypeId) ? "Edit" : (ct == UIA_GroupControlTypeId ? "Group" : "Document");
        if (ct == UIA_EditControlTypeId) score += 55;
        else score += 42;
        if (matchedKeyword) score += 45;
        if (cardCheck.hasControls) score += 28;
        BOOL hasFocus = FALSE;
        if (SUCCEEDED(elem->get_CurrentHasKeyboardFocus(&hasFocus)) && hasFocus) score += 16;
        if (localRect.left() >= 140.0f * s || localRect.width >= winW * 0.34f) score += 16;
        // Lower two-thirds of window (top-down y)
        if (localRect.bottom() > winH * 0.32f) score += 12;
        if (localRect.height >= 32.0f * s) score += 8;
        if (localRect.width >= 340.0f * s) score += 8;

        if (score < 85) return std::nullopt;

        ComposerCandidate cand;
        cand.element = elem;
        cand.editableRect = localRect;
        cand.verifiedCardRect = cardCheck.cardRect;
        cand.score = score;
        cand.role = roleStr;
        cand.hintTag = hintTag;
        cand.cardNote = cardCheck.note;
        return cand;
    }

    bool isComposerUnoccluded(const ComposerCandidate& cand, uint32_t pid, const RECT& winRect, float s) {
        const RectF& r = cand.editableRect;
        const RectF card = cand.verifiedCardRect.value_or(r);
        const RectF expanded = card.inset(-8.0f * s, -8.0f * s);

        std::vector<std::pair<float, float>> probes = {
            { r.midX(), r.midY() },
            { r.left() + std::max(14.0f * s, r.width * 0.14f), r.midY() },
            { r.right() - std::max(14.0f * s, r.width * 0.14f), r.midY() },
        };
        if (cand.verifiedCardRect.has_value() && cand.verifiedCardRect->height > r.height + 16.0f * s) {
            const RectF& vc = *cand.verifiedCardRect;
            probes.push_back({ vc.left() + 26.0f * s, vc.bottom() - 14.0f * s });
            probes.push_back({ vc.right() - 26.0f * s, vc.bottom() - 14.0f * s });
        }

        for (const auto& [lx, ly] : probes) {
            POINT pt{};
            pt.x = winRect.left + static_cast<LONG>(lx);
            pt.y = winRect.top + static_cast<LONG>(ly);
            ComPtr<IUIAutomationElement> hit;
            if (FAILED(uia_->ElementFromPoint(pt, &hit)) || !hit) continue;

            int hPid = 0;
            if (FAILED(hit->get_CurrentProcessId(&hPid)) || static_cast<uint32_t>(hPid) != pid) continue;
            if (isInsideExcludedIframe(hit.Get())) continue;

            BOOL same = FALSE;
            if (SUCCEEDED(uia_->CompareElements(hit.Get(), cand.element.Get(), &same)) && same) return true;

            ComPtr<IUIAutomationElement> cur = hit;
            for (int step = 0; step < 6 && cur; ++step) {
                same = FALSE;
                if (SUCCEEDED(uia_->CompareElements(cur.Get(), cand.element.Get(), &same)) && same) return true;
                ComPtr<IUIAutomationElement> par;
                if (FAILED(walker_->GetParentElement(cur.Get(), &par))) break;
                cur = par;
            }
            if (auto hitRect = getLocalRect(hit.Get(), winRect); hitRect.has_value() && hitRect->intersects(expanded)) {
                return true;
            }
        }
        return false;
    }

    PageMode classifyPageMode(const RectF& anchor, float winH, const AxHintsConfig& hints) {
        // Distance from bottom edge normalized to window height
        float bottomDistRatio = (winH - anchor.bottom()) / std::max(winH, 1.0f);
        return (bottomDistRatio >= static_cast<float>(hints.welcomeCenterMinYRatio))
            ? PageMode::WelcomeStandby
            : PageMode::ActiveChat;
    }
};

struct ComMtaScope {
    HRESULT hr = E_FAIL;
    ComMtaScope() : hr(CoInitializeEx(nullptr, COINIT_MULTITHREADED)) {}
    ~ComMtaScope() {
        if (SUCCEEDED(hr)) {
            CoUninitialize();
        }
    }
    ComMtaScope(const ComMtaScope&) = delete;
    ComMtaScope& operator=(const ComMtaScope&) = delete;
};

} // namespace

UIATracker::UIATracker() = default;

UIATracker::~UIATracker() {
    stop();
}

void UIATracker::start(HWND notifyHwnd, UINT notifyMessage) {
    stop();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        notifyHwnd_ = notifyHwnd;
        notifyMsg_ = notifyMessage;
        running_ = true;
        hasPending_ = false;
    }
    worker_ = std::thread([this]() { workerLoop(); });
}

void UIATracker::stop() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_) return;
        running_ = false;
    }
    cv_.notify_all();
    if (worker_.joinable()) {
        worker_.join();
    }
}

void UIATracker::invalidateCache(bool clearHysteresis) {
    std::lock_guard<std::mutex> lock(mutex_);
    clearCacheFlag_ = true;
    if (clearHysteresis) clearHysteresisFlag_ = true;
}

void UIATracker::probeAsync(
    uint64_t generation,
    uint32_t pid,
    HWND targetHwnd,
    RECT targetRect,
    float dpiScale,
    bool antigravityFrontmost,
    const AxHintsConfig& hints,
    bool forceFullScan
) {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_) return;
        if (generation > latestGen_) latestGen_ = generation;
        pendingReq_ = ProbeRequest{
            generation, pid, targetHwnd, targetRect, dpiScale, antigravityFrontmost, hints, forceFullScan
        };
        hasPending_ = true;
    }
    cv_.notify_one();
}

UIATrackingSnapshot UIATracker::latestSnapshot() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return latestSnap_;
}

void UIATracker::workerLoop() {
    ComMtaScope com;
    UIAWorkerContext ctx;
    bool uiaOk = ctx.init();

    {
        std::lock_guard<std::mutex> lock(mutex_);
        latestSnap_.uiaReady = uiaOk;
        latestSnap_.pageMode = uiaOk ? PageMode::Inactive : PageMode::Unavailable;
        latestSnap_.summary = uiaOk ? "UIA 已就绪 · 等待 Antigravity 激活" : "Windows UI Automation 初始化失败";
    }
    if (notifyHwnd_) PostMessageW(notifyHwnd_, notifyMsg_, 0, 0);

    while (true) {
        ProbeRequest req;
        bool doReset = false;
        bool doClearHyst = false;
        {
            std::unique_lock<std::mutex> lock(mutex_);
            cv_.wait(lock, [this]() { return !running_ || hasPending_; });
            if (!running_) break;
            req = pendingReq_;
            hasPending_ = false;
            doReset = clearCacheFlag_;
            doClearHyst = clearHysteresisFlag_;
            clearCacheFlag_ = false;
            clearHysteresisFlag_ = false;
            if (req.generation < latestGen_) continue;
        }

        if (doReset) ctx.resetCache(doClearHyst);

        UIATrackingSnapshot snap = ctx.probe(
            req.generation, req.pid, req.targetHwnd, req.targetRect,
            req.dpiScale, req.antigravityFrontmost, req.hints, req.forceFullScan
        );

        bool shouldNotify = false;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (snap.generation >= latestGen_) {
                if (snap != latestSnap_) {
                    latestSnap_ = std::move(snap);
                    shouldNotify = true;
                }
            }
        }
        if (shouldNotify && notifyHwnd_) {
            PostMessageW(notifyHwnd_, notifyMsg_, 0, 0);
        }
    }
}

bool UIATracker::checkUiaAvailableSync() {
    ComMtaScope com;
    UIAWorkerContext ctx;
    return ctx.init();
}

UIATrackingSnapshot UIATracker::dumpDiagnosticsSync(
    uint32_t pid,
    HWND targetHwnd,
    RECT targetRect,
    float dpiScale,
    const AxHintsConfig& hints
) {
    ComMtaScope com;
    UIAWorkerContext ctx;
    UIATrackingSnapshot snap;
    if (ctx.init()) {
        snap = ctx.probe(1, pid, targetHwnd, targetRect, dpiScale, true, hints, true);
    } else {
        snap.uiaReady = false;
        snap.pageMode = PageMode::Unavailable;
        snap.summary = "Windows UI Automation 初始化失败";
    }
    return snap;
}

} // namespace agy
