#include "window_placement.h"

#include <flutter_windows.h>

#include <algorithm>
#include <climits>
#include <string>

namespace {

constexpr const wchar_t kSection[] = L"window";

// %APPDATA%\TUFApp, the folder that also holds settings.json (AppSettings).
// Empty if it is unknown.
std::wstring SettingsDirectory() {
  const DWORD length = GetEnvironmentVariableW(L"APPDATA", nullptr, 0);
  if (length == 0) {
    return std::wstring();
  }
  std::wstring path(length, L'\0');
  path.resize(GetEnvironmentVariableW(L"APPDATA", path.data(), length));
  return path.empty() ? path : path + L"\\TUFApp";
}

int ReadNumber(const std::wstring& file, const wchar_t* key, int fallback) {
  return static_cast<int>(
      GetPrivateProfileIntW(kSection, key, fallback, file.c_str()));
}

void WriteNumber(const std::wstring& file, const wchar_t* key, int value) {
  WritePrivateProfileStringW(kSection, key, std::to_wstring(value).c_str(),
                             file.c_str());
}

MONITORINFO InfoOf(HMONITOR monitor) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(monitor, &info);
  return info;
}

}  // namespace

WindowPlacement LoadWindowPlacement(SIZE default_size) {
  const std::wstring directory = SettingsDirectory();
  const std::wstring file = directory + L"\\window.ini";
  const int width = directory.empty() ? 0 : ReadNumber(file, L"width", 0);
  const int height = directory.empty() ? 0 : ReadNumber(file, L"height", 0);
  // Far larger than any desktop, so a damaged file can't overflow below.
  constexpr int kLimit = 100000;
  const bool saved =
      width > 0 && height > 0 && width < kLimit && height < kLimit;

  RECT frame{};
  HMONITOR monitor;
  if (saved) {
    frame.left = std::clamp(ReadNumber(file, L"x", 0), -kLimit, kLimit);
    frame.top = std::clamp(ReadNumber(file, L"y", 0), -kLimit, kLimit);
    frame.right = frame.left + width;
    frame.bottom = frame.top + height;
    monitor = MonitorFromRect(&frame, MONITOR_DEFAULTTONEAREST);
  } else {
    monitor = MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
  }

  const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(monitor));
  const RECT work = InfoOf(monitor).rcWork;
  const int work_width = work.right - work.left;
  const int work_height = work.bottom - work.top;

  // The saved size is in pixels of the saved DPI, which may have changed.
  const int saved_dpi =
      saved ? std::clamp(ReadNumber(file, L"dpi", dpi), 48, 960) : 96;
  const int wanted_width =
      MulDiv(saved ? width : default_size.cx, dpi, saved_dpi);
  const int wanted_height =
      MulDiv(saved ? height : default_size.cy, dpi, saved_dpi);

  // A window at the edge of the screen has invisible resize borders outside of
  // it, so only windows that stick out by more than that are moved.
  const int slack = saved ? MulDiv(12, dpi, 96) : 0;
  const int w = std::min(wanted_width, work_width + 2 * slack);
  const int h = std::min(wanted_height, work_height + slack);
  int x = work.left + (work_width - w) / 2;
  int y = work.top + (work_height - h) / 2;
  if (saved) {
    x = std::clamp(static_cast<int>(frame.left),
                   static_cast<int>(work.left) - slack,
                   static_cast<int>(work.right) + slack - w);
    y = std::clamp(static_cast<int>(frame.top), static_cast<int>(work.top),
                   static_cast<int>(work.bottom) + slack - h);
  }

  WindowPlacement placement{};
  placement.frame = {x, y, x + w, y + h};
  placement.maximized = saved && ReadNumber(file, L"maximized", 0) == 1;
  return placement;
}

void SaveWindowPlacement(HWND window) {
  const std::wstring directory = SettingsDirectory();
  WINDOWPLACEMENT state{};
  state.length = sizeof(state);
  if (directory.empty() || !GetWindowPlacement(window, &state)) {
    return;
  }

  RECT frame;
  const bool minimized = IsIconic(window);
  if (minimized || IsZoomed(window)) {
    // The size it returns to. This is relative to the work area, not the screen.
    frame = state.rcNormalPosition;
    const MONITORINFO info =
        InfoOf(MonitorFromRect(&frame, MONITOR_DEFAULTTONEAREST));
    OffsetRect(&frame, info.rcWork.left - info.rcMonitor.left,
               info.rcWork.top - info.rcMonitor.top);
  } else {
    GetWindowRect(window, &frame);
  }

  CreateDirectoryW(directory.c_str(), nullptr);
  const std::wstring file = directory + L"\\window.ini";
  WriteNumber(file, L"x", frame.left);
  WriteNumber(file, L"y", frame.top);
  WriteNumber(file, L"width", frame.right - frame.left);
  WriteNumber(file, L"height", frame.bottom - frame.top);
  WriteNumber(file, L"dpi", static_cast<int>(GetDpiForWindow(window)));
  WriteNumber(file, L"maximized",
              minimized ? (state.flags & WPF_RESTORETOMAXIMIZED) != 0
                        : IsZoomed(window) != 0);
}
