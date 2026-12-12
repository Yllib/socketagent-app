#include "popout_windows.h"

#include <dwmapi.h>
#include <ole2.h>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>

#include "resource.h"

// The engine exports these, but only its internal header declares them.
// Flutter's own multi-window support is built on the same two calls.
extern "C" {
typedef struct {
  int width;
  int height;
} FlutterDesktopViewControllerProperties;

FLUTTER_EXPORT FlutterDesktopViewControllerRef
FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef engine,
    const FlutterDesktopViewControllerProperties* properties);

FLUTTER_EXPORT FlutterDesktopEngineRef
FlutterDesktopEngineForId(int64_t engine_id);
}

namespace {

constexpr wchar_t kClassName[] = L"SOCKETAGENT_POPOUT_WINDOW";

std::optional<int64_t> IntArg(const flutter::EncodableMap& args,
                              const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return std::nullopt;
  if (auto v = std::get_if<int32_t>(&it->second)) return *v;
  if (auto v = std::get_if<int64_t>(&it->second)) return *v;
  if (auto v = std::get_if<double>(&it->second)) {
    return static_cast<int64_t>(*v);
  }
  return std::nullopt;
}

std::wstring StringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return L"";
  auto text = std::get_if<std::string>(&it->second);
  if (!text || text->empty()) return L"";
  int length = MultiByteToWideChar(CP_UTF8, 0, text->c_str(),
                                   static_cast<int>(text->size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text->c_str(),
                      static_cast<int>(text->size()), wide.data(), length);
  return wide;
}

HWND ViewWindow(FlutterDesktopViewControllerRef controller) {
  return FlutterDesktopViewGetHWND(
      FlutterDesktopViewControllerGetView(controller));
}

std::string Utf8(const std::wstring& wide) {
  int length = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                   static_cast<int>(wide.size()), nullptr, 0,
                                   nullptr, nullptr);
  std::string text(length, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      text.data(), length, nullptr, nullptr);
  return text;
}

}  // namespace

// Takes files dragged from Explorer onto one pop-out window.
class PopoutWindows::FileDropTarget : public IDropTarget {
 public:
  FileDropTarget(PopoutWindows* owner, int64_t view_id)
      : owner_(owner), view_id_(view_id) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** object) override {
    if (iid == IID_IUnknown || iid == IID_IDropTarget) {
      *object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG left = --references_;
    if (left == 0) delete this;
    return left;
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL,
                                      DWORD* effect) override {
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    accepts_ = data->QueryGetData(&format) == S_OK;
    *effect = accepts_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    if (accepts_) owner_->SendFileDrag(view_id_, true);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = accepts_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (accepts_) owner_->SendFileDrag(view_id_, false);
    accepts_ = false;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL,
                                 DWORD* effect) override {
    *effect = DROPEFFECT_NONE;
    if (!accepts_) return S_OK;
    accepts_ = false;
    owner_->SendFileDrag(view_id_, false);
    FORMATETC format{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    if (data->GetData(&format, &medium) != S_OK) return S_OK;
    std::vector<std::string> paths;
    if (auto drop = static_cast<HDROP>(GlobalLock(medium.hGlobal))) {
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; ++i) {
        const UINT length = DragQueryFileW(drop, i, nullptr, 0);
        std::wstring path(length, L'\0');
        DragQueryFileW(drop, i, path.data(), length + 1);
        paths.push_back(Utf8(path));
      }
      GlobalUnlock(medium.hGlobal);
    }
    ReleaseStgMedium(&medium);
    *effect = DROPEFFECT_COPY;
    owner_->SendFileDrop(view_id_, paths);
    return S_OK;
  }

 private:
  PopoutWindows* owner_;
  int64_t view_id_;
  ULONG references_ = 1;
  bool accepts_ = false;
};

