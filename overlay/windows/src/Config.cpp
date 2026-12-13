#include "Config.hpp"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <iomanip>
#include <map>
#include <sstream>

namespace agy {

namespace {

// Minimal self-contained JSON value & recursive-descent parser (UTF-8, zero external libs).
struct JsonValue {
    enum class Type { Null, Bool, Number, String, Array, Object };
    Type type = Type::Null;
    bool boolVal = false;
    double numVal = 0.0;
    std::string strVal;
    std::vector<JsonValue> arrVal;
    std::map<std::string, JsonValue> objVal;

    const JsonValue* get(const std::string& k) const {
        if (type != Type::Object) return nullptr;
        auto it = objVal.find(k);
        return (it != objVal.end()) ? &it->second : nullptr;
    }
};

class JsonParser {
public:
    explicit JsonParser(const std::string& src) : s_(src) {}

    bool parse(JsonValue& out) {
        skipWs();
        if (!parseValue(out)) return false;
        skipWs();
        return pos_ == s_.size();
    }

private:
    const std::string& s_;
    size_t pos_ = 0;

    void skipWs() {
        while (pos_ < s_.size() && (s_[pos_] == ' ' || s_[pos_] == '\t' || s_[pos_] == '\r' || s_[pos_] == '\n')) {
            ++pos_;
        }
    }

    bool parseValue(JsonValue& out) {
        skipWs();
        if (pos_ >= s_.size()) return false;
        char c = s_[pos_];
        if (c == '{') return parseObject(out);
        if (c == '[') return parseArray(out);
        if (c == '"') {
            out.type = JsonValue::Type::String;
            return parseString(out.strVal);
        }
        if (c == 't' && s_.compare(pos_, 4, "true") == 0) {
            pos_ += 4;
            out.type = JsonValue::Type::Bool;
            out.boolVal = true;
            return true;
        }
        if (c == 'f' && s_.compare(pos_, 5, "false") == 0) {
            pos_ += 5;
            out.type = JsonValue::Type::Bool;
            out.boolVal = false;
            return true;
        }
        if (c == 'n' && s_.compare(pos_, 4, "null") == 0) {
            pos_ += 4;
            out.type = JsonValue::Type::Null;
            return true;
        }
        if (c == '-' || (c >= '0' && c <= '9')) return parseNumber(out);
        return false;
    }

    static void appendUtf8(std::string& dst, uint32_t cp) {
        if (cp <= 0x7F) {
            dst.push_back(static_cast<char>(cp));
        } else if (cp <= 0x7FF) {
            dst.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp <= 0xFFFF) {
            dst.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            dst.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }

    bool parseHex4(uint32_t& out) {
        if (pos_ + 4 > s_.size()) return false;
        uint32_t v = 0;
        for (int i = 0; i < 4; ++i) {
            char c = s_[pos_++];
            v <<= 4;
            if (c >= '0' && c <= '9') v |= static_cast<uint32_t>(c - '0');
            else if (c >= 'a' && c <= 'f') v |= static_cast<uint32_t>(10 + c - 'a');
            else if (c >= 'A' && c <= 'F') v |= static_cast<uint32_t>(10 + c - 'A');
            else return false;
        }
        out = v;
        return true;
    }

    bool parseString(std::string& out) {
        if (pos_ >= s_.size() || s_[pos_] != '"') return false;
        ++pos_;
        out.clear();
        while (pos_ < s_.size()) {
            char c = s_[pos_++];
            if (c == '"') return true;
            if (c == '\\') {
                if (pos_ >= s_.size()) return false;
                char esc = s_[pos_++];
                switch (esc) {
                    case '"': out.push_back('"'); break;
                    case '\\': out.push_back('\\'); break;
                    case '/': out.push_back('/'); break;
                    case 'b': out.push_back('\b'); break;
                    case 'f': out.push_back('\f'); break;
                    case 'n': out.push_back('\n'); break;
                    case 'r': out.push_back('\r'); break;
                    case 't': out.push_back('\t'); break;
                    case 'u': {
                        uint32_t cp = 0;
                        if (!parseHex4(cp)) return false;
                        if (cp >= 0xD800 && cp <= 0xDBFF && pos_ + 2 <= s_.size() && s_[pos_] == '\\' && s_[pos_ + 1] == 'u') {
                            pos_ += 2;
                            uint32_t lo = 0;
                            if (!parseHex4(lo)) return false;
                            cp = 0x10000 + (((cp - 0xD800) << 10) | (lo - 0xDC00));
                        }
                        appendUtf8(out, cp);
                        break;
                    }
                    default: out.push_back(esc); break;
                }
            } else {
                out.push_back(c);
            }
        }
        return false;
    }

    bool parseNumber(JsonValue& out) {
        size_t start = pos_;
        if (s_[pos_] == '-') ++pos_;
        while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        if (pos_ < s_.size() && s_[pos_] == '.') {
            ++pos_;
            while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        }
        if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) ++pos_;
            while (pos_ < s_.size() && std::isdigit(static_cast<unsigned char>(s_[pos_]))) ++pos_;
        }
        try {
            out.numVal = std::stod(s_.substr(start, pos_ - start));
            out.type = JsonValue::Type::Number;
            return std::isfinite(out.numVal);
        } catch (...) {
            return false;
        }
    }

