#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "window_placement.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "tufapp/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const bool* on = std::get_if<bool>(call.arguments());
    if (call.method_name() != "setFullScreen" || on == nullptr) {
      result->NotImplemented();
      return;
    }
    SetFullScreen(*on);
    result->Success();
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetFullScreen(bool full_screen) {
  HWND window = GetHandle();
  if (window == nullptr || full_screen == full_screen_) {
    return;
  }
  full_screen_ = full_screen;

  RECT frame;
  if (full_screen) {
    windowed_style_ = GetWindowLongPtr(window, GWL_STYLE);
    GetWindowRect(window, &windowed_frame_);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                   &monitor);
    frame = monitor.rcMonitor;
    SetWindowLongPtr(window, GWL_STYLE,
                     windowed_style_ & ~(WS_CAPTION | WS_THICKFRAME));
  } else {
    frame = windowed_frame_;
    // Only the borders come back: the window may have been minimized since.
    SetWindowLongPtr(window, GWL_STYLE,
                     GetWindowLongPtr(window, GWL_STYLE) |
                         (windowed_style_ & (WS_CAPTION | WS_THICKFRAME)));
  }
  SetWindowPos(window, nullptr, frame.left, frame.top, frame.right - frame.left,
               frame.bottom - frame.top,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // First of all, because Flutter handles closing by itself. When Windows shuts
  // down, the window is not closed but gets WM_ENDSESSION.
  if (message == WM_CLOSE || (message == WM_ENDSESSION && wparam)) {
    // Save where the window was before full screen.
    SetFullScreen(false);
    SaveWindowPlacement(hwnd);
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
