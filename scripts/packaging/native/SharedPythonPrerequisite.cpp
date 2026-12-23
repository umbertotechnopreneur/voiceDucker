/* VBWR B
 * VibeKit | Umberto Giacobbi | SPDX-License-Identifier: MIT
 * Read PEP 514 PythonCore registrations and validate PE architecture/version.
 * VBWR E */
#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winver.h>
#include <algorithm>
#include <cstdint>
#include <cwctype>
#include <string>
#include <vector>
#include "SharedPythonPrerequisite.h"

namespace {
enum class Candidate { Unrelated, Compatible, Conflict, Unknown };

std::wstring Lower(std::wstring value) {
    std::transform(value.begin(), value.end(), value.begin(), [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
    return value;
}

bool ReadString(HKEY key, const wchar_t* name, std::wstring& result) {
    DWORD type{}, size{};
    LONG status = RegQueryValueExW(key, name, nullptr, &type, nullptr, &size);
    if (status != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ) || size < sizeof(wchar_t) || size > 65536) return false;
    std::vector<wchar_t> value(size / sizeof(wchar_t) + 1, L'\0');
    status = RegQueryValueExW(key, name, nullptr, &type, reinterpret_cast<BYTE*>(value.data()), &size);
    if (status != ERROR_SUCCESS) return false;
    if (type == REG_EXPAND_SZ) {
        DWORD needed = ExpandEnvironmentStringsW(value.data(), nullptr, 0);
        if (!needed || needed > 32768) return false;
        std::vector<wchar_t> expanded(needed);
        if (!ExpandEnvironmentStringsW(value.data(), expanded.data(), needed)) return false;
        result = expanded.data();
    } else result = value.data();
    return !result.empty();
}

Candidate Inspect(const std::wstring& path, WORD expected) {
    if (path.empty() || (path.size() < 3) || (path[1] != L':' && path.rfind(L"\\\\",0) != 0)) return Candidate::Unknown;
    const auto normalized = Lower(path);
    if (normalized.find(L"\\windowsapps\\") != std::wstring::npos) return Candidate::Unknown;
    const DWORD attributes = GetFileAttributesW(path.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) return Candidate::Unknown;
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return Candidate::Unknown;
    IMAGE_DOS_HEADER dos{}; DWORD read{};
    bool valid = ReadFile(file, &dos, sizeof(dos), &read, nullptr) && read == sizeof(dos) && dos.e_magic == IMAGE_DOS_SIGNATURE && dos.e_lfanew >= static_cast<LONG>(sizeof(dos));
    DWORD signature{}; IMAGE_FILE_HEADER coff{};
    if (valid) {
        LARGE_INTEGER offset{}; offset.QuadPart = dos.e_lfanew;
        valid = SetFilePointerEx(file, offset, nullptr, FILE_BEGIN) && ReadFile(file, &signature, sizeof(signature), &read, nullptr) &&
            read == sizeof(signature) && signature == IMAGE_NT_SIGNATURE && ReadFile(file, &coff, sizeof(coff), &read, nullptr) && read == sizeof(coff);
    }
    CloseHandle(file);
    if (!valid) return Candidate::Unknown;
    if (coff.Machine != expected) return Candidate::Unrelated;
    DWORD ignored{};
    const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
    if (!size) return Candidate::Unknown;
    std::vector<BYTE> data(size);
    if (!GetFileVersionInfoW(path.c_str(), 0, size, data.data())) return Candidate::Unknown;
    VS_FIXEDFILEINFO* info{}; UINT infoSize{};
    if (!VerQueryValueW(data.data(), L"\\", reinterpret_cast<void**>(&info), &infoSize) || !info || infoSize < sizeof(*info) || info->dwSignature != 0xFEEF04BD) return Candidate::Unknown;
    const WORD major = HIWORD(info->dwFileVersionMS), minor = LOWORD(info->dwFileVersionMS), patch = HIWORD(info->dwFileVersionLS);
    return major == 3 && minor == 14 && patch >= 10 ? Candidate::Compatible : Candidate::Conflict;
}
}

namespace vibeware {
SharedPythonResult DetectSharedPython(const wchar_t* overrideEnvironmentName, const wchar_t* architecture) {
    const WORD expected = _wcsicmp(architecture, L"arm64") == 0 ? IMAGE_FILE_MACHINE_ARM64 :
        _wcsicmp(architecture, L"x64") == 0 ? IMAGE_FILE_MACHINE_AMD64 : 0;
    if (!expected) return {SharedPythonState::Unknown, {}};
    if (overrideEnvironmentName && *overrideEnvironmentName) {
        const DWORD needed = GetEnvironmentVariableW(overrideEnvironmentName, nullptr, 0);
        if (needed) {
            if (needed > 32768) return {SharedPythonState::Unknown, {}};
            std::vector<wchar_t> value(needed);
            if (!GetEnvironmentVariableW(overrideEnvironmentName, value.data(), needed)) return {SharedPythonState::Unknown, {}};
            const Candidate state = Inspect(value.data(), expected);
            return {state == Candidate::Compatible ? SharedPythonState::Compatible : SharedPythonState::Conflict,
                state == Candidate::Compatible ? std::wstring(value.data()) : std::wstring()};
        }
    }
    bool conflict = false, unknown = false;
    for (HKEY hive : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
        for (REGSAM view : {KEY_WOW64_64KEY, KEY_WOW64_32KEY}) {
            HKEY core{};
            const LONG opened = RegOpenKeyExW(hive, L"Software\\Python\\PythonCore", 0, KEY_READ | view, &core);
            if (opened == ERROR_FILE_NOT_FOUND || opened == ERROR_PATH_NOT_FOUND) continue;
            if (opened != ERROR_SUCCESS) { unknown = true; continue; }
            for (DWORD index = 0;; ++index) {
                wchar_t tag[256]{}; DWORD length = 256;
                const LONG next = RegEnumKeyExW(core, index, tag, &length, nullptr, nullptr, nullptr, nullptr);
                if (next == ERROR_NO_MORE_ITEMS) break;
                if (next != ERROR_SUCCESS) { unknown = true; break; }
                const std::wstring name(tag, length);
                if (name != L"3.14" && name.rfind(L"3.14-", 0) != 0) continue;
                HKEY registration{};
                if (RegOpenKeyExW(core, (name + L"\\InstallPath").c_str(), 0, KEY_READ | view, &registration) != ERROR_SUCCESS) { unknown = true; continue; }
                std::wstring candidate;
                if (!ReadString(registration, L"ExecutablePath", candidate) && ReadString(registration, nullptr, candidate)) {
                    if (!candidate.empty() && candidate.back() != L'\\') candidate += L'\\';
                    candidate += L"python.exe";
                }
                RegCloseKey(registration);
                if (candidate.empty()) { unknown = true; continue; }
                const Candidate state = Inspect(candidate, expected);
                if (state == Candidate::Compatible) { RegCloseKey(core); return {SharedPythonState::Compatible, candidate}; }
                if (state == Candidate::Conflict) conflict = true;
                if (state == Candidate::Unknown) unknown = true;
            }
            RegCloseKey(core);
        }
    }
    return {conflict ? SharedPythonState::Conflict : unknown ? SharedPythonState::Unknown : SharedPythonState::Missing, {}};
}
}