    bool parseArray(JsonValue& out) {
        ++pos_; // '['
        out.type = JsonValue::Type::Array;
        out.arrVal.clear();
        skipWs();
        if (pos_ < s_.size() && s_[pos_] == ']') {
            ++pos_;
            return true;
        }
        while (pos_ < s_.size()) {
            JsonValue elem;
            if (!parseValue(elem)) return false;
            out.arrVal.push_back(std::move(elem));
            skipWs();
            if (pos_ >= s_.size()) return false;
            if (s_[pos_] == ']') { ++pos_; return true; }
            if (s_[pos_] != ',') return false;
            ++pos_;
        }
        return false;
    }

    bool parseObject(JsonValue& out) {
        ++pos_; // '{'
        out.type = JsonValue::Type::Object;
        out.objVal.clear();
        skipWs();
        if (pos_ < s_.size() && s_[pos_] == '}') {
            ++pos_;
            return true;
        }
        while (pos_ < s_.size()) {
            skipWs();
            std::string key;
            if (!parseString(key)) return false;
            skipWs();
            if (pos_ >= s_.size() || s_[pos_] != ':') return false;
            ++pos_;
            JsonValue val;
            if (!parseValue(val)) return false;
            out.objVal[std::move(key)] = std::move(val);
            skipWs();
            if (pos_ >= s_.size()) return false;
            if (s_[pos_] == '}') { ++pos_; return true; }
            if (s_[pos_] != ',') return false;
            ++pos_;
        }
        return false;
    }
};

double readNum(const JsonValue* v, double def) {
    return (v && v->type == JsonValue::Type::Number && std::isfinite(v->numVal)) ? v->numVal : def;
}
int readInt(const JsonValue* v, int def) {
    return (v && v->type == JsonValue::Type::Number && std::isfinite(v->numVal)) ? static_cast<int>(std::llround(v->numVal)) : def;
}
bool readBool(const JsonValue* v, bool def) {
    return (v && v->type == JsonValue::Type::Bool) ? v->boolVal : def;
}
std::string readStr(const JsonValue* v, const std::string& def) {
    return (v && v->type == JsonValue::Type::String) ? v->strVal : def;
}
std::vector<std::string> readStrArr(const JsonValue* v, const std::vector<std::string>& def) {
    if (!v || v->type != JsonValue::Type::Array) return def;
    std::vector<std::string> out;
    for (const auto& item : v->arrVal) {
        if (item.type == JsonValue::Type::String && !item.strVal.empty() && item.strVal.size() <= 48) {
            out.push_back(toLowerAscii(item.strVal));
            if (out.size() >= 32) break;
        }
    }
    return out.empty() ? def : out;
}

std::wstring getEnvWide(const wchar_t* name) {
    DWORD needed = GetEnvironmentVariableW(name, nullptr, 0);
    if (needed == 0) return L"";
    std::wstring buf(needed, L'\0');
    DWORD written = GetEnvironmentVariableW(name, buf.data(), needed);
    if (written == 0) return L"";
    buf.resize(written);
    return buf;
}

void createDirectoriesRecursive(const std::wstring& dir) {
    if (dir.empty()) return;
    std::wstring cur;
    for (size_t i = 0; i < dir.size(); ++i) {
        wchar_t ch = dir[i];
        cur.push_back(ch);
        if ((ch == L'\\' || ch == L'/') && cur.size() > 3) {
            CreateDirectoryW(cur.c_str(), nullptr);
        }
    }
    CreateDirectoryW(cur.c_str(), nullptr);
}

std::string serializeRect(const RectF& r) {
    std::ostringstream oss;
    oss << "{\"x\":" << std::fixed << std::setprecision(1) << r.x
        << ",\"y\":" << r.y
        << ",\"width\":" << r.width
        << ",\"height\":" << r.height << "}";
    return oss.str();
}

std::string serializeStrArray(const std::vector<std::string>& arr) {
    std::ostringstream oss;
    oss << "[";
    for (size_t i = 0; i < arr.size(); ++i) {
        if (i > 0) oss << ",";
        oss << "\"" << jsonEscape(arr[i]) << "\"";
    }
    oss << "]";
    return oss.str();
}

} // namespace

