#ifndef RUNNER_POPOUT_WINDOWS_H_
#define RUNNER_POPOUT_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter_windows.h>
#include <windows.h>

#include <map>
#include <optional>
#include <memory>

// Extra top-level windows drawn by the app's one Flutter engine. Each one is
// a second view of the running engine, so Dart renders into it from the same
// widget tree and shares every provider and connection with the main window.
//
// Channel "socketagent/popout":
//   open {engineId, width, height, x?, y?, title} -> viewId
//   close {viewId}, setTitle {viewId, title}, activate {viewId}
// It calls Dart with closeRequested {viewId} when the user closes a window,
// and Dart answers with close once its View for that id is gone.
class PopoutWindows {
 public:
  explicit PopoutWindows(flutter::BinaryMessenger* messenger);
  ~PopoutWindows();

 private:
  struct Popout {
    HWND window = nullptr;
    FlutterDesktopViewControllerRef controller = nullptr;
    int64_t view_id = 0;
  };

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  LRESULT Handle(Popout& popout, UINT message, WPARAM wparam, LPARAM lparam);
  std::optional<int64_t> Open(const flutter::EncodableMap& args);
  void Close(int64_t view_id);
  Popout* Find(HWND window);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::map<int64_t, Popout> popouts_;
};

#endif  // RUNNER_POPOUT_WINDOWS_H_
