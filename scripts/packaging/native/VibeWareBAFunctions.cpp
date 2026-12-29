// Copyright (c) 2026 Umberto Giacobbi. SPDX-License-Identifier: MIT
// Shared installer callbacks for per-user VibeWare applications.
#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shlobj.h>
#include <userenv.h>
#include <atomic>
#include <string>
#include <new>
#include <vector>
#include "dutil.h"
#include "dictutil.h"
#include "BootstrapperApplicationBase.h"
#include "BAFunctions.h"
#include "IBAFunctions.h"
#include "balutil.h"
#include "BalBaseBAFunctions.h"
#include "BalBaseBAFunctionsProc.h"
#include "SharedWindowsAppRuntime.h"
#include "SharedPythonRuntime.h"
#include "VibeWareProductConfig.h"

#ifndef VIBEWARE_HAS_WINAPP
#error VIBEWARE_HAS_WINAPP is required
#endif
#ifndef VIBEWARE_HAS_PYTHON
#error VIBEWARE_HAS_PYTHON is required
#endif
#ifndef VIBEWARE_EXECUTABLE
#error VIBEWARE_EXECUTABLE is required
#endif

namespace {
HMODULE moduleHandle = nullptr;
bool useDarkAppearance = false;
bool useHighContrastAppearance = false;
using namespace vibeware::prerequisites;

// WiX extracts its theme beside this DLL before the bootstrapper window opens.
// Select a private copy for this launch according to Windows accessibility settings.
HRESULT SelectSystemAppearance(HMODULE module) {
    HIGHCONTRASTW settings{};
    settings.cbSize = sizeof(settings);
    const bool highContrast = SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(settings), &settings, 0) &&
        (settings.dwFlags & HCF_HIGHCONTRASTON) != 0;
    useHighContrastAppearance = highContrast;
    DWORD isLight = 1;
    DWORD dataSize = sizeof(isLight);
    if (!highContrast) {
        RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &isLight, &dataSize);
    }
    useDarkAppearance = !highContrast && isLight == 0;
    if (!highContrast && isLight != 0) return S_OK;

    wchar_t filename[32768]{};
    DWORD length = GetModuleFileNameW(module, filename, ARRAYSIZE(filename));
    if (!length || length >= ARRAYSIZE(filename)) return HRESULT_FROM_WIN32(GetLastError());
    std::wstring folder(filename, length);
    const size_t separator = folder.find_last_of(L"\\/");
    if (separator == std::wstring::npos) return E_FAIL;
    folder.resize(separator + 1);
    const std::wstring source = folder + (highContrast ? L"thm.contrast.xml" : L"thm.dark.xml");
    const std::wstring target = folder + L"thm.xml";
    const std::wstring staging = folder + L"thm.system.xml";
    if (!CopyFileW(source.c_str(), staging.c_str(), TRUE)) return HRESULT_FROM_WIN32(GetLastError());
    if (!MoveFileExW(staging.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING)) {
        const HRESULT error = HRESULT_FROM_WIN32(GetLastError());
        DeleteFileW(staging.c_str());
        return error;
    }
    return S_OK;
}

RuntimeRequirement Requirement() {
    RuntimeRequirement result{};
#if VIBEWARE_HAS_WINAPP
    result.minimumRuntime = {VIBEWARE_RUNTIME_MAJOR, VIBEWARE_RUNTIME_MINOR, VIBEWARE_RUNTIME_BUILD, VIBEWARE_RUNTIME_REVISION};
    result.minimumSingleton = {VIBEWARE_SINGLETON_MAJOR, VIBEWARE_SINGLETON_MINOR, VIBEWARE_SINGLETON_BUILD, VIBEWARE_SINGLETON_REVISION};
    result.frameworkFamily = VIBEWARE_FRAMEWORK_FAMILY;
    result.mainFamily = VIBEWARE_MAIN_FAMILY;
    result.singletonFamily = VIBEWARE_SINGLETON_FAMILY;
    result.ddlmFamily = VIBEWARE_DDLM_FAMILY;
#endif
    return result;
}

PythonRequirement PythonRequirementForProduct() {
#if defined(_M_ARM64)
    constexpr unsigned short machine = IMAGE_FILE_MACHINE_ARM64;
#else
    constexpr unsigned short machine = IMAGE_FILE_MACHINE_AMD64;
#endif
#if VIBEWARE_HAS_PYTHON
    return {VIBEWARE_PYTHON_MAJOR, VIBEWARE_PYTHON_MINOR, VIBEWARE_PYTHON_PATCH, machine};
#else
    return {0, 0, 0, machine};
#endif
}

