#pragma once

#include "Platform.hpp"
#include <shellapi.h>
#include <string>

namespace win::updates {
inline constexpr UINT_PTR timer = 2;
std::wstring menuLabel();
void cancel();
void checkOrCancel(HWND owner, const NOTIFYICONDATAW& tray);
// Called only when no screenshot, menu or dialog is open.
void poll(HWND owner);
} // namespace win::updates
