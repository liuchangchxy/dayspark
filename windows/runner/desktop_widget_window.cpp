#include "desktop_widget_window.h"

#include <flutter/dart_project.h>
#include <flutter/method_call.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <memory>
#include <string>
#include <utility>

namespace {

constexpr wchar_t kWidgetWindowClass[] = L"DaySparkDesktopWidgetWindow";
constexpr const char* kWidgetChannelName = "com.dayspark.app/desktop_widget";
constexpr const char* kHostChannelName =
    "com.dayspark.app/desktop_widget_host";
constexpr const char* kEntrypoint = "desktopWidgetMain";

// Logical-pixel limits mirror kDesktopWidgetMinSize/kDesktopWidgetMaxSize in
// lib/domain/providers/desktop_widget_provider.dart.
constexpr double kMinLogicalWidth = 260;
constexpr double kMinLogicalHeight = 200;
constexpr double kMaxLogicalWidth = 720;
constexpr double kMaxLogicalHeight = 960;
constexpr int kMinOpacityPercent = 25;
constexpr int kMaxOpacityPercent = 100;

bool g_widget_class_registered = false;

bool RegisterWidgetWindowClass() {
  if (g_widget_class_registered) return true;
  WNDCLASSW window_class{};
  window_class.style = CS_HREDRAW | CS_VREDRAW;
  window_class.lpfnWndProc = DesktopWidgetWindow::WndProc;
  window_class.hInstance = GetModuleHandle(nullptr);
  window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = kWidgetWindowClass;
  window_class.hbrBackground = nullptr;
  if (::RegisterClassW(&window_class) == 0 &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  g_widget_class_registered = true;
  return true;
}

const flutter::EncodableValue* MapValue(const flutter::EncodableMap& map,
                                        const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

bool MapBool(const flutter::EncodableMap& map, const char* key,
             bool fallback) {
  const auto* value = MapValue(map, key);
  if (value == nullptr) return fallback;
  if (const bool* flag = std::get_if<bool>(value)) return *flag;
  return fallback;
}

double MapDouble(const flutter::EncodableMap& map, const char* key,
                 double fallback) {
  const auto* value = MapValue(map, key);
  if (value == nullptr) return fallback;
  if (const double* number = std::get_if<double>(value)) return *number;
  if (const int32_t* int_value = std::get_if<int32_t>(value)) {
    return static_cast<double>(*int_value);
  }
  if (const int64_t* long_value = std::get_if<int64_t>(value)) {
    return static_cast<double>(*long_value);
  }
  return fallback;
}

std::string MapString(const flutter::EncodableMap& map, const char* key,
                      const std::string& fallback) {
  const auto* value = MapValue(map, key);
  if (value == nullptr) return fallback;
  if (const std::string* text = std::get_if<std::string>(value)) return *text;
  return fallback;
}

const flutter::EncodableMap* ArgumentsMap(
    const flutter::MethodCall<flutter::EncodableValue>& call) {
  const auto* arguments = call.arguments();
  if (arguments == nullptr) return nullptr;
  return std::get_if<flutter::EncodableMap>(arguments);
}

LRESULT HitTestEdge(HWND hwnd, LPARAM lparam, UINT dpi) {
  RECT rect;
  ::GetWindowRect(hwnd, &rect);
  const POINT point = {static_cast<short>(LOWORD(lparam)),
                       static_cast<short>(HIWORD(lparam))};
  const int border = std::max(
      6, static_cast<int>((8.0 * static_cast<double>(dpi)) / 96.0 + 0.5));
  const bool left = point.x < rect.left + border;
  const bool right = point.x >= rect.right - border;
  const bool top = point.y < rect.top + border;
  const bool bottom = point.y >= rect.bottom - border;
  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTCLIENT;
}

WPARAM ResizeHitCode(const std::string& edge) {
  if (edge == "left") return HTLEFT;
  if (edge == "right") return HTRIGHT;
  if (edge == "top") return HTTOP;
  if (edge == "bottom") return HTBOTTOM;
  if (edge == "topLeft") return HTTOPLEFT;
  if (edge == "topRight") return HTTOPRIGHT;
  if (edge == "bottomLeft") return HTBOTTOMLEFT;
  return HTBOTTOMRIGHT;
}

int ClampOpacityPercent(int value) {
  return std::max(kMinOpacityPercent, std::min(kMaxOpacityPercent, value));
}

int MapInt(const flutter::EncodableMap& map, const char* key, int fallback) {
  const auto* value = MapValue(map, key);
  if (value == nullptr) return fallback;
  if (const int32_t* int_value = std::get_if<int32_t>(value)) return *int_value;
  if (const int64_t* long_value = std::get_if<int64_t>(value)) {
    return static_cast<int>(*long_value);
  }
  if (const double* number = std::get_if<double>(value)) {
    return static_cast<int>(*number);
  }
  return fallback;
}

}  // namespace

// ---------------------------------------------------------------------------
// DesktopWidgetWindow
// ---------------------------------------------------------------------------

DesktopWidgetWindow::DesktopWidgetWindow(std::string id) : id_(std::move(id)) {}

DesktopWidgetWindow::~DesktopWidgetWindow() {
  widget_channel_.reset();
  controller_.reset();
  if (hwnd_ != nullptr) {
    ::DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
}

bool DesktopWidgetWindow::CreateWindowAndEngine() {
  if (!RegisterWidgetWindowClass()) return false;

  dpi_ = FlutterDesktopGetDpiForHWND(nullptr);
  const DWORD ex_style = WS_EX_TOOLWINDOW;
  const DWORD style = WS_POPUP | WS_THICKFRAME | WS_CLIPCHILDREN |
                      WS_CLIPSIBLINGS;
  const int px = static_cast<int>(x_ * dpi_ / 96.0);
  const int py = static_cast<int>(y_ * dpi_ / 96.0);
  const int pw = std::max(1, static_cast<int>(width_ * dpi_ / 96.0));
  const int ph = std::max(1, static_cast<int>(height_ * dpi_ / 96.0));

  hwnd_ = ::CreateWindowExW(ex_style, kWidgetWindowClass, L"DaySpark", style,
                            px, py, pw, ph, nullptr, nullptr,
                            ::GetModuleHandle(nullptr), this);
  if (hwnd_ == nullptr) return false;

  dpi_ = FlutterDesktopGetDpiForHWND(hwnd_);
  ApplyOpacity();

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint(kEntrypoint);
  project.set_dart_entrypoint_arguments({id_});
  // The view's render surface is bound to the view HWND while it is still
  // parented to the embedder's message-only window; it only becomes
  // presentable after the view is reparented into this window and receives a
  // real WM_SIZE (which recreates the surface). Create the view one pixel
  // smaller so LayoutChild's MoveWindow always triggers that resize path.
  controller_ = std::make_unique<flutter::FlutterViewController>(
      std::max(1, pw - 1), std::max(1, ph - 1), project);
  if (controller_ == nullptr || controller_->engine() == nullptr ||
      controller_->view() == nullptr) {
    controller_.reset();
    ::DestroyWindow(hwnd_);
    hwnd_ = nullptr;
    return false;
  }

  view_hwnd_ = controller_->view()->GetNativeWindow();
  if (view_hwnd_ != nullptr) {
    ::SetParent(view_hwnd_, hwnd_);
    LayoutChild();
  }

  widget_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          controller_->engine()->messenger(), kWidgetChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  widget_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        OnWidgetCall(call, std::move(result));
      });

  // The window stays hidden until the engine has produced its first frame so
  // the user never sees an unpainted surface.
  controller_->engine()->SetNextFrameCallback([this]() {
    if (visible_ && hwnd_ != nullptr) {
      ::ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
      ::SetWindowPos(hwnd_, always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0,
                     0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                         SWP_SHOWWINDOW);
    }
  });
  controller_->ForceRedraw();
  return true;
}

bool DesktopWidgetWindow::ShowAt(double x, double y, double width,
                                 double height, bool always_on_top,
                                 bool locked) {
  x_ = x;
  y_ = y;
  width_ = width;
  height_ = height;
  always_on_top_ = always_on_top;
  locked_ = locked;
  const bool created = hwnd_ == nullptr;
  if (created && !CreateWindowAndEngine()) return false;

  const int px = static_cast<int>(x_ * dpi_ / 96.0 + 0.5);
  const int py = static_cast<int>(y_ * dpi_ / 96.0 + 0.5);
  const int pw = std::max(1, static_cast<int>(width_ * dpi_ / 96.0 + 0.5));
  const int ph = std::max(1, static_cast<int>(height_ * dpi_ / 96.0 + 0.5));
  ::SetWindowPos(hwnd_, always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST, px, py,
                 pw, ph, SWP_NOACTIVATE);
  visible_ = true;
  if (!created) {
    ::ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  }
  LayoutChild();
  SendState();
  return true;
}

void DesktopWidgetWindow::Hide() {
  visible_ = false;
  if (hwnd_ != nullptr) {
    ::ShowWindow(hwnd_, SW_HIDE);
  }
}

bool DesktopWidgetWindow::IsVisible() const {
  return hwnd_ != nullptr && ::IsWindowVisible(hwnd_) != FALSE;
}

void DesktopWidgetWindow::SetAlwaysOnTop(bool value, bool notify_host) {
  always_on_top_ = value;
  if (hwnd_ != nullptr) {
    ::SetWindowPos(hwnd_, value ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
  if (notify_host) {
    NotifyHost("onAlwaysOnTopChanged", {
      {flutter::EncodableValue("id"), flutter::EncodableValue(id_)},
      {flutter::EncodableValue("value"), flutter::EncodableValue(value)},
    });
  }
}

void DesktopWidgetWindow::SetLocked(bool locked) {
  locked_ = locked;
  SendState();
}

void DesktopWidgetWindow::ApplyOpacity() {
  if (hwnd_ == nullptr) return;
  const LONG_PTR style = ::GetWindowLongPtr(hwnd_, GWL_EXSTYLE);
  if (opacity_percent_ >= kMaxOpacityPercent) {
    if ((style & WS_EX_LAYERED) != 0) {
      ::SetWindowLongPtr(hwnd_, GWL_EXSTYLE, style & ~WS_EX_LAYERED);
      ::SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                         SWP_FRAMECHANGED);
    }
    return;
  }
  if ((style & WS_EX_LAYERED) == 0) {
    ::SetWindowLongPtr(hwnd_, GWL_EXSTYLE, style | WS_EX_LAYERED);
  }
  // LWA_ALPHA modulates the whole window (including Flutter's child view)
  // without needing UpdateLayeredWindow / per-frame bitmap redraws.
  const BYTE alpha = static_cast<BYTE>(
      (opacity_percent_ * 255 + kMaxOpacityPercent / 2) / kMaxOpacityPercent);
  ::SetLayeredWindowAttributes(hwnd_, 0, alpha, LWA_ALPHA);
}

void DesktopWidgetWindow::SetOpacity(int percent, bool notify_widget) {
  const int next = ClampOpacityPercent(percent);
  if (next == opacity_percent_) return;
  opacity_percent_ = next;
  ApplyOpacity();
  if (notify_widget) {
    InvokeWidget("setOpacity", {
      {flutter::EncodableValue("opacityPercent"),
       flutter::EncodableValue(opacity_percent_)},
    });
  }
}

void DesktopWidgetWindow::Refresh() {
  InvokeWidget("refresh", {});
}

void DesktopWidgetWindow::SendState() {
  InvokeWidget("state", {
    {flutter::EncodableValue("alwaysOnTop"),
     flutter::EncodableValue(always_on_top_)},
    {flutter::EncodableValue("locked"), flutter::EncodableValue(locked_)},
    {flutter::EncodableValue("opacityPercent"),
     flutter::EncodableValue(opacity_percent_)},
  });
}

void DesktopWidgetWindow::InvokeWidget(const std::string& method,
                                       flutter::EncodableMap args) {
  if (!widget_channel_) return;
  widget_channel_->InvokeMethod(
      method,
      std::make_unique<flutter::EncodableValue>(std::move(args)));
}

void DesktopWidgetWindow::NotifyHost(const std::string& method,
                                     flutter::EncodableMap args) {
  if (notify_host_) notify_host_(method, std::move(args));
}

void DesktopWidgetWindow::LayoutChild() {
  if (hwnd_ == nullptr || view_hwnd_ == nullptr) return;
  RECT rect;
  ::GetClientRect(hwnd_, &rect);
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  if (width <= 0 || height <= 0) return;
  ::MoveWindow(view_hwnd_, 0, 0, width, height, TRUE);
}

void DesktopWidgetWindow::ReportBounds() {
  if (hwnd_ == nullptr || !visible_) return;
  RECT rect;
  ::GetWindowRect(hwnd_, &rect);
  const double scale = static_cast<double>(dpi_) / 96.0;
  if (scale <= 0) return;
  NotifyHost("onBoundsChanged", {
    {flutter::EncodableValue("id"), flutter::EncodableValue(id_)},
    {flutter::EncodableValue("x"), flutter::EncodableValue(rect.left / scale)},
    {flutter::EncodableValue("y"), flutter::EncodableValue(rect.top / scale)},
    {flutter::EncodableValue("width"),
     flutter::EncodableValue((rect.right - rect.left) / scale)},
    {flutter::EncodableValue("height"),
     flutter::EncodableValue((rect.bottom - rect.top) / scale)},
  });
}

void DesktopWidgetWindow::CloseFromUi() {
  Hide();
  NotifyHost("onClose", {
    {flutter::EncodableValue("id"), flutter::EncodableValue(id_)},
  });
}

void DesktopWidgetWindow::StartDrag() {
  if (hwnd_ == nullptr) return;
  POINT cursor;
  ::GetCursorPos(&cursor);
  ::ReleaseCapture();
  ::SendMessage(hwnd_, WM_NCLBUTTONDOWN, HTCAPTION,
                MAKELPARAM(cursor.x, cursor.y));
}

void DesktopWidgetWindow::StartResize(const std::string& edge) {
  if (hwnd_ == nullptr) return;
  POINT cursor;
  ::GetCursorPos(&cursor);
  ::ReleaseCapture();
  ::SendMessage(hwnd_, WM_NCLBUTTONDOWN, ResizeHitCode(edge),
                MAKELPARAM(cursor.x, cursor.y));
}

void DesktopWidgetWindow::OnWidgetCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  const flutter::EncodableMap* args = ArgumentsMap(call);
  if (method == "ready" || method == "getState") {
    result->Success(flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("alwaysOnTop"),
       flutter::EncodableValue(always_on_top_)},
      {flutter::EncodableValue("locked"), flutter::EncodableValue(locked_)},
      {flutter::EncodableValue("opacityPercent"),
       flutter::EncodableValue(opacity_percent_)},
    }));
    return;
  }
  if (method == "setAlwaysOnTop") {
    const bool value = args != nullptr && MapBool(*args, "value", true);
    SetAlwaysOnTop(value, true);
    result->Success();
    return;
  }
  if (method == "setOpacity") {
    const int percent = args == nullptr
                            ? kMaxOpacityPercent
                            : MapInt(*args, "opacityPercent", kMaxOpacityPercent);
    const bool persist = args == nullptr ? true : MapBool(*args, "persist", true);
    if (on_opacity_changed_) {
      on_opacity_changed_(id_, percent, persist);
    } else {
      SetOpacity(percent, false);
    }
    result->Success();
    return;
  }
  if (method == "close") {
    CloseFromUi();
    result->Success();
    return;
  }
  if (method == "openMain") {
    const std::string location =
        args == nullptr ? std::string() : MapString(*args, "location", "");
    NotifyHost("onOpenMain", {
      {flutter::EncodableValue("location"), flutter::EncodableValue(location)},
    });
    result->Success();
    return;
  }
  if (method == "notifyDataChanged") {
    NotifyHost("onDataChanged", {});
    result->Success();
    return;
  }
  if (method == "startDrag") {
    StartDrag();
    result->Success();
    return;
  }
  if (method == "startResize") {
    const std::string edge =
        args == nullptr ? std::string("bottomRight")
                        : MapString(*args, "edge", "bottomRight");
    StartResize(edge);
    result->Success();
    return;
  }
  result->NotImplemented();
}

