#ifndef RUNNER_POPOUT_WINDOWS_H_
#define RUNNER_POPOUT_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter_windows.h>
#include <windows.h>

#include <map>
#include <optional>
#include <string>
#include <vector>
#include <memory>

// Extra top-level windows drawn by the app's one Flutter engine. Each one is
// a second view of the running engine, so Dart renders into it from the same
// widget tree and shares every provider and connection with the main window.
//
// Channel "socketagent/popout":
//   open {engineId, width, height, x?, y?, title, drag?} -> viewId
//   close {viewId}, setTitle {viewId, title}, activate {viewId}
// It calls Dart with closeRequested {viewId} when the user closes a window,
// and Dart answers with close once its View for that id is gone.
//
// With drag, the new window follows the cursor until the mouse button is
// let go, the way a tab torn out of a browser does. While any window is
// dragged by its title bar, Dart gets dragMove and then dragEnd
// {viewId, x, y} with the cursor in the main view's logical pixels, so it
// can dock the window back into the tab strip.
//
// Files dragged from Explorer over a window send fileDrag {viewId, over}
// and, when dropped, fileDrop {viewId, paths}. The desktop_drop plugin only
// watches the main window.
class PopoutWindows {
 public:
  PopoutWindows(flutter::BinaryMessenger* messenger, HWND main_view);
  ~PopoutWindows();

 private:
  class FileDropTarget;

  struct Popout {
    HWND window = nullptr;
    FlutterDesktopViewControllerRef controller = nullptr;
    int64_t view_id = 0;
    FileDropTarget* drop_target = nullptr;
  };

  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  LRESULT Handle(Popout& popout, UINT message, WPARAM wparam, LPARAM lparam);
  std::optional<int64_t> Open(const flutter::EncodableMap& args);
  void Close(int64_t view_id);
  void StartDrag(HWND window);
  void SendDrag(const char* method, int64_t view_id);
  void SendFileDrag(int64_t view_id, bool over);
  void SendFileDrop(int64_t view_id, const std::vector<std::string>& paths);
  Popout* Find(HWND window);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::map<int64_t, Popout> popouts_;
  HWND main_view_;
};

#endif  // RUNNER_POPOUT_WINDOWS_H_