PopoutWindows::PopoutWindows(flutter::BinaryMessenger* messenger,
                             HWND main_view)
    : main_view_(main_view) {
  // Drag and drop needs OLE on this thread. The count is per call, so this
  // pairs with the OleUninitialize in the destructor.
  OleInitialize(nullptr);
  WNDCLASS window_class{};
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = kClassName;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.hIcon =
      LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
  window_class.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  window_class.lpfnWndProc = WindowProc;
  RegisterClass(&window_class);

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "socketagent/popout",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    const auto& method = call.method_name();
    if (method == "open" && args) {
      auto view_id = Open(*args);
      if (view_id) {
        result->Success(flutter::EncodableValue(*view_id));
      } else {
        result->Error("UNAVAILABLE", "The engine did not create a view");
      }
      return;
    }
    auto view_id = args ? IntArg(*args, "viewId") : std::nullopt;
    auto popout = view_id ? popouts_.find(*view_id) : popouts_.end();
    if (popout == popouts_.end()) {
      result->Error("NOT_FOUND", "No window for that view");
      return;
    }
    if (method == "close") {
      Close(*view_id);
    } else if (method == "setTitle") {
      SetWindowText(popout->second.window, StringArg(*args, "title").c_str());
    } else if (method == "activate") {
      if (IsIconic(popout->second.window)) {
        ShowWindow(popout->second.window, SW_RESTORE);
      }
      SetForegroundWindow(popout->second.window);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
}

PopoutWindows::~PopoutWindows() {
  channel_->SetMethodCallHandler(nullptr);
  while (!popouts_.empty()) Close(popouts_.begin()->first);
  UnregisterClass(kClassName, GetModuleHandle(nullptr));
  OleUninitialize();
}

// Opens a window with its top-left corner at x, y in physical screen pixels,
// or under the cursor when they are missing. width and height are logical
// pixels, scaled for the monitor the window opens on.
std::optional<int64_t> PopoutWindows::Open(const flutter::EncodableMap& args) {
  auto engine_id = IntArg(args, "engineId");
  if (!engine_id) return std::nullopt;
  FlutterDesktopEngineRef engine = FlutterDesktopEngineForId(*engine_id);
  if (!engine) return std::nullopt;

  POINT origin;
  GetCursorPos(&origin);
  origin.x = static_cast<LONG>(IntArg(args, "x").value_or(origin.x - 80));
  origin.y = static_cast<LONG>(IntArg(args, "y").value_or(origin.y - 16));
  const UINT dpi = FlutterDesktopGetDpiForMonitor(
      MonitorFromPoint(origin, MONITOR_DEFAULTTONEAREST));
  const int width = MulDiv(
      static_cast<int>(IntArg(args, "width").value_or(900)), dpi, 96);
  const int height = MulDiv(
      static_cast<int>(IntArg(args, "height").value_or(760)), dpi, 96);

  HWND window = CreateWindowEx(
      0, kClassName, StringArg(args, "title").c_str(), WS_OVERLAPPEDWINDOW,
      origin.x, origin.y, width, height, nullptr, nullptr,
      GetModuleHandle(nullptr), nullptr);
  if (!window) return std::nullopt;
  SetWindowLongPtr(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  BOOL dark = TRUE;
  DwmSetWindowAttribute(window, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, &dark,
                        sizeof(dark));

  RECT client;
  GetClientRect(window, &client);
  FlutterDesktopViewControllerProperties properties{
      client.right - client.left, client.bottom - client.top};
  FlutterDesktopViewControllerRef controller =
      FlutterDesktopEngineCreateViewController(engine, &properties);
  if (!controller) {
    DestroyWindow(window);
    return std::nullopt;
  }
  HWND view = ViewWindow(controller);
  SetParent(view, window);
  MoveWindow(view, 0, 0, client.right - client.left,
             client.bottom - client.top, TRUE);

  const int64_t view_id = FlutterDesktopViewControllerGetViewId(controller);
  auto drop_target = new FileDropTarget(this, view_id);
  if (RegisterDragDrop(window, drop_target) != S_OK) {
    drop_target->Release();
    drop_target = nullptr;
  }
  popouts_[view_id] = Popout{window, controller, view_id, drop_target};
  ShowWindow(window, SW_SHOWNORMAL);
  SetForegroundWindow(window);
  SetFocus(view);
  auto drag = args.find(flutter::EncodableValue("drag"));
  if (drag != args.end() && std::get_if<bool>(&drag->second) &&
      std::get<bool>(drag->second)) {
    StartDrag(window);
  }
  return view_id;
}

// Hands the held mouse button from the main window's tab strip to the new
// window's title bar. The main view gets a button-up first, so Flutter there
// does not keep a pointer pressed, then Windows runs its usual move loop on
// the new window for as long as the button stays down.
void PopoutWindows::StartDrag(HWND window) {
  POINT cursor;
  GetCursorPos(&cursor);
  POINT client = cursor;
  ScreenToClient(main_view_, &client);
  SendMessage(main_view_, WM_LBUTTONUP, 0, MAKELPARAM(client.x, client.y));
  ReleaseCapture();
  PostMessage(window, WM_NCLBUTTONDOWN, HTCAPTION,
              MAKELPARAM(cursor.x, cursor.y));
}

// Tells Dart where the cursor is over the main view while a window is
// dragged. Nothing is sent while the main window is hidden or minimized.
void PopoutWindows::SendDrag(const char* method, int64_t view_id) {
  HWND main_window = GetAncestor(main_view_, GA_ROOT);
  if (!IsWindowVisible(main_window) || IsIconic(main_window)) return;
  POINT cursor;
  GetCursorPos(&cursor);
  ScreenToClient(main_view_, &cursor);
  const double scale = GetDpiForWindow(main_view_) / 96.0;
  channel_->InvokeMethod(
      method,
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("viewId"), flutter::EncodableValue(view_id)},
          {flutter::EncodableValue("x"),
           flutter::EncodableValue(cursor.x / scale)},
          {flutter::EncodableValue("y"),
           flutter::EncodableValue(cursor.y / scale)},
      }));
}

