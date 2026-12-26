#include "windows_shell_assoc_helper.h"

#include <windows.h>
#include <shlobj.h>

#include <string>

namespace {

constexpr wchar_t kProgId[] = L"DeepCloud.Mobile";
constexpr wchar_t kAppExeKey[] = L"Software\\Classes\\Applications\\deepcloud_mobile.exe";
constexpr wchar_t kProgIdKey[] = L"Software\\Classes\\DeepCloud.Mobile";
constexpr wchar_t kMenuVerb[] = L"OpenWithDeepCloud";
constexpr wchar_t kMenuTitle[] = L"用墨海云笈打开";
constexpr wchar_t kAppDisplayName[] = L"墨海云笈";
constexpr wchar_t kBrowserDisplayName[] = L"墨海浏览器";
constexpr wchar_t kBrowserClientKey[] = L"Software\\Clients\\StartMenuInternet\\DeepCloudBrowser";
constexpr wchar_t kBrowserProgId[] = L"DeepCloud.Browser";
constexpr wchar_t kBrowserProgIdKey[] = L"Software\\Classes\\DeepCloud.Browser";
constexpr wchar_t kRegisteredAppsKey[] = L"Software\\RegisteredApplications";

// 仅墨海云笈自有专属格式写入 OpenWithProgids；通用格式只追加「打开方式」候选与一级右键菜单，绝不抢占默认打开方式。
constexpr const wchar_t* kOwnedExtensions[] = {
    L".hkzip",
    L".hiker",
    L".hkpkg",
    L".dcbackup",
    L".dcskin",
    L".dcapp",
    L".dcsnap",
};

constexpr const wchar_t* kSharedExtensions[] = {
    L".json",
    L".py",
    L".m3u",
    L".m3u8",
};

std::wstring GetCurrentExePath() {
  std::wstring buf(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len = GetModuleFileNameW(
        nullptr, buf.data(), static_cast<DWORD>(buf.size()));
    if (len == 0) return std::wstring();
    if (len < buf.size() - 1) {
      buf.resize(len);
      return buf;
    }
    buf.resize(buf.size() * 2);
    if (buf.size() > 32768) return std::wstring();
  }
}

bool SetRegStringValue(const std::wstring& subkey,
                       const wchar_t* value_name,
                       const std::wstring& data) {
  HKEY hkey = nullptr;
  const LONG created = RegCreateKeyExW(
      HKEY_CURRENT_USER, subkey.c_str(), 0, nullptr, 0, KEY_WRITE, nullptr,
      &hkey, nullptr);
  if (created != ERROR_SUCCESS || !hkey) return false;
  const DWORD bytes = static_cast<DWORD>((data.size() + 1) * sizeof(wchar_t));
  const LONG written = RegSetValueExW(
      hkey, value_name, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(data.c_str()), bytes);
  RegCloseKey(hkey);
  return written == ERROR_SUCCESS;
}

std::wstring ReadRegStringValue(const std::wstring& subkey,
                                const wchar_t* value_name) {
  HKEY hkey = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, KEY_READ, &hkey) !=
      ERROR_SUCCESS) {
    return std::wstring();
  }
  DWORD type = 0;
  DWORD bytes = 0;
  if (RegQueryValueExW(hkey, value_name, nullptr, &type, nullptr, &bytes) !=
          ERROR_SUCCESS ||
      type != REG_SZ || bytes < sizeof(wchar_t)) {
    RegCloseKey(hkey);
    return std::wstring();
  }
  std::wstring out(bytes / sizeof(wchar_t), L'\0');
  const LONG ok = RegQueryValueExW(
      hkey, value_name, nullptr, &type,
      reinterpret_cast<LPBYTE>(out.data()), &bytes);
  RegCloseKey(hkey);
  if (ok != ERROR_SUCCESS) return std::wstring();
  while (!out.empty() && out.back() == L'\0') out.pop_back();
  return out;
}

void DeleteRegValueSafe(const std::wstring& subkey, const wchar_t* value_name) {
  HKEY hkey = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, KEY_SET_VALUE,
                    &hkey) == ERROR_SUCCESS) {
    RegDeleteValueW(hkey, value_name);
    RegCloseKey(hkey);
  }
}

void NotifyShellAssocChanged() {
  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
}

}  // namespace

