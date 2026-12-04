#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <windowsx.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "windows_settings.h"

namespace {

constexpr UINT kTrayEvent = WM_APP + 1;
constexpr UINT kTrayIcon = 1;
constexpr UINT kOpenApp = 1;
constexpr UINT kExitApp = 2;

NOTIFYICONDATAW TrayIconData(HWND window) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = kTrayIcon;
  return icon;
}

std::optional<bool> IsElevated() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return std::nullopt;
  }
  TOKEN_ELEVATION elevation{};
  DWORD size = 0;
  const BOOL read = GetTokenInformation(token, TokenElevation, &elevation,
                                        sizeof(elevation), &size);
  CloseHandle(token);
  if (!read) {
    return std::nullopt;
  }
  return elevation.TokenIsElevated != 0;
}

// Returns a Windows error code, or ERROR_SUCCESS after the new process starts.
DWORD RestartElevated(HWND window) {
  std::wstring executable(32768, L'\0');
  const auto length = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length == executable.size()) {
    return GetLastError();
  }
  executable.resize(length);
  const auto folder = executable.substr(0, executable.find_last_of(L"\\/") + 1);
  SHELLEXECUTEINFOW launch{};
  launch.cbSize = sizeof(launch);
  launch.fMask = SEE_MASK_FLAG_NO_UI;
  launch.hwnd = window;
  launch.lpVerb = L"runas";
  launch.lpFile = executable.c_str();
  launch.lpDirectory = folder.c_str();
  launch.nShow = SW_SHOWNORMAL;
  return ShellExecuteExW(&launch) ? ERROR_SUCCESS : GetLastError();
}

}  // namespace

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
  minimize_to_tray_ = windows_settings::MinimizeToTray().value_or(false);
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  if (taskbar_created_) {
    ChangeWindowMessageFilterEx(GetHandle(), taskbar_created_, MSGFLT_ALLOW, nullptr);
  }
  ChangeWindowMessageFilterEx(GetHandle(), kTrayEvent, MSGFLT_ALLOW, nullptr);
  flutter::MethodChannel<> settings_channel(
      flutter_controller_->engine()->messenger(), "pc_power/windows_settings",
      &flutter::StandardMethodCodec::GetInstance());
  settings_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "hostingChanged") {
      const auto* hosting = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      if (!hosting) return result->Error("invalid_argument");
      hosting_ = *hosting;
      result->Success();
      return;
    }
    if (method == "getSettings") {
      const auto startup = windows_settings::LaunchAtSignIn();
      const auto tray = windows_settings::MinimizeToTray();
      if (startup && tray) {
        result->Success(flutter::EncodableValue(flutter::EncodableMap{
            {flutter::EncodableValue("launchAtSignIn"), flutter::EncodableValue(*startup)},
            {flutter::EncodableValue("minimizeToTray"), flutter::EncodableValue(*tray)},
        }));
      } else {
        result->Error("settings_unavailable");
      }
      return;
    }
    if (method != "setLaunchAtSignIn" && method != "setMinimizeToTray") {
      result->NotImplemented();
      return;
    }
    const auto* enabled = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
    if (!enabled) {
      result->Error("invalid_argument");
      return;
    }
    const bool saved = method == "setLaunchAtSignIn"
                           ? windows_settings::SetLaunchAtSignIn(*enabled)
                           : windows_settings::SetMinimizeToTray(*enabled);
    if (!saved) {
      result->Error("settings_write_failed");
      return;
    }
    if (method == "setMinimizeToTray") minimize_to_tray_ = *enabled;
    result->Success();
  });
  flutter::MethodChannel<> elevation_channel(
      flutter_controller_->engine()->messenger(), "pc_power/windows_elevation",
      &flutter::StandardMethodCodec::GetInstance());
  elevation_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "isElevated") {
      const auto elevated = IsElevated();
      if (elevated.has_value()) {
        result->Success(flutter::EncodableValue(*elevated));
      } else {
        result->Error("elevation_status_unavailable");
      }
    } else if (call.method_name() == "restartElevated") {
      const DWORD error = RestartElevated(GetHandle());
      if (error == ERROR_SUCCESS) {
        result->Success(flutter::EncodableValue(true));
        PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
      } else if (error == ERROR_CANCELLED) {
        result->Success(flutter::EncodableValue(false));
      } else {
        result->Error("elevation_launch_failed");
      }
    } else {
      result->NotImplemented();
    }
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
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

bool FlutterWindow::AddTrayIcon(HWND window) {
  auto icon = TrayIconData(window);
  icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  icon.uCallbackMessage = kTrayEvent;
  icon.hIcon = reinterpret_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_SHARED));
  wcscpy_s(icon.szTip, L"PC Power Control");
  if (!icon.hIcon || !Shell_NotifyIconW(NIM_ADD, &icon)) return false;
  icon.uVersion = NOTIFYICON_VERSION_4;
  if (!Shell_NotifyIconW(NIM_SETVERSION, &icon)) {
    Shell_NotifyIconW(NIM_DELETE, &icon);
    return false;
  }
  tray_window_ = window;
  return true;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_window_) return;
  auto icon = TrayIconData(tray_window_);
  Shell_NotifyIconW(NIM_DELETE, &icon);
  tray_window_ = nullptr;
}

void FlutterWindow::OpenFromTray(HWND window) {
  RemoveTrayIcon();
  ShowWindow(window, SW_SHOW);
  SetForegroundWindow(window);
}

void FlutterWindow::ShowTrayMenu(HWND window, LPARAM coordinates) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, kOpenApp, L"Open PC Power Control");
  SetMenuDefaultItem(menu, kOpenApp, FALSE);
  AppendMenuW(menu, MF_STRING, kExitApp, L"Exit");
  POINT position{GET_X_LPARAM(coordinates), GET_Y_LPARAM(coordinates)};
  if (position.x == -1 && position.y == -1) GetCursorPos(&position);
  SetForegroundWindow(window);
  const auto choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                     position.x, position.y, 0, window, nullptr);
  DestroyMenu(menu);
  PostMessageW(window, WM_NULL, 0, 0);
  if (choice == kOpenApp) {
    OpenFromTray(window);
  } else if (choice == kExitApp) {
    exit_requested_ = true;
    PostMessageW(window, WM_CLOSE, 0, 0);
  } else if (tray_window_) {
    auto icon = TrayIconData(window);
    Shell_NotifyIconW(NIM_SETFOCUS, &icon);
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE && hosting_ && !exit_requested_) {
    if (tray_window_ == hwnd || AddTrayIcon(hwnd)) {
      ShowWindow(hwnd, SW_HIDE);
    }
    return 0;
  }
  if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_MINIMIZE &&
      minimize_to_tray_ && AddTrayIcon(hwnd)) {
    ShowWindow(hwnd, SW_HIDE);
    return 0;
  }
  if (message == kTrayEvent && tray_window_ == hwnd && HIWORD(lparam) == kTrayIcon) {
    switch (LOWORD(lparam)) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
        OpenFromTray(hwnd);
        break;
      case WM_CONTEXTMENU:
        ShowTrayMenu(hwnd, wparam);
        break;
    }
    return 0;
  }
  if (taskbar_created_ && message == taskbar_created_ && tray_window_ == hwnd) {
    tray_window_ = nullptr;
    if (!AddTrayIcon(hwnd)) OpenFromTray(hwnd);
    return 0;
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
