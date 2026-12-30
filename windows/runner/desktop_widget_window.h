#ifndef RUNNER_DESKTOP_WIDGET_WINDOW_H_
#define RUNNER_DESKTOP_WIDGET_WINDOW_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_engine.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>

// One frameless, always-on-top desktop floating widget window.
// hosting its own Flutter engine running the `desktopWidgetMain` entrypoint.
//
// The window has an independent Win32 window class and WndProc (the main
// Win32Window class owns its class registration and must not be reused). It
// speaks to its Flutter engine on `com.dayspark.app/desktop_widget` and
// reports user actions back to the main engine through the callback set by
// [DesktopWidgetManager].
class DesktopWidgetWindow {
 public:
  DesktopWidgetWindow(std::string id);
  ~DesktopWidgetWindow();

  DesktopWidgetWindow(const DesktopWidgetWindow&) = delete;
  DesktopWidgetWindow& operator=(const DesktopWidgetWindow&) = delete;

  void set_notify_host(
      std::function<void(const std::string&, flutter::EncodableMap)> callback) {
    notify_host_ = std::move(callback);
  }
  void set_on_opacity_changed(
      std::function<void(const std::string&, int, bool)> callback) {
    on_opacity_changed_ = std::move(callback);
  }

  const std::string& id() const { return id_; }
  bool always_on_top() const { return always_on_top_; }
  bool locked() const { return locked_; }
  int opacity_percent() const { return opacity_percent_; }

  // Creates the window + engine on first call, then positions and shows it.
  // Geometry is in logical (96-DPI) pixels.
  bool ShowAt(double x, double y, double width, double height,
              bool always_on_top, bool locked);
  void Hide();
  bool IsVisible() const;
  void SetAlwaysOnTop(bool value, bool notify_host);
  void SetLocked(bool locked);
  void SetOpacity(int percent, bool notify_widget);
  void Refresh();

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam);

 private:
  LRESULT MessageHandler(HWND window, UINT message, WPARAM wparam,
                         LPARAM lparam);
  bool CreateWindowAndEngine();
  void LayoutChild();
  void ApplyOpacity();
  void ReportBounds();
  void CloseFromUi();
  void StartDrag();
  void StartResize(const std::string& edge);
  void OnWidgetCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void InvokeWidget(const std::string& method, flutter::EncodableMap args);
  void SendState();
  void NotifyHost(const std::string& method, flutter::EncodableMap args);

  std::string id_;
  HWND hwnd_ = nullptr;
  HWND view_hwnd_ = nullptr;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      widget_channel_;
  std::function<void(const std::string&, flutter::EncodableMap)> notify_host_;
  std::function<void(const std::string&, int, bool)> on_opacity_changed_;

  double x_ = 0;
  double y_ = 0;
  double width_ = 320;
  double height_ = 420;
  bool always_on_top_ = true;
  bool locked_ = false;
  bool visible_ = false;
  int opacity_percent_ = 100;
  UINT dpi_ = 96;
};

// Main-engine bridge for the desktop floating widget.
//
// Registered from FlutterWindow::OnCreate on the main engine's messenger
// (`com.dayspark.app/desktop_widget_host`). The Dart side asks it to show or
// hide the floating window, forwards privacy-lock state and refreshes, and
// receives geometry / close / open-main events from the widget engine.
class DesktopWidgetManager {
 public:
  static void Initialize(flutter::FlutterEngine* main_engine);
  static void Shutdown();

  DesktopWidgetManager(const DesktopWidgetManager&) = delete;
  DesktopWidgetManager& operator=(const DesktopWidgetManager&) = delete;

 private:
  DesktopWidgetManager();
  ~DesktopWidgetManager();

  static DesktopWidgetManager* instance_;

  void OnHostCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void ApplyOpacityFromWidget(const std::string& source_id, int percent,
                              bool persist);
  void NotifyHost(const std::string& method, flutter::EncodableMap args);
  void HideAll();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      host_channel_;
  std::map<std::string, std::unique_ptr<DesktopWidgetWindow>> windows_;
  bool locked_ = false;
  int opacity_percent_ = 100;
};

#endif  // RUNNER_DESKTOP_WIDGET_WINDOW_H_