std::wstring utf8ToWide(const std::string& s) {
    if (s.empty()) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return L"";
    std::wstring out(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(), n);
    return out;
}

std::string wideToUtf8(const std::wstring& w) {
    if (w.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    if (n <= 0) return "";
    std::string out(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), out.data(), n, nullptr, nullptr);
    return out;
}

std::string toLowerAscii(std::string s) {
    for (char& ch : s) {
        if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
    }
    return s;
}

std::string jsonEscape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
                break;
        }
    }
    return out;
}

std::string isoNowUtc() {
    SYSTEMTIME st{};
    GetSystemTime(&st);
    char buf[32];
    std::snprintf(buf, sizeof(buf), "%04u-%02u-%02uT%02u:%02u:%02uZ",
                  st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    return buf;
}

AmbientConfig AmbientConfig::clamped(AmbientConfig c) {
    c.version = 2;
    if (c.preset != "frost" && c.preset != "sakura" && c.preset != "firefly" && c.preset != "stardust") {
        c.preset = "frost";
    }
    if (c.scope != "composer" && c.scope != "window") {
        c.scope = "composer";
    }
    c.density = std::clamp(c.density, 0.1, 1.0);
    c.speed = std::clamp(c.speed, 0.15, 1.5);
    c.opacity = std::clamp(c.opacity, 0.1, 1.0);
    c.composerHeight = std::clamp(c.composerHeight, 90, 420);
    c.composerSidePad = std::clamp(c.composerSidePad, 0, 120);
    c.sidebarInset = std::clamp(c.sidebarInset, 0, 520);
    c.composerBottomMargin = std::clamp(c.composerBottomMargin, 0, 120);
    c.frostGlow = std::clamp(c.frostGlow, 0.0, 1.0);
    c.borderEffectStrength = std::clamp(c.borderEffectStrength, 0.0, 1.0);
    c.breezeStrength = std::clamp(c.breezeStrength, 0.0, 1.0);
    c.axHints.minComposerWidth = std::clamp(c.axHints.minComposerWidth, 120, 600);
    c.axHints.maxComposerHeight = std::clamp(c.axHints.maxComposerHeight, 140, 520);
    c.axHints.welcomeCenterMinYRatio = std::clamp(c.axHints.welcomeCenterMinYRatio, 0.12, 0.55);
    c.axHints.maxNodes = std::clamp(c.axHints.maxNodes, 120, 1500);
    c.standby.imageBlur = std::clamp(c.standby.imageBlur, 0, 36);
    c.standby.imageDim = std::clamp(c.standby.imageDim, 0.0, 0.8);
    return c;
}

StateStore::StateStore(const std::wstring& customStateDir) {
    if (!customStateDir.empty()) {
        stateDir_ = customStateDir;
    } else {
        std::wstring envDir = getEnvWide(L"AGY_AMBIENT_STATE_DIR");
        if (!envDir.empty()) {
            stateDir_ = envDir;
        } else {
            std::wstring home = getEnvWide(L"USERPROFILE");
            if (home.empty()) home = L".";
            stateDir_ = home + L"\\.gemini\\antigravity\\agy-ambient";
        }
    }
    while (stateDir_.size() > 3 && (stateDir_.back() == L'\\' || stateDir_.back() == L'/')) {
        stateDir_.pop_back();
    }
    configPath_ = stateDir_ + L"\\config.json";
    statusPath_ = stateDir_ + L"\\overlay.status.json";
    commandPath_ = stateDir_ + L"\\command.json";
    pidPath_ = stateDir_ + L"\\overlay.pid";
    ensureDir();
}

void StateStore::ensureDir() {
    createDirectoriesRecursive(stateDir_);
}

std::optional<std::string> StateStore::readFileUtf8(const std::wstring& path) {
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return std::nullopt;
    LARGE_INTEGER sz{};
    if (!GetFileSizeEx(h, &sz) || sz.QuadPart <= 0 || sz.QuadPart > 1024 * 1024) {
        CloseHandle(h);
        return std::nullopt;
    }
    std::string data(static_cast<size_t>(sz.QuadPart), '\0');
    DWORD readBytes = 0;
    BOOL ok = ReadFile(h, data.data(), static_cast<DWORD>(data.size()), &readBytes, nullptr);
    CloseHandle(h);
    if (!ok) return std::nullopt;
    data.resize(readBytes);
    // Strip UTF-8 BOM if present
    if (data.size() >= 3 && static_cast<unsigned char>(data[0]) == 0xEF
        && static_cast<unsigned char>(data[1]) == 0xBB
        && static_cast<unsigned char>(data[2]) == 0xBF) {
        data.erase(0, 3);
    }
    return data;
}

bool StateStore::writeFileAtomic(const std::wstring& path, const std::string& utf8Content) {
    ensureDir();
    std::wstring tmp = path + L".tmp." + std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(GetTickCount64() & 0xFFFF);
    HANDLE h = CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) return false;
    DWORD written = 0;
    BOOL ok = WriteFile(h, utf8Content.data(), static_cast<DWORD>(utf8Content.size()), &written, nullptr);
    CloseHandle(h);
    if (!ok || written != utf8Content.size()) {
        DeleteFileW(tmp.c_str());
        return false;
    }
    for (int attempt = 0; attempt < 4; ++attempt) {
        if (MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            return true;
        }
        Sleep(10);
    }
    DeleteFileW(tmp.c_str());
    return false;
}