namespace windows_shell_assoc {

bool IsRegisteredForCurrentExe() {
  const std::wstring exe = GetCurrentExePath();
  if (exe.empty()) return false;
  const std::wstring expected_cmd = L"\"" + exe + L"\" \"%1\"";
  const std::wstring cmd = ReadRegStringValue(
      std::wstring(L"Software\\Classes\\SystemFileAssociations\\.json\\shell\\") +
          kMenuVerb + L"\\command",
      nullptr);
  const std::wstring browser_cmd = ReadRegStringValue(
      std::wstring(kBrowserClientKey) + L"\\shell\\open\\command",
      nullptr);
  // 若旧版本曾为通用格式写入 OpenWithProgids，则触发一次自愈刷新将其移除。
  HKEY hkey = nullptr;
  bool has_legacy_shared_progid = false;
  if (RegOpenKeyExW(HKEY_CURRENT_USER,
                    L"Software\\Classes\\.json\\OpenWithProgids",
                    0, KEY_READ, &hkey) == ERROR_SUCCESS) {
    DWORD type = 0;
    if (RegQueryValueExW(hkey, kProgId, nullptr, &type, nullptr, nullptr) ==
        ERROR_SUCCESS) {
      has_legacy_shared_progid = true;
    }
    RegCloseKey(hkey);
  }
  return !has_legacy_shared_progid &&
         _wcsicmp(cmd.c_str(), expected_cmd.c_str()) == 0 &&
         _wcsicmp(browser_cmd.c_str(), expected_cmd.c_str()) == 0;
}

bool RegisterForCurrentExe() {
  const std::wstring exe = GetCurrentExePath();
  if (exe.empty()) return false;
  const std::wstring cmd = L"\"" + exe + L"\" \"%1\"";
  const std::wstring icon = L"\"" + exe + L"\",0";

  bool ok = true;
  ok &= SetRegStringValue(kAppExeKey, L"FriendlyAppName", kAppDisplayName);
  ok &= SetRegStringValue(std::wstring(kAppExeKey) + L"\\DefaultIcon", nullptr, icon);
  ok &= SetRegStringValue(std::wstring(kAppExeKey) + L"\\shell\\open\\command", nullptr, cmd);

  ok &= SetRegStringValue(kProgIdKey, nullptr, kAppDisplayName);
  ok &= SetRegStringValue(std::wstring(kProgIdKey) + L"\\DefaultIcon", nullptr, icon);
  ok &= SetRegStringValue(std::wstring(kProgIdKey) + L"\\shell\\open\\command", nullptr, cmd);

  // 可选浏览器注册（仅登记到 Windows「默认应用 → Web 浏览器」候选列表，绝不修改 UserChoice 抢占默认浏览器）。
  ok &= SetRegStringValue(kBrowserProgIdKey, nullptr, kBrowserDisplayName);
  ok &= SetRegStringValue(std::wstring(kBrowserProgIdKey) + L"\\DefaultIcon", nullptr, icon);
  ok &= SetRegStringValue(std::wstring(kBrowserProgIdKey) + L"\\shell\\open\\command", nullptr, cmd);
  ok &= SetRegStringValue(kBrowserClientKey, nullptr, kBrowserDisplayName);
  ok &= SetRegStringValue(std::wstring(kBrowserClientKey) + L"\\DefaultIcon", nullptr, icon);
  ok &= SetRegStringValue(std::wstring(kBrowserClientKey) + L"\\shell\\open\\command", nullptr, cmd);
  const std::wstring cap_key = std::wstring(kBrowserClientKey) + L"\\Capabilities";
  ok &= SetRegStringValue(cap_key, L"ApplicationName", kBrowserDisplayName);
  ok &= SetRegStringValue(cap_key, L"ApplicationDescription", L"墨海云笈内置轻量网络浏览器");
  ok &= SetRegStringValue(cap_key + L"\\URLAssociations", L"http", kBrowserProgId);
  ok &= SetRegStringValue(cap_key + L"\\URLAssociations", L"https", kBrowserProgId);
  ok &= SetRegStringValue(kRegisteredAppsKey, L"DeepCloudBrowser", cap_key);

  auto register_menu = [&](const wchar_t* ext) {
    const std::wstring supported_key =
        std::wstring(kAppExeKey) + L"\\SupportedTypes";
    ok &= SetRegStringValue(supported_key, ext, L"");

    const std::wstring menu_key =
        std::wstring(L"Software\\Classes\\SystemFileAssociations\\") + ext +
        L"\\shell\\" + kMenuVerb;
    ok &= SetRegStringValue(menu_key, nullptr, kMenuTitle);
    ok &= SetRegStringValue(menu_key, L"Icon", icon);
    ok &= SetRegStringValue(menu_key + L"\\command", nullptr, cmd);
  };

  for (const wchar_t* ext : kOwnedExtensions) {
    register_menu(ext);
    const std::wstring open_with_key =
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithProgids";
    ok &= SetRegStringValue(open_with_key, kProgId, L"");
  }

  for (const wchar_t* ext : kSharedExtensions) {
    register_menu(ext);
    // 清理可能由旧版本写入的通用格式 OpenWithProgids，确保绝不抢占默认打开方式。
    DeleteRegValueSafe(
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithProgids",
        kProgId);
  }

  NotifyShellAssocChanged();
  return ok;
}

bool Unregister() {
  RegDeleteTreeW(HKEY_CURRENT_USER, kAppExeKey);
  RegDeleteTreeW(HKEY_CURRENT_USER, kProgIdKey);
  RegDeleteTreeW(HKEY_CURRENT_USER, kBrowserProgIdKey);
  RegDeleteTreeW(HKEY_CURRENT_USER, kBrowserClientKey);
  DeleteRegValueSafe(kRegisteredAppsKey, L"DeepCloudBrowser");
  auto clean_ext = [](const wchar_t* ext) {
    DeleteRegValueSafe(
        std::wstring(L"Software\\Classes\\") + ext + L"\\OpenWithProgids",
        kProgId);
    const std::wstring menu_key =
        std::wstring(L"Software\\Classes\\SystemFileAssociations\\") + ext +
        L"\\shell\\" + kMenuVerb;
    RegDeleteTreeW(HKEY_CURRENT_USER, menu_key.c_str());
  };
  for (const wchar_t* ext : kOwnedExtensions) clean_ext(ext);
  for (const wchar_t* ext : kSharedExtensions) clean_ext(ext);
  NotifyShellAssocChanged();
  return true;
}

}  // namespace windows_shell_assoc
