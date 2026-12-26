#ifndef RUNNER_WINDOWS_SHELL_ASSOC_HELPER_H_
#define RUNNER_WINDOWS_SHELL_ASSOC_HELPER_H_

// Windows 当前用户（HKCU）免提权文件关联与一级右键菜单「用墨海云笈打开」管理工具。
// 绝不修改 HKLM 或 UserChoice，不抢占 .json / .py 等扩展名的默认打开程序。
namespace windows_shell_assoc {

bool IsRegisteredForCurrentExe();
bool RegisterForCurrentExe();
bool Unregister();

}  // namespace windows_shell_assoc

#endif  // RUNNER_WINDOWS_SHELL_ASSOC_HELPER_H_
