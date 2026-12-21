#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "window_placement.h"

namespace {

constexpr const wchar_t kWindowTitle[] = L"TUFApp";

// Marks the window of the copy that holds the mutex, since a debug build's
// window looks the same.
constexpr const wchar_t kMainWindowMark[] = L"TUFApp.Main";

// Brings the window of the copy that is already running to the front.
void ShowRunningWindow() {
  HWND window = nullptr;
  do {
    window = ::FindWindowExW(nullptr, window, Win32Window::kClassName,
                             kWindowTitle);
  } while (window != nullptr && !::GetPropW(window, kMainWindowMark));
  // Not visible yet: it is still starting and shows itself when it is ready.
  if (window == nullptr || !::IsWindowVisible(window)) {
    return;
  }
  if (::IsIconic(window)) {
    ::ShowWindow(window, SW_RESTORE);
  }
  ::SetForegroundWindow(window);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

#ifdef NDEBUG
  // Two copies would overwrite each other's library index. Debug builds may run
  // next to the installed app. Windows releases the mutex when the app ends.
  HANDLE running = ::CreateMutexW(nullptr, FALSE, L"Local\\TUFApp.Running");
  if (running != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ShowRunningWindow();
    return EXIT_SUCCESS;
  }
#endif

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  const WindowPlacement placement = LoadWindowPlacement({1280, 760});
  if (!window.Create(kWindowTitle, placement.frame, placement.maximized)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
#ifdef NDEBUG
  ::SetPropW(window.GetHandle(), kMainWindowMark, running);
#endif

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
