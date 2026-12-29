#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// The toast activator CLSID registered by flutter_local_notifications_windows
// (WindowsInitializationSettings.guid in notification_service.dart). The
// plugin writes AppUserModelId\com.dayspark.app\CustomActivator and registers
// the COM class object only while it is running. Windows needs LocalServer32
// to cold-start the exe when the user clicks a toast after the app exited.
constexpr wchar_t kToastActivatorClsid[] =
    L"{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}";

// Writes HKCU\Software\Classes\CLSID\<clsid>\LocalServer32 pointing at this
// exe. Runs on every start so unpackaged (portable) builds register too.
void RegisterToastActivator() {
  wchar_t exe_path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return;
  }

  std::wstring key_path = std::wstring(L"Software\\Classes\\CLSID\\") +
                          kToastActivatorClsid + L"\\LocalServer32";
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, key_path.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }

  // The quoted path plus the launch flag lets the runner (and later Dart)
  // tell a toast cold start from a normal launch.
  std::wstring command = L"\"" + std::wstring(exe_path) +
                         L"\" -ToastActivated";
  ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                   reinterpret_cast<const BYTE*>(command.c_str()),
                   static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  ::RegCloseKey(key);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  RegisterToastActivator();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Opt-in switch for automated UIA inspection (maps Semantics(identifier:)
  // to AutomationId). Disabled by default to preserve normal runtime behavior.
  constexpr DWORD kAccessibilityModeBufferSize = 32;
  wchar_t accessibility_mode[kAccessibilityModeBufferSize];
  const DWORD accessibility_mode_length = ::GetEnvironmentVariableW(
      L"DAYSPARK_WINDOWS_ACCESSIBILITY", accessibility_mode,
      kAccessibilityModeBufferSize);
  if (accessibility_mode_length > 0 &&
      accessibility_mode_length < kAccessibilityModeBufferSize &&
      std::wstring(accessibility_mode, accessibility_mode_length) ==
          L"ia2-ex") {
    project.set_accessibility_mode(flutter::AccessibilityMode::IAccessibleEx);
  }

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"calendar_todo_app", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
