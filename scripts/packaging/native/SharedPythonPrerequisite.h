/* VBWR B
 * VibeKit | Umberto Giacobbi | SPDX-License-Identifier: MIT
 * Read-only shared CPython detection for native bootstrapper applications.
 * VBWR E */
#pragma once
#include <string>

namespace vibeware {
enum class SharedPythonState { Missing, Compatible, Conflict, Unknown };
struct SharedPythonResult {
    SharedPythonState state;
    std::wstring executable;
};

// Supports a target architecture of x64 or arm64 and CPython 3.14.10+ within
// the 3.14 series. Never launches Python, installs software or mutates registry.
SharedPythonResult DetectSharedPython(const wchar_t* overrideEnvironmentName, const wchar_t* architecture);
}
