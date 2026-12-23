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
    const int32_t* percent = std::get_if<int32_t>(call.arguments());
    if (call.method_name() == "setFullScreen" && on != nullptr) {
      SetFullScreen(*on);
    } else if (call.method_name() == "setProgress" && percent != nullptr) {
      SetTaskbarProgress(*percent);
    } else if (call.method_name() == "getVersion") {
      result->Success(flutter::EncodableValue(FLUTTER_VERSION));
      return;
    } else if (call.method_name() == "getHandle") {
      result->Success(flutter::EncodableValue(
          static_cast<int64_t>(reinterpret_cast<intptr_t>(GetHandle()))));
      return;
    } else {
      result->NotImplemented();
      return;
    }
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
  // This object lives on until after COM has been shut down.
  taskbar_ = nullptr;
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

void FlutterWindow::SetTaskbarProgress(int percent) {
  taskbar_progress_ = percent;
  HWND window = GetHandle();
  if (window == nullptr || (percent < 0 && !taskbar_)) {
    return;
  }
  if (!taskbar_) {
    Microsoft::WRL::ComPtr<ITaskbarList3> taskbar;
    if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar))) ||
        FAILED(taskbar->HrInit())) {
      return;
    }
    taskbar_ = taskbar;
  }
  if (percent < 0) {
    taskbar_->SetProgressState(window, TBPF_NOPROGRESS);
  } else {
    taskbar_->SetProgressState(window, TBPF_NORMAL);
    taskbar_->SetProgressValue(window, percent, 100);
  }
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

  // The taskbar made a new button for the window, for example because Explorer
  // was restarted.
  static const UINT taskbar_button_created =
      RegisterWindowMessageW(L"TaskbarButtonCreated");
  if (message == taskbar_button_created && taskbar_progress_ >= 0) {
    taskbar_ = nullptr;
    SetTaskbarProgress(taskbar_progress_);
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
