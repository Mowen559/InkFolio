/// 跨端同步与归档导出/导入时的本机设备私有键过滤器
///
/// 确保认证凭据、设备私钥/指纹及同步游标等本机专有状态绝不通过
/// WebDAV 快照、增量包或 `.dcbackup` 归档泄露或被它端覆盖清空。
class SyncStorageFilter {
  SyncStorageFilter._();

  static const Set<String> localOnlyExactKeys = {
    'cloud_token',
    'cloud_refresh_token',
    'cloud_user_info',
    'cloud_ever_logged_in',
    'bound_rule_repo_url',
    'cloud_device_id',
    'cloud_device_ec_keypair',
    'cloud_device_hardware_id',
    'sys_device_id',
    'sysUa',
    'sys_webdav_config',
    'sys_webdav_sync_state',
    'sys_last_sync_timestamp',
    'sys_last_push_timestamp',
    'sys_last_pull_timestamp',
    'sys_appearance_config_v1',
    'sys_installed_skins_v1',
    '__system_active_rule_id__',
    '__hiker_native_java_compatibility__',
    '__hiker_android_rhino_mode__',
  };

  static const List<String> localOnlyPrefixes = [
    '__hiker_rule_rhino_mode__:',
    'cloud_device_',
    'cloud_sync_',
    'last_delta_sync_',
    'sys_domain_sync_',
    'sys_webdav_',
    'sys_hiker_webdav_',
    'sys_last_',
    'play_pos:',
    'danmaku_match_cache_v1:',
    'lyric_match_cache_v1:',
    '__rule_cache__',
    'app_update_',
  ];

  /// 已被 WebDAV V2 专用域拆解并做逐条合并的存储键（避免通配 KV 覆盖整数组）
  static const Set<String> domainManagedStorageKeys = {
    'dsl_toolkit_resources_v1',
    'dsl_toolkit_resource_packs_v1',
    'sys_capability_bases_v1',
  };

  /// 是否属于独立断点续播进度域（允许通过 WebDAV V2 play_progress 同步，但不混入通用 KV）
  static bool isPlayProgressKey(String rawKey) => rawKey.trim().startsWith('play_pos:');

  /// 判断 `hk_storage` 键是否属于本机私有状态（禁止跨端导出与导入覆盖）
  static bool isLocalOnlyStorageKey(String rawKey) {
    final key = rawKey.trim();
    if (key.isEmpty) return true;
    if (localOnlyExactKeys.contains(key)) return true;
    for (final prefix in localOnlyPrefixes) {
      if (key.startsWith(prefix)) return true;
    }
    return false;
  }
}