LRESULT CALLBACK DesktopWidgetWindow::WndProc(HWND window, UINT message,
                                              WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    auto* that = static_cast<DesktopWidgetWindow*>(create->lpCreateParams);
    ::SetWindowLongPtr(window, GWLP_USERDATA,
                       reinterpret_cast<LONG_PTR>(that));
    if (that != nullptr) that->hwnd_ = window;
    return TRUE;
  }
  auto* that = reinterpret_cast<DesktopWidgetWindow*>(
      ::GetWindowLongPtr(window, GWLP_USERDATA));
  if (that != nullptr) {
    return that->MessageHandler(window, message, wparam, lparam);
  }
  return ::DefWindowProc(window, message, wparam, lparam);
}

LRESULT DesktopWidgetWindow::MessageHandler(HWND window, UINT message,
                                            WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      if (wparam != 0) return 0;
      break;
    case WM_NCHITTEST:
      return HitTestEdge(window, lparam, dpi_);
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = static_cast<double>(dpi_) / 96.0;
      info->ptMinTrackSize.x = static_cast<LONG>(kMinLogicalWidth * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(kMinLogicalHeight * scale);
      info->ptMaxTrackSize.x = static_cast<LONG>(kMaxLogicalWidth * scale);
      info->ptMaxTrackSize.y = static_cast<LONG>(kMaxLogicalHeight * scale);
      return 0;
    }
    case WM_DPICHANGED: {
      dpi_ = HIWORD(wparam);
      const auto* suggested = reinterpret_cast<RECT*>(lparam);
      if (suggested != nullptr) {
        ::SetWindowPos(window, nullptr, suggested->left, suggested->top,
                       suggested->right - suggested->left,
                       suggested->bottom - suggested->top,
                       SWP_NOZORDER | SWP_NOACTIVATE);
      }
      LayoutChild();
      ReportBounds();
      return 0;
    }
    case WM_SIZE:
      LayoutChild();
      return 0;
    case WM_EXITSIZEMOVE:
      ReportBounds();
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && view_hwnd_ != nullptr) {
        ::SetFocus(view_hwnd_);
      }
      return 0;
    case WM_CLOSE:
      CloseFromUi();
      return 0;
    case WM_DESTROY:
      hwnd_ = nullptr;
      return 0;
    case WM_FONTCHANGE:
      if (controller_ != nullptr && controller_->engine() != nullptr) {
        controller_->engine()->ReloadSystemFonts();
      }
      return 0;
    default:
      break;
  }
  if (controller_ != nullptr) {
    const std::optional<LRESULT> handled =
        controller_->HandleTopLevelWindowProc(window, message, wparam, lparam);
    if (handled.has_value()) return *handled;
  }
  return ::DefWindowProc(window, message, wparam, lparam);
}