class VibeWareBAFunctions final : public CBalBaseBAFunctions {
public:
    explicit VibeWareBAFunctions(HMODULE module) : CBalBaseBAFunctions(module) {}
    STDMETHODIMP OnCreate(IBootstrapperEngine* engine, BOOTSTRAPPER_COMMAND* command) override {
        const HRESULT result = CBalBaseBAFunctions::OnCreate(engine, command);
        if (FAILED(result)) return result;
        if (command) display_ = command->display;
        if (display_ == BOOTSTRAPPER_DISPLAY_FULL) {
            const HRESULT appearance = SelectSystemAppearance(moduleHandle);
            if (FAILED(appearance)) return appearance;
        }
        message_ = RegisterWindowMessageW(L"VibeWare.Setup.PrerequisitesUpdated.7D593B45");
        return message_ ? S_OK : HRESULT_FROM_WIN32(GetLastError());
    }
    STDMETHODIMP OnDetectBegin(BOOL, BOOTSTRAPPER_REGISTRATION_TYPE, DWORD, BOOL*) override {
        const HRESULT result = RefreshPrerequisites();
        const HWND window = themeWindow_.load();
        if (SUCCEEDED(result) && window) PostMessageW(window, message_, 0, 0);
        return result;
    }
    STDMETHODIMP OnThemeLoaded(HWND window) override {
        const HRESULT result = CBalBaseBAFunctions::OnThemeLoaded(window);
        if (FAILED(result)) return result;
        themeWindow_.store(window);
        if (!useHighContrastAppearance) {
            const BOOL enabled = useDarkAppearance ? TRUE : FALSE;
            const COLORREF caption = useDarkAppearance ? RGB(38, 34, 34) : RGB(245, 245, 245);
            const COLORREF title = useDarkAppearance ? RGB(245, 245, 245) : RGB(22, 22, 22);
            DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &enabled, sizeof(enabled));
            DwmSetWindowAttribute(window, DWMWA_CAPTION_COLOR, &caption, sizeof(caption));
            DwmSetWindowAttribute(window, DWMWA_TEXT_COLOR, &title, sizeof(title));
        }
        UpdateInstallButton();
        return S_OK;
    }
    STDMETHODIMP WndProc(HWND, UINT message, WPARAM, LPARAM parameter, BOOL* processed, LRESULT* result) override {
        if (message == message_) { UpdateInstallButton(); *processed = TRUE; *result = 0; }
        if (useDarkAppearance && message == WM_NOTIFY && parameter) {
            auto* header = reinterpret_cast<NMHDR*>(parameter);
            wchar_t windowClass[32]{};
            if (header->code == static_cast<UINT>(NM_CUSTOMDRAW) && GetClassNameW(header->hwndFrom, windowClass, ARRAYSIZE(windowClass)) &&
                wcscmp(windowClass, L"SysLink") == 0) {
                auto* drawing = reinterpret_cast<NMCUSTOMDRAW*>(parameter);
                if (drawing->dwDrawStage == CDDS_PREPAINT) {
                    *processed = TRUE;
                    *result = CDRF_NOTIFYITEMDRAW;
                } else if (drawing->dwDrawStage == CDDS_ITEMPREPAINT) {
                    SetTextColor(drawing->hdc, RGB(151, 205, 255));
                    SetBkMode(drawing->hdc, TRANSPARENT);
                    *processed = TRUE;
                    *result = CDRF_NEWFONT;
                }
            }
        }
        return S_OK;
    }
    STDMETHODIMP OnThemeControlLoading(LPCWSTR name, BOOL* processed, WORD* id, DWORD*) override {
        if (name && wcscmp(name, L"VibeWareFinishButton") == 0) { *processed = TRUE; *id = 0x4001; }
        return S_OK;
    }
    STDMETHODIMP OnThemeControlLoaded(LPCWSTR name, WORD, HWND window, BOOL*) override {
        if (!name) return S_OK;
        if (wcscmp(name, L"VibeWareStartCheckbox") == 0) { start_ = window; SendMessageW(window, BM_SETCHECK, BST_CHECKED, 0); }
        else if (wcscmp(name, L"VibeWareLoadingProgress") == 0) {
            const LONG_PTR style = GetWindowLongPtrW(window, GWL_STYLE);
            SetWindowLongPtrW(window, GWL_STYLE, style | PBS_MARQUEE);
            SendMessageW(window, PBM_SETMARQUEE, TRUE, 35);
        }
        else if (wcscmp(name, L"InstallButton") == 0) {
            install_ = window;
            if (!SetWindowSubclass(window, InstallButtonSubclass, 1, reinterpret_cast<DWORD_PTR>(this))) return E_FAIL;
        }
        else if (wcscmp(name, L"RepairButton") == 0) {
            repair_ = window;
            if (!SetWindowSubclass(window, InstallButtonSubclass, 2, reinterpret_cast<DWORD_PTR>(this))) return E_FAIL;
        }
        else if (wcscmp(name, L"UninstallButton") == 0) {
            if (!SetWindowSubclass(window, InstallButtonSubclass, 3, reinterpret_cast<DWORD_PTR>(this))) return E_FAIL;
        }
        else if (useDarkAppearance && (wcscmp(name, L"InstallCancelButton") == 0 ||
                 wcscmp(name, L"ModifyCancelButton") == 0 || wcscmp(name, L"ProgressCancelButton") == 0 ||
                 wcscmp(name, L"SuccessCloseButton") == 0 || wcscmp(name, L"FailureCloseButton") == 0 ||
                 wcscmp(name, L"OptionsCancelButton") == 0 || wcscmp(name, L"HelpCloseButton") == 0)) {
            if (!SetWindowSubclass(window, InstallButtonSubclass, 4, reinterpret_cast<DWORD_PTR>(this))) return E_FAIL;
        }
        UpdateInstallButton();
        return S_OK;
    }
    STDMETHODIMP OnPlanBegin(DWORD, BOOL* cancel) override {
        approved_ = false;
        runtimeConsent_ = false;
        pythonConsent_ = false;
        if (FAILED(RefreshPrerequisites())) { *cancel = TRUE; return S_OK; }
        BOOL dotnetPresent = FALSE;
        LONGLONG dotnetConsent = 0, runtimeConsent = 0, pythonConsent = 0;
        const bool interactive = display_ == BOOTSTRAPPER_DISPLAY_FULL;
        if (FAILED(m_pEngine->EvaluateCondition(L"RuntimeVersion", &dotnetPresent)) ||
            (interactive && (FAILED(m_pEngine->GetVariableNumeric(L"VibeWareDotNetConsent", &dotnetConsent)) ||
                             FAILED(m_pEngine->GetVariableNumeric(L"VibeWareWinAppConsent", &runtimeConsent)) ||
                             FAILED(m_pEngine->GetVariableNumeric(L"VibeWarePythonConsent", &pythonConsent))))) {
            *cancel = TRUE; return S_OK;
        }
        runtimeConsent_ = state_ == RuntimeState::Missing && interactive && runtimeConsent != 0;
        pythonConsent_ = pythonState_ == PythonState::Missing && interactive && pythonConsent != 0;
        approved_ = (dotnetPresent || (interactive && dotnetConsent != 0)) &&
            (state_ == RuntimeState::Compatible || runtimeConsent_) &&
            (pythonState_ == PythonState::Compatible || pythonConsent_);
        return S_OK;
    }
    STDMETHODIMP OnPlanPackageBegin(LPCWSTR id, BOOTSTRAPPER_PACKAGE_STATE packageState, BOOL, BOOTSTRAPPER_PACKAGE_CONDITION_RESULT,
        BOOTSTRAPPER_PACKAGE_CONDITION_RESULT, BOOTSTRAPPER_REQUEST_STATE, BOOTSTRAPPER_CACHE_TYPE,
        BOOTSTRAPPER_REQUEST_STATE* request, BOOTSTRAPPER_CACHE_TYPE*, BOOL* cancel) override {
        LONGLONG action = 0;
        if (!id || FAILED(m_pEngine->GetVariableNumeric(L"WixBundleAction", &action))) { *cancel = TRUE; return S_OK; }
        action_ = static_cast<BOOTSTRAPPER_ACTION>(action);
        const bool requiresPrerequisites = action_ == BOOTSTRAPPER_ACTION_INSTALL ||
            action_ == BOOTSTRAPPER_ACTION_MODIFY || action_ == BOOTSTRAPPER_ACTION_REPAIR;
        if (requiresPrerequisites && !approved_) {
            *request = BOOTSTRAPPER_REQUEST_STATE_NONE; *cancel = TRUE; return S_OK;
        }
        // Skip the machine cache as well as execution for a compatible shared runtime.
        if (requiresPrerequisites && packageState == BOOTSTRAPPER_PACKAGE_STATE_PRESENT && wcscmp(id, L"DotNetRuntime") == 0) {
            *request = BOOTSTRAPPER_REQUEST_STATE_NONE;
            return S_OK;
        }
        if (wcscmp(id, L"SharedWindowsAppRuntime") == 0)
            *request = runtimeConsent_ && (action_ == BOOTSTRAPPER_ACTION_INSTALL || action_ == BOOTSTRAPPER_ACTION_MODIFY || action_ == BOOTSTRAPPER_ACTION_REPAIR) ? BOOTSTRAPPER_REQUEST_STATE_PRESENT : BOOTSTRAPPER_REQUEST_STATE_NONE;
        if (wcscmp(id, L"SharedPython") == 0)
            *request = pythonConsent_ && (action_ == BOOTSTRAPPER_ACTION_INSTALL || action_ == BOOTSTRAPPER_ACTION_MODIFY || action_ == BOOTSTRAPPER_ACTION_REPAIR) ? BOOTSTRAPPER_REQUEST_STATE_PRESENT : BOOTSTRAPPER_REQUEST_STATE_NONE;
        return S_OK;
    }
    STDMETHODIMP OnThemeControlWmCommand(WPARAM command, LPCWSTR name, WORD, HWND window, BOOL* processed, LRESULT* result) override {
        if (name && HIWORD(command) == BN_CLICKED) {
            const wchar_t* variable = nullptr;
            if (wcscmp(name, L"VibeWareDotNetConsent") == 0 || wcscmp(name, L"VibeWareModifyDotNetConsent") == 0) variable = L"VibeWareDotNetConsent";
            else if (wcscmp(name, L"VibeWareWinAppConsent") == 0 || wcscmp(name, L"VibeWareModifyWinAppConsent") == 0) variable = L"VibeWareWinAppConsent";
            else if (wcscmp(name, L"VibeWarePythonConsent") == 0 || wcscmp(name, L"VibeWareModifyPythonConsent") == 0) variable = L"VibeWarePythonConsent";
            if (variable) {
                const HRESULT status = m_pEngine->SetVariableNumeric(variable, SendMessageW(window, BM_GETCHECK, 0, 0) == BST_CHECKED ? 1 : 0);
                UpdateInstallButton(); return status;
            }
        }
        if (!name || wcscmp(name, L"VibeWareFinishButton") != 0 || HIWORD(command) != BN_CLICKED) return S_OK;
        *processed = TRUE; *result = 0;
        const HWND owner = GetAncestor(window, GA_ROOT);
        if ((action_ == BOOTSTRAPPER_ACTION_INSTALL || action_ == BOOTSTRAPPER_ACTION_REPAIR || action_ == BOOTSTRAPPER_ACTION_MODIFY) &&
            start_ && SendMessageW(start_, BM_GETCHECK, 0, 0) == BST_CHECKED && !LaunchApplication()) {
            const bool italian = PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_ITALIAN;
            MessageBoxW(owner, italian ? L"Installazione completata. Apri il programma dal menu Start." : L"Installation completed. Open the program from the Start menu.", L"VibeWare", MB_OK | MB_ICONWARNING);
        }
        PostMessageW(owner, WM_CLOSE, 0, 0);
        return S_OK;
    }