void PopoutWindows::Close(int64_t view_id) {
  auto it = popouts_.find(view_id);
  if (it == popouts_.end()) return;
  Popout popout = it->second;
  popouts_.erase(it);
  SetWindowLongPtr(popout.window, GWLP_USERDATA, 0);
  if (popout.drop_target) {
    RevokeDragDrop(popout.window);
    popout.drop_target->Release();
  }
  FlutterDesktopViewControllerDestroy(popout.controller);
  DestroyWindow(popout.window);
}

void PopoutWindows::SendFileDrag(int64_t view_id, bool over) {
  channel_->InvokeMethod(
      "fileDrag",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("viewId"), flutter::EncodableValue(view_id)},
          {flutter::EncodableValue("over"), flutter::EncodableValue(over)},
      }));
}

void PopoutWindows::SendFileDrop(int64_t view_id,
                                 const std::vector<std::string>& paths) {
  flutter::EncodableList list;
  for (const auto& path : paths) list.emplace_back(path);
  channel_->InvokeMethod(
      "fileDrop",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("viewId"), flutter::EncodableValue(view_id)},
          {flutter::EncodableValue("paths"), flutter::EncodableValue(list)},
      }));
}

PopoutWindows::Popout* PopoutWindows::Find(HWND window) {
  for (auto& [id, popout] : popouts_) {
    if (popout.window == window) return &popout;
  }
  return nullptr;
}

LRESULT CALLBACK PopoutWindows::WindowProc(HWND window, UINT message,
                                           WPARAM wparam, LPARAM lparam) {
  auto self = reinterpret_cast<PopoutWindows*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
  Popout* popout = self ? self->Find(window) : nullptr;
  if (popout) return self->Handle(*popout, message, wparam, lparam);
  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT PopoutWindows::Handle(Popout& popout, UINT message, WPARAM wparam,
                              LPARAM lparam) {
  // Plugins that watch top-level windows get this window's messages too.
  LRESULT plugin_result;
  if (FlutterDesktopViewControllerHandleTopLevelWindowProc(
          popout.controller, popout.window, message, wparam, lparam,
          &plugin_result)) {
    return plugin_result;
  }
  switch (message) {
    case WM_SIZE: {
      RECT client;
      GetClientRect(popout.window, &client);
      MoveWindow(ViewWindow(popout.controller), 0, 0,
                 client.right - client.left, client.bottom - client.top, TRUE);
      return 0;
    }
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE) {
        SetFocus(ViewWindow(popout.controller));
      }
      return 0;
    case WM_DPICHANGED: {
      auto rect = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(popout.window, nullptr, rect->left, rect->top,
                   rect->right - rect->left, rect->bottom - rect->top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_MOVING:
      SendDrag("dragMove", popout.view_id);
      break;
    case WM_EXITSIZEMOVE:
      SendDrag("dragEnd", popout.view_id);
      break;
    case WM_CLOSE:
      // Dart removes the window's View first, then calls close.
      channel_->InvokeMethod(
          "closeRequested",
          std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
              {flutter::EncodableValue("viewId"),
               flutter::EncodableValue(popout.view_id)}}));
      return 0;
  }
  return DefWindowProc(popout.window, message, wparam, lparam);
}