// ---------------------------------------------------------------------------
// DesktopWidgetManager
// ---------------------------------------------------------------------------

DesktopWidgetManager* DesktopWidgetManager::instance_ = nullptr;

DesktopWidgetManager::DesktopWidgetManager() = default;

DesktopWidgetManager::~DesktopWidgetManager() {
  host_channel_.reset();
  windows_.clear();
}

void DesktopWidgetManager::Initialize(flutter::FlutterEngine* main_engine) {
  if (instance_ != nullptr || main_engine == nullptr) return;
  instance_ = new DesktopWidgetManager();
  instance_->host_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          main_engine->messenger(), kHostChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  instance_->host_channel_->SetMethodCallHandler(
      [manager = instance_](const auto& call, auto result) {
        manager->OnHostCall(call, std::move(result));
      });
}

void DesktopWidgetManager::Shutdown() {
  if (instance_ == nullptr) return;
  DesktopWidgetManager* manager = instance_;
  instance_ = nullptr;
  delete manager;
}

void DesktopWidgetManager::HideAll() {
  for (auto& entry : windows_) {
    entry.second->Hide();
  }
}

void DesktopWidgetManager::NotifyHost(const std::string& method,
                                      flutter::EncodableMap args) {
  if (!host_channel_) return;
  host_channel_->InvokeMethod(
      method,
      std::make_unique<flutter::EncodableValue>(std::move(args)));
}