private:
    HRESULT RefreshPrerequisites() {
        LONGLONG requireRuntime = 0, requirePython = 0;
        if (FAILED(m_pEngine->GetVariableNumeric(L"VibeWareRequireWinApp", &requireRuntime)) ||
            FAILED(m_pEngine->GetVariableNumeric(L"VibeWareRequirePython", &requirePython)) ||
            requireRuntime != VIBEWARE_HAS_WINAPP || requirePython != VIBEWARE_HAS_PYTHON) return E_INVALIDARG;
        state_ = requireRuntime ? DetectWindowsAppRuntime(Requirement()) : RuntimeState::Compatible;
        pythonState_ = requirePython ? DetectSharedPython(PythonRequirementForProduct()) : PythonState::Compatible;
        HRESULT result = m_pEngine->SetVariableNumeric(L"VibeWareWinAppState", static_cast<LONGLONG>(state_));
        if (SUCCEEDED(result)) result = m_pEngine->SetVariableNumeric(L"VibeWarePythonState", static_cast<LONGLONG>(pythonState_));
        return result;
    }
    static void PaintActionButton(HWND window, HDC dc, UINT_PTR id) {
        RECT bounds{};
        GetClientRect(window, &bounds);
        const bool enabled = IsWindowEnabled(window) != FALSE;
        const COLORREF surface = useDarkAppearance ? RGB(34, 34, 38) : GetSysColor(COLOR_WINDOW);
        const COLORREF outline = useDarkAppearance ? RGB(132, 132, 140) : RGB(150, 150, 155);
        COLORREF fill = surface;
        COLORREF ink = useDarkAppearance ? RGB(247, 247, 247) : GetSysColor(COLOR_WINDOWTEXT);
        if (id == 1 && enabled) {
            fill = useDarkAppearance ? RGB(255, 186, 136) : RGB(164, 62, 4);
            ink = useDarkAppearance ? RGB(35, 23, 18) : RGB(255, 255, 255);
        } else if (!enabled) {
            ink = useDarkAppearance ? RGB(166, 166, 174) : GetSysColor(COLOR_GRAYTEXT);
        }
        const int dpi = static_cast<int>(GetDpiForWindow(window));
        const int rounding = MulDiv(9, dpi, 96);
        HBRUSH surfaceBrush = CreateSolidBrush(surface);
        FillRect(dc, &bounds, surfaceBrush);
        DeleteObject(surfaceBrush);
        HBRUSH brush = CreateSolidBrush(fill);
        HPEN pen = CreatePen(PS_SOLID, 1, id == 1 && enabled ? fill : outline);
        const HGDIOBJ oldBrush = SelectObject(dc, brush);
        const HGDIOBJ oldPen = SelectObject(dc, pen);
        RoundRect(dc, bounds.left, bounds.top, bounds.right, bounds.bottom, rounding, rounding);
        SelectObject(dc, oldBrush);
        SelectObject(dc, oldPen);
        DeleteObject(brush);
        DeleteObject(pen);
        wchar_t caption[512]{};
        GetWindowTextW(window, caption, ARRAYSIZE(caption));
        std::wstring text(caption);
        const size_t ampersand = text.find(L'&');
        if (ampersand != std::wstring::npos) text.erase(ampersand, 1);
        SetTextColor(dc, ink);
        SetBkMode(dc, TRANSPARENT);
        HFONT font = reinterpret_cast<HFONT>(SendMessageW(window, WM_GETFONT, 0, 0));
        HGDIOBJ previousFont = font ? SelectObject(dc, font) : nullptr;
        if (id == 1 || id == 4) {
            DrawTextW(dc, text.c_str(), -1, &bounds, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
        } else {
            const int padding = MulDiv(14, dpi, 96);
            const int iconWidth = MulDiv(32, dpi, 96);
            RECT iconBounds{bounds.left + padding, bounds.top, bounds.left + padding + iconWidth, bounds.bottom};
            HFONT icon = CreateFontW(-MulDiv(22, dpi, 96), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH, L"Segoe MDL2 Assets");
            if (icon) {
                HGDIOBJ prior = SelectObject(dc, icon);
                DrawTextW(dc, id == 2 ? L"\uE90F" : L"\uE74D", -1, &iconBounds, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
                SelectObject(dc, prior);
                DeleteObject(icon);
            }
            RECT textBounds{iconBounds.right + padding / 2, bounds.top + padding / 2, bounds.right - padding, bounds.bottom - padding / 2};
            const size_t separator = text.find(L'|');
            if (separator != std::wstring::npos) text[separator] = L'\n';
            DrawTextW(dc, text.c_str(), -1, &textBounds, DT_LEFT | DT_VCENTER | DT_WORDBREAK | DT_NOPREFIX);
        }
        if (previousFont) SelectObject(dc, previousFont);
        if (GetFocus() == window) {
            RECT focus = bounds;
            InflateRect(&focus, -MulDiv(4, dpi, 96), -MulDiv(4, dpi, 96));
            DrawFocusRect(dc, &focus);
        }
    }
    static LRESULT CALLBACK InstallButtonSubclass(HWND window, UINT message, WPARAM wParam, LPARAM lParam, UINT_PTR id, DWORD_PTR reference) {
        auto* self = reinterpret_cast<VibeWareBAFunctions*>(reference);
        if (!useHighContrastAppearance && message == WM_PAINT) {
            PAINTSTRUCT paint{};
            HDC dc = BeginPaint(window, &paint);
            if (dc) PaintActionButton(window, dc, id);
            EndPaint(window, &paint);
            return 0;
        }
        if (!useHighContrastAppearance && message == WM_PRINTCLIENT) {
            PaintActionButton(window, reinterpret_cast<HDC>(wParam), id);
            return 0;
        }
        const LRESULT result = DefSubclassProc(window, message, wParam, lParam);
        if (message == WM_SETFOCUS || message == WM_KILLFOCUS || message == WM_ENABLE || message == WM_SETTEXT) InvalidateRect(window, nullptr, TRUE);
        if ((message == WM_SHOWWINDOW || message == WM_ENABLE) && wParam && self) {
            const HWND parent = self->themeWindow_.load();
            if (parent) PostMessageW(parent, self->message_, 0, 0);
        }
        if (message == WM_NCDESTROY) RemoveWindowSubclass(window, InstallButtonSubclass, id);
        return result;
    }
    void UpdateInstallButton() const {
        if (!install_ && !repair_) return;
        LONGLONG state = 3, pythonState = 3, dotnetConsent = 0, runtimeConsent = 0, pythonConsent = 0;
        BOOL dotnetPresent = FALSE;
        if (FAILED(m_pEngine->GetVariableNumeric(L"VibeWareWinAppState", &state)) ||
            FAILED(m_pEngine->GetVariableNumeric(L"VibeWarePythonState", &pythonState)) ||
            FAILED(m_pEngine->GetVariableNumeric(L"VibeWareDotNetConsent", &dotnetConsent)) ||
            FAILED(m_pEngine->GetVariableNumeric(L"VibeWareWinAppConsent", &runtimeConsent)) ||
            FAILED(m_pEngine->GetVariableNumeric(L"VibeWarePythonConsent", &pythonConsent)) ||
            FAILED(m_pEngine->EvaluateCondition(L"RuntimeVersion", &dotnetPresent))) {
            if (install_) EnableWindow(install_, FALSE);
            if (repair_) EnableWindow(repair_, FALSE);
            return;
        }
        const bool runtimeAccepted = state == 1 || (state == 0 && runtimeConsent != 0);
        const bool pythonAccepted = pythonState == 1 || (pythonState == 0 && pythonConsent != 0);
        const bool dotnetAccepted = dotnetPresent || dotnetConsent != 0;
        const bool enabled = runtimeAccepted && pythonAccepted && dotnetAccepted;
        if (install_) EnableWindow(install_, enabled);
        if (repair_) EnableWindow(repair_, enabled);
    }
    bool LaunchApplication() {
#if VIBEWARE_HAS_WINAPP
        if (DetectWindowsAppRuntime(Requirement()) != RuntimeState::Compatible) return false;
#endif
#if VIBEWARE_HAS_PYTHON
        if (DetectSharedPython(PythonRequirementForProduct()) != PythonState::Compatible) return false;
#endif
        struct Handle { HANDLE value = nullptr; ~Handle() { if (value) CloseHandle(value); } } current, shellProcess, shellToken, primary;
        const HWND shell = GetShellWindow();
        DWORD shellPid = 0, shellSession = 0, currentSession = 0;
        if (!shell || !GetWindowThreadProcessId(shell, &shellPid) || !shellPid ||
            !ProcessIdToSessionId(shellPid, &shellSession) ||
            !ProcessIdToSessionId(GetCurrentProcessId(), &currentSession) || shellSession != currentSession) return false;
        shellProcess.value = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, shellPid);
        if (!shellProcess.value || !OpenProcessToken(shellProcess.value, TOKEN_QUERY | TOKEN_DUPLICATE, &shellToken.value) ||
            !OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &current.value)) return false;
        TOKEN_ELEVATION shellElevation{}, currentElevation{}; DWORD size = 0;
        if (!GetTokenInformation(shellToken.value, TokenElevation, &shellElevation, sizeof(shellElevation), &size) || shellElevation.TokenIsElevated ||
            !GetTokenInformation(current.value, TokenElevation, &currentElevation, sizeof(currentElevation), &size)) return false;
        auto userFor = [](HANDLE token, std::vector<BYTE>& buffer) {
            DWORD required = 0;
            GetTokenInformation(token, TokenUser, nullptr, 0, &required);
            if (!required) return false;
            buffer.resize(required);
            return GetTokenInformation(token, TokenUser, buffer.data(), required, &required) != FALSE;
        };
        std::vector<BYTE> shellUser, currentUser;
        if (!userFor(shellToken.value, shellUser) || !userFor(current.value, currentUser) ||
            !EqualSid(reinterpret_cast<TOKEN_USER*>(shellUser.data())->User.Sid,
                      reinterpret_cast<TOKEN_USER*>(currentUser.data())->User.Sid)) return false;
        if (!DuplicateTokenEx(shellToken.value, TOKEN_QUERY | TOKEN_DUPLICATE | TOKEN_ASSIGN_PRIMARY | TOKEN_ADJUST_DEFAULT | TOKEN_ADJUST_SESSIONID,
                              nullptr, SecurityImpersonation, TokenPrimary, &primary.value)) return false;
        PWSTR folder = nullptr;
        if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, primary.value, &folder))) return false;
        std::wstring executable(folder); CoTaskMemFree(folder);
        executable += L"\\" VIBEWARE_EXECUTABLE;
        const DWORD attributes = GetFileAttributesW(executable.c_str());
        if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return false;
        std::wstring command = L"\"" + executable + L"\"";
        STARTUPINFOW startup{ sizeof(startup) }; PROCESS_INFORMATION process{};
        LPVOID environment = nullptr;
        if (!CreateEnvironmentBlock(&environment, primary.value, FALSE)) return false;
        BOOL launched = FALSE;
        if (!currentElevation.TokenIsElevated) {
            launched = CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, FALSE,
                                      CREATE_UNICODE_ENVIRONMENT, environment, nullptr, &startup, &process);
        } else {
            launched = CreateProcessAsUserW(primary.value, executable.c_str(), command.data(), nullptr, nullptr, FALSE,
                                            CREATE_UNICODE_ENVIRONMENT, environment, nullptr, &startup, &process);
            if (!launched && GetLastError() == ERROR_PRIVILEGE_NOT_HELD) {
                command = L"\"" + executable + L"\"";
                launched = CreateProcessWithTokenW(primary.value, 0, executable.c_str(), command.data(),
                                                  CREATE_UNICODE_ENVIRONMENT, environment, nullptr, &startup, &process);
            }
        }
        DestroyEnvironmentBlock(environment);
        if (!launched) return false;
        CloseHandle(process.hThread); CloseHandle(process.hProcess); return true;
    }
    RuntimeState state_ = RuntimeState::Unknown;
    PythonState pythonState_ = PythonState::Unknown;
    BOOTSTRAPPER_ACTION action_ = BOOTSTRAPPER_ACTION_UNKNOWN;
    BOOTSTRAPPER_DISPLAY display_ = BOOTSTRAPPER_DISPLAY_UNKNOWN;
    bool approved_ = false, runtimeConsent_ = false, pythonConsent_ = false;
    HWND start_ = nullptr, install_ = nullptr, repair_ = nullptr;
    std::atomic<HWND> themeWindow_{nullptr};
    UINT message_ = 0;
};
}

extern "C" BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) { moduleHandle = instance; DisableThreadLibraryCalls(instance); }
    return TRUE;
}
extern "C" __declspec(dllexport) HRESULT WINAPI BAFunctionsCreate(const BA_FUNCTIONS_CREATE_ARGS* args, BA_FUNCTIONS_CREATE_RESULTS* results) {
    if (!args || !results || !args->pEngine) return E_INVALIDARG;
    BalInitialize(args->pEngine);
    auto* function = new (std::nothrow) VibeWareBAFunctions(moduleHandle);
    if (!function) return E_OUTOFMEMORY;
    const HRESULT result = function->OnCreate(args->pEngine, args->pCommand);
    if (FAILED(result)) { function->Release(); return result; }
    results->pfnBAFunctionsProc = BalBaseBAFunctionsProc;
    results->pvBAFunctionsProcContext = function;
    return S_OK;
}
extern "C" __declspec(dllexport) void WINAPI BAFunctionsDestroy(const BA_FUNCTIONS_DESTROY_ARGS*, BA_FUNCTIONS_DESTROY_RESULTS*) { BalUninitialize(); }