uint64_t StateStore::getFileMTime(const std::wstring& path) {
    WIN32_FILE_ATTRIBUTE_DATA info{};
    if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &info)) return 0;
    ULARGE_INTEGER u{};
    u.LowPart = info.ftLastWriteTime.dwLowDateTime;
    u.HighPart = info.ftLastWriteTime.dwHighDateTime;
    return u.QuadPart;
}

AmbientConfig StateStore::readConfig() {
    auto raw = readFileUtf8(configPath_);
    if (!raw.has_value()) {
        AmbientConfig def;
        writeConfig(def);
        lastConfigWriteTime_ = getFileMTime(configPath_);
        return def;
    }
    JsonValue root;
    JsonParser parser(*raw);
    if (!parser.parse(root) || root.type != JsonValue::Type::Object) {
        return AmbientConfig();
    }

    AmbientConfig c;
    c.version = readInt(root.get("version"), c.version);
    c.enabled = readBool(root.get("enabled"), c.enabled);
    c.preset = toLowerAscii(readStr(root.get("preset"), c.preset));
    c.scope = toLowerAscii(readStr(root.get("scope"), c.scope));
    c.density = readNum(root.get("density"), c.density);
    c.speed = readNum(root.get("speed"), c.speed);
    c.opacity = readNum(root.get("opacity"), c.opacity);
    c.composerHeight = readInt(root.get("composerHeight"), c.composerHeight);
    c.composerSidePad = readInt(root.get("composerSidePad"), c.composerSidePad);
    c.sidebarInset = readInt(root.get("sidebarInset"), c.sidebarInset);
    c.composerBottomMargin = readInt(root.get("composerBottomMargin"), c.composerBottomMargin);
    c.frostGlow = readNum(root.get("frostGlow"), c.frostGlow);
    c.borderEffect = readBool(root.get("borderEffect"), c.borderEffect);
    c.borderEffectStrength = readNum(root.get("borderEffectStrength"), c.borderEffectStrength);
    c.cursorBreeze = readBool(root.get("cursorBreeze"), c.cursorBreeze);
    c.breezeStrength = readNum(root.get("breezeStrength"), c.breezeStrength);
    c.reduceMotionRespect = readBool(root.get("reduceMotionRespect"), c.reduceMotionRespect);
    c.axStrictHide = readBool(root.get("axStrictHide"), c.axStrictHide);
    c.updatedAt = readStr(root.get("updatedAt"), "");

    if (const JsonValue* ax = root.get("axHints"); ax && ax->type == JsonValue::Type::Object) {
        c.axHints.minComposerWidth = readInt(ax->get("minComposerWidth"), c.axHints.minComposerWidth);
        c.axHints.maxComposerHeight = readInt(ax->get("maxComposerHeight"), c.axHints.maxComposerHeight);
        c.axHints.welcomeCenterMinYRatio = readNum(ax->get("welcomeCenterMinYRatio"), c.axHints.welcomeCenterMinYRatio);
        c.axHints.maxNodes = readInt(ax->get("maxNodes"), c.axHints.maxNodes);
        c.axHints.composerKeywords = readStrArr(ax->get("composerKeywords"), c.axHints.composerKeywords);
        c.axHints.ignoreKeywords = readStrArr(ax->get("ignoreKeywords"), c.axHints.ignoreKeywords);
    }

    if (const JsonValue* sb = root.get("standby"); sb && sb->type == JsonValue::Type::Object) {
        c.standby.backdropPreset = toLowerAscii(readStr(sb->get("backdropPreset"), c.standby.backdropPreset));
        c.standby.customImagePath = readStr(sb->get("customImagePath"), c.standby.customImagePath);
        c.standby.imageBlur = readInt(sb->get("imageBlur"), c.standby.imageBlur);
        c.standby.imageDim = readNum(sb->get("imageDim"), c.standby.imageDim);
        c.standby.showClock = readBool(sb->get("showClock"), c.standby.showClock);
        c.standby.showParticles = readBool(sb->get("showParticles"), c.standby.showParticles);
    }

    lastConfigWriteTime_ = getFileMTime(configPath_);
    return AmbientConfig::clamped(c);
}

