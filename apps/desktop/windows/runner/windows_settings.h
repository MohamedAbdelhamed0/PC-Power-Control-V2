#ifndef RUNNER_WINDOWS_SETTINGS_H_
#define RUNNER_WINDOWS_SETTINGS_H_

#include <optional>

namespace windows_settings {

std::optional<bool> LaunchAtSignIn();
bool SetLaunchAtSignIn(bool enabled);
std::optional<bool> MinimizeToTray();
bool SetMinimizeToTray(bool enabled);

}  // namespace windows_settings

#endif  // RUNNER_WINDOWS_SETTINGS_H_
