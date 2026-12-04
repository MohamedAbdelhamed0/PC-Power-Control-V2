#include "windows_settings.h"

#include <windows.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <string>

namespace windows_settings {
namespace {

constexpr wchar_t kSettingsKey[] = L"Software\\PC Power Control";
constexpr wchar_t kTrayValue[] = L"MinimizeToTray";

std::optional<std::wstring> StartupShortcut() {
  PWSTR folder = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Startup, KF_FLAG_CREATE, nullptr,
                                  &folder))) {
    return std::nullopt;
  }
  std::wstring shortcut = folder;
  CoTaskMemFree(folder);
  return shortcut + L"\\PC Power Control.lnk";
}

}  // namespace

std::optional<bool> LaunchAtSignIn() {
  const auto shortcut = StartupShortcut();
  if (!shortcut) return std::nullopt;
  if (GetFileAttributesW(shortcut->c_str()) != INVALID_FILE_ATTRIBUTES) {
    return true;
  }
  if (GetLastError() == ERROR_FILE_NOT_FOUND) return false;
  return std::nullopt;
}

bool SetLaunchAtSignIn(bool enabled) {
  const auto shortcut = StartupShortcut();
  if (!shortcut) return false;
  if (!enabled) {
    return DeleteFileW(shortcut->c_str()) ||
           GetLastError() == ERROR_FILE_NOT_FOUND;
  }

  std::wstring executable(32768, L'\0');
  const auto length = GetModuleFileNameW(
      nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (length == 0 || length == executable.size()) return false;
  executable.resize(length);
  const auto folder = executable.substr(0, executable.find_last_of(L"\\/") + 1);
  Microsoft::WRL::ComPtr<IShellLinkW> link;
  Microsoft::WRL::ComPtr<IPersistFile> file;
  return SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(link.GetAddressOf()))) &&
         SUCCEEDED(link->SetPath(executable.c_str())) &&
         SUCCEEDED(link->SetWorkingDirectory(folder.c_str())) &&
         SUCCEEDED(link.As(&file)) &&
         SUCCEEDED(file->Save(shortcut->c_str(), TRUE));
}

std::optional<bool> MinimizeToTray() {
  DWORD value = 0;
  DWORD size = sizeof(value);
  const auto result = RegGetValueW(HKEY_CURRENT_USER, kSettingsKey, kTrayValue,
                                   RRF_RT_REG_DWORD, nullptr, &value, &size);
  if (result == ERROR_FILE_NOT_FOUND || result == ERROR_PATH_NOT_FOUND) {
    return false;
  }
  if (result != ERROR_SUCCESS) return std::nullopt;
  return value != 0;
}

bool SetMinimizeToTray(bool enabled) {
  const DWORD value = enabled ? 1 : 0;
  return RegSetKeyValueW(HKEY_CURRENT_USER, kSettingsKey, kTrayValue, REG_DWORD,
                        &value, sizeof(value)) == ERROR_SUCCESS;
}

}  // namespace windows_settings