void StateStore::writeConfig(const AmbientConfig& rawCfg) {
    AmbientConfig c = AmbientConfig::clamped(rawCfg);
    c.updatedAt = isoNowUtc();

    std::ostringstream oss;
    oss << std::fixed << std::setprecision(2);
    oss << "{\n"
        << "  \"version\": 2,\n"
        << "  \"enabled\": " << (c.enabled ? "true" : "false") << ",\n"
        << "  \"preset\": \"" << jsonEscape(c.preset) << "\",\n"
        << "  \"scope\": \"" << jsonEscape(c.scope) << "\",\n"
        << "  \"density\": " << c.density << ",\n"
        << "  \"speed\": " << c.speed << ",\n"
        << "  \"opacity\": " << c.opacity << ",\n"
        << "  \"composerHeight\": " << c.composerHeight << ",\n"
        << "  \"composerSidePad\": " << c.composerSidePad << ",\n"
        << "  \"sidebarInset\": " << c.sidebarInset << ",\n"
        << "  \"composerBottomMargin\": " << c.composerBottomMargin << ",\n"
        << "  \"frostGlow\": " << c.frostGlow << ",\n"
        << "  \"borderEffect\": " << (c.borderEffect ? "true" : "false") << ",\n"
        << "  \"borderEffectStrength\": " << c.borderEffectStrength << ",\n"
        << "  \"cursorBreeze\": " << (c.cursorBreeze ? "true" : "false") << ",\n"
        << "  \"breezeStrength\": " << c.breezeStrength << ",\n"
        << "  \"reduceMotionRespect\": " << (c.reduceMotionRespect ? "true" : "false") << ",\n"
        << "  \"axStrictHide\": " << (c.axStrictHide ? "true" : "false") << ",\n"
        << "  \"axHints\": {\n"
        << "    \"minComposerWidth\": " << c.axHints.minComposerWidth << ",\n"
        << "    \"maxComposerHeight\": " << c.axHints.maxComposerHeight << ",\n"
        << "    \"welcomeCenterMinYRatio\": " << c.axHints.welcomeCenterMinYRatio << ",\n"
        << "    \"maxNodes\": " << c.axHints.maxNodes << ",\n"
        << "    \"composerKeywords\": " << serializeStrArray(c.axHints.composerKeywords) << ",\n"
        << "    \"ignoreKeywords\": " << serializeStrArray(c.axHints.ignoreKeywords) << "\n"
        << "  },\n"
        << "  \"standby\": {\n"
        << "    \"backdropPreset\": \"" << jsonEscape(c.standby.backdropPreset) << "\",\n"
        << "    \"customImagePath\": \"" << jsonEscape(c.standby.customImagePath) << "\",\n"
        << "    \"imageBlur\": " << c.standby.imageBlur << ",\n"
        << "    \"imageDim\": " << c.standby.imageDim << ",\n"
        << "    \"showClock\": " << (c.standby.showClock ? "true" : "false") << ",\n"
        << "    \"showParticles\": " << (c.standby.showParticles ? "true" : "false") << "\n"
        << "  },\n"
        << "  \"updatedAt\": \"" << jsonEscape(c.updatedAt) << "\"\n"
        << "}\n";
    writeFileAtomic(configPath_, oss.str());
    lastConfigWriteTime_ = getFileMTime(configPath_);
}

