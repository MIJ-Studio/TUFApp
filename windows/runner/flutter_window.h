#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <shobjidl.h>
#include <wrl/client.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Covers the whole monitor without a title bar, or goes back to how the
  // window was before.
  void SetFullScreen(bool full_screen);

  // Fills the window's taskbar button up to |percent| (0-100). Anything below
  // removes the bar.
  void SetTaskbarProgress(int percent);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Lets the app call the functions above (lib/ui/app_window.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  bool full_screen_ = false;

  // Style and place of the window before it went full screen.
  LONG_PTR windowed_style_ = 0;
  RECT windowed_frame_{};

  // Created when there is progress to show for the first time.
  Microsoft::WRL::ComPtr<ITaskbarList3> taskbar_;
  int taskbar_progress_ = -1;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