void DesktopWidgetManager::ApplyOpacityFromWidget(const std::string& source_id,
                                                  int percent, bool persist) {
  const int next = ClampOpacityPercent(percent);
  const bool changed = (next != opacity_percent_);
  opacity_percent_ = next;
  for (auto& entry : windows_) {
    const bool is_source = (entry.first == source_id);
    entry.second->SetOpacity(next, !is_source);
  }
  if (changed || persist) {
    NotifyHost("onOpacityChanged", {
      {flutter::EncodableValue("id"), flutter::EncodableValue(source_id)},
      {flutter::EncodableValue("opacityPercent"),
       flutter::EncodableValue(opacity_percent_)},
      {flutter::EncodableValue("persist"), flutter::EncodableValue(persist)},
    });
  }
}

void DesktopWidgetManager::OnHostCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  const flutter::EncodableMap* args = ArgumentsMap(call);
  if (method == "show") {
    if (args == nullptr) {
      result->Error("bad_args", "show requires a map");
      return;
    }
    const std::string id = MapString(*args, "id", "primary");
    const double x = MapDouble(*args, "x", 0);
    const double y = MapDouble(*args, "y", 0);
    const double width = MapDouble(*args, "width", 320);
    const double height = MapDouble(*args, "height", 420);
    const bool always_on_top = MapBool(*args, "alwaysOnTop", true);
    locked_ = MapBool(*args, "locked", locked_);
    opacity_percent_ = ClampOpacityPercent(
        MapInt(*args, "opacityPercent", opacity_percent_));

    auto it = windows_.find(id);
    if (it == windows_.end()) {
      auto window = std::make_unique<DesktopWidgetWindow>(id);
      window->set_notify_host(
          [this](const std::string& event, flutter::EncodableMap payload) {
            NotifyHost(event, std::move(payload));
          });
      window->set_on_opacity_changed(
          [this](const std::string& source_id, int percent, bool persist) {
            ApplyOpacityFromWidget(source_id, percent, persist);
          });
      it = windows_.emplace(id, std::move(window)).first;
    }
    it->second->SetLocked(locked_);
    it->second->SetOpacity(opacity_percent_, false);
    const bool ok = it->second->ShowAt(x, y, width, height, always_on_top,
                                       locked_);
    if (!ok) {
      windows_.erase(it);
      result->Error("create_failed", "could not create the widget window");
      return;
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "hide") {
    // P3-1: `hide {id}` closes one floating panel; a bare `hide` hides all.
    const std::string id =
        args == nullptr ? std::string() : MapString(*args, "id", "");
    if (id.empty()) {
      HideAll();
    } else {
      auto it = windows_.find(id);
      if (it != windows_.end()) it->second->Hide();
    }
    result->Success();
    return;
  }
  if (method == "isVisible") {
    bool visible = false;
    for (const auto& entry : windows_) {
      if (entry.second->IsVisible()) visible = true;
    }
    result->Success(flutter::EncodableValue(visible));
    return;
  }
  if (method == "setLocked") {
    locked_ = args != nullptr && MapBool(*args, "locked", locked_);
    for (auto& entry : windows_) {
      entry.second->SetLocked(locked_);
    }
    result->Success();
    return;
  }
  if (method == "setOpacity") {
    const int percent = args == nullptr
                            ? kMaxOpacityPercent
                            : MapInt(*args, "opacityPercent", kMaxOpacityPercent);
    opacity_percent_ = ClampOpacityPercent(percent);
    for (auto& entry : windows_) {
      entry.second->SetOpacity(opacity_percent_, true);
    }
    result->Success(flutter::EncodableValue(opacity_percent_));
    return;
  }
  if (method == "refresh") {
    for (auto& entry : windows_) {
      entry.second->Refresh();
    }
    result->Success();
    return;
  }
  result->NotImplemented();
}