void StateStore::writeStatus(const OverlayStatusPayload& st) {
    std::ostringstream oss;
    oss << "{\n"
        << "  \"accessibilityGranted\": " << (st.accessibilityGranted ? "true" : "false") << ",\n"
        << "  \"attached\": " << (st.attached ? "true" : "false") << ",\n"
        << "  \"axDebugSample\": " << serializeStrArray(st.axDebugSample) << ",\n"
        << "  \"axSummary\": \"" << jsonEscape(st.axSummary) << "\",\n";
    if (st.composerBounds.has_value()) {
        oss << "  \"composerBounds\": " << serializeRect(*st.composerBounds) << ",\n";
    }
    if (st.editableBounds.has_value()) {
        oss << "  \"editableBounds\": " << serializeRect(*st.editableBounds) << ",\n";
    }
    oss << "  \"enabled\": " << (st.enabled ? "true" : "false") << ",\n"
        << "  \"geometrySource\": \"" << jsonEscape(st.geometrySource) << "\",\n"
        << "  \"pageMode\": \"" << jsonEscape(st.pageMode) << "\",\n"
        << "  \"pid\": " << st.pid << ",\n"
        << "  \"platform\": \"" << jsonEscape(st.platform) << "\",\n"
        << "  \"preset\": \"" << jsonEscape(st.preset) << "\",\n"
        << "  \"reduceMotionActive\": " << (st.reduceMotionActive ? "true" : "false") << ",\n"
        << "  \"running\": " << (st.running ? "true" : "false") << ",\n"
        << "  \"scope\": \"" << jsonEscape(st.scope) << "\",\n"
        << "  \"updatedAt\": \"" << jsonEscape(st.updatedAt) << "\",\n"
        << "  \"version\": \"" << jsonEscape(st.version) << "\",\n"
        << "  \"visible\": " << (st.visible ? "true" : "false");
    if (st.windowBounds.has_value()) {
        oss << ",\n  \"windowBounds\": " << serializeRect(*st.windowBounds);
    }
    oss << "\n}\n";
    writeFileAtomic(statusPath_, oss.str());
}

