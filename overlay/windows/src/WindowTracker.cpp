#include "WindowTracker.hpp"

#include <dwmapi.h>
#include <tlhelp32.h>

namespace agy {

namespace {

bool queryExeBaseNameLower(uint32_t pid, std::string& outName) {
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!h) return false;
    wchar_t buf[MAX_PATH * 2]{};
    DWORD len = MAX_PATH * 2;
    BOOL ok = QueryFullProcessImageNameW(h, 0, buf, &len);
    CloseHandle(h);
    if (!ok || len == 0) return false;
    std::wstring full(buf, len);
    size_t sep = full.find_last_of(L"\\/");
    std::wstring base = (sep == std::wstring::npos) ? full : full.substr(sep + 1);
    outName = toLowerAscii(wideToUtf8(base));
    return true;
}

bool getVisualWindowRect(HWND hwnd, RECT& outRect) {
    HRESULT hr = DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &outRect, sizeof(outRect));
    if (SUCCEEDED(hr) && (outRect.right - outRect.left) > 0 && (outRect.bottom - outRect.top) > 0) {
        return true;
    }
    return GetWindowRect(hwnd, &outRect) != FALSE;
}

bool isPlausibleMainWindow(HWND hwnd, HWND selfOverlayHwnd) {
    if (!hwnd || hwnd == selfOverlayHwnd) return false;
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return false;

    LONG_PTR exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if ((exStyle & WS_EX_TOOLWINDOW) != 0) return false;
    if (GetWindow(hwnd, GW_OWNER) != nullptr) return false;

    RECT r{};
    if (!getVisualWindowRect(hwnd, r)) return false;
    int w = r.right - r.left;
    int h = r.bottom - r.top;
    return w >= 320 && h >= 220;
}

uint32_t findAnyAntigravityPid() {
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 0;
    PROCESSENTRY32W pe{};
    pe.dwSize = sizeof(pe);
    uint32_t found = 0;
    if (Process32FirstW(snap, &pe)) {
        do {
            std::string name = toLowerAscii(wideToUtf8(pe.szExeFile));
            if (name == "antigravity.exe") {
                found = pe.th32ProcessID;
                break;
            }
        } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
    return found;
}

} // namespace

bool AntigravityWindowTracker::isAntigravityProcess(uint32_t pid) {
    if (pid <= 4) return false;
    std::string base;
    if (!queryExeBaseNameLower(pid, base)) return false;
    return base == "antigravity.exe";
}

TrackedWindowState AntigravityWindowTracker::currentSnapshot(HWND selfOverlayHwnd) const {
    TrackedWindowState st;

    HWND fg = GetForegroundWindow();
    if (fg && fg != selfOverlayHwnd) {
        DWORD fgPid = 0;
        GetWindowThreadProcessId(fg, &fgPid);
        if (isAntigravityProcess(fgPid)) {
            st.antigravityRunning = true;
            st.antigravityPID = fgPid;
            if (isPlausibleMainWindow(fg, selfOverlayHwnd)) {
                RECT r{};
                if (getVisualWindowRect(fg, r)) {
                    st.antigravityFrontmost = true;
                    st.targetHwnd = fg;
                    st.targetRect = r;
                    st.hasTargetFrame = true;
                    UINT d = GetDpiForWindow(fg);
                    st.dpi = (d >= 72 && d <= 480) ? d : 96;
                    return st;
                }
            }
            return st;
        }
    }

    uint32_t bgPid = findAnyAntigravityPid();
    if (bgPid != 0) {
        st.antigravityRunning = true;
        st.antigravityPID = bgPid;
    }
    return st;
}

bool AntigravityWindowTracker::isWindowDarkMode() {
    DWORD val = 0;
    DWORD cb = sizeof(val);
    LONG rc = RegGetValueW(
        HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme",
        RRF_RT_REG_DWORD,
        nullptr,
        &val,
        &cb
    );
    if (rc == ERROR_SUCCESS) {
        return val == 0;
    }
    return true;
}

bool AntigravityWindowTracker::isSystemReduceMotionEnabled() {
    BOOL clientAreaAnim = TRUE;
    if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &clientAreaAnim, 0)) {
        return clientAreaAnim == FALSE;
    }
    return false;
}

} // namespace agy
