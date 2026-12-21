#ifndef RUNNER_WINDOW_PLACEMENT_H_
#define RUNNER_WINDOW_PLACEMENT_H_

#include <windows.h>

// Where the main window goes on screen, in physical pixels.
struct WindowPlacement {
  RECT frame;
  bool maximized;
};

// The placement saved by the last run, moved back onto a screen if that screen
// is gone or smaller now. Centers a window of |default_size| (in 96 DPI pixels)
// on the primary screen when nothing was saved.
WindowPlacement LoadWindowPlacement(SIZE default_size);

// Remembers where |window| is, in window.ini next to the app's settings.
void SaveWindowPlacement(HWND window);

#endif  // RUNNER_WINDOW_PLACEMENT_H_