void StateStore::writePidFile() {
    std::string text = std::to_string(GetCurrentProcessId()) + "\n";
    writeFileAtomic(pidPath_, text);
}

void StateStore::removePidFileIfOwned() {
    auto raw = readFileUtf8(pidPath_);
    if (!raw.has_value()) return;
    try {
        uint32_t saved = static_cast<uint32_t>(std::stoul(*raw));
        if (saved == GetCurrentProcessId()) {
            DeleteFileW(pidPath_.c_str());
        }
    } catch (...) {}
}

void StateStore::terminateExistingInstanceIfNeeded() {
    auto raw = readFileUtf8(pidPath_);
    if (!raw.has_value()) return;
    uint32_t existing = 0;
    try {
        existing = static_cast<uint32_t>(std::stoul(*raw));
    } catch (...) {
        return;
    }
    if (existing <= 4 || existing == GetCurrentProcessId()) return;

    HANDLE hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE, FALSE, existing);
    if (!hProc) return;

    wchar_t imgBuf[MAX_PATH * 2]{};
    DWORD len = MAX_PATH * 2;
    bool sameBinary = false;
    if (QueryFullProcessImageNameW(hProc, 0, imgBuf, &len)) {
        std::string lower = toLowerAscii(wideToUtf8(std::wstring(imgBuf, len)));
        if (lower.find("agy-ambient-overlay") != std::string::npos) {
            sameBinary = true;
        }
    }
    if (sameBinary) {
        TerminateProcess(hProc, 0);
        WaitForSingleObject(hProc, 500);
    }
    CloseHandle(hProc);
}

bool StateStore::pollConfigChange(AmbientConfig& outConfig) {
    uint64_t mtime = getFileMTime(configPath_);
    if (mtime != 0 && mtime != lastConfigWriteTime_) {
        outConfig = readConfig();
        return true;
    }
    return false;
}

std::optional<OverlayCommandPayload> StateStore::pollCommand() {
    auto raw = readFileUtf8(commandPath_);
    if (!raw.has_value()) return std::nullopt;
    DeleteFileW(commandPath_.c_str());

    JsonValue root;
    JsonParser parser(*raw);
    if (!parser.parse(root) || root.type != JsonValue::Type::Object) return std::nullopt;

    OverlayCommandPayload cmd;
    cmd.id = readStr(root.get("id"), "");
    cmd.type = readStr(root.get("type"), "");
    if (cmd.type.empty()) return std::nullopt;
    if (!cmd.id.empty() && cmd.id == lastCommandId_) return std::nullopt;
    lastCommandId_ = cmd.id;
    return cmd;
}

} // namespace agy
