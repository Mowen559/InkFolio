import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../engine/bridge/filesystem_path_resolver.dart';

/// 规则大字段外置与体积守卫
///
/// 1. 当 `icon` 为超过 64KB 的 `data:image/...;base64,...` 时自动解码落盘至 `hk_files/icons/`，
///    将数据库字段替换为 `hiker://files/icons/<sha256>.<ext>`，防止撑爆 Android CursorWindow；
/// 2. 当冗余导入快照 `sourceJson` 超过 512KB（非 DeepApp）时自动裁剪，避免双倍膨胀数据库。
class RuleMediaExternalizer {
  RuleMediaExternalizer._();

  static const int maxInlineIconBytes = 64 * 1024;
  static const int maxNonDeepAppSourceJsonChars = 512 * 1024;

  static final RegExp _dataImgReg = RegExp(
    r'^data:image\/([a-zA-Z0-9+.-]+);base64,(.+)$',
    caseSensitive: false,
    dotAll: true,
  );

  static Future<HikerRule> externalizeIfNeeded(
    HikerRule rule, {
    Directory? iconsDirOverride,
  }) async {
    var updated = rule;
    final rawIcon = (rule.icon ?? '').trim();
    if (rawIcon.length > maxInlineIconBytes && rawIcon.startsWith('data:image/')) {
      final m = _dataImgReg.firstMatch(rawIcon);
      if (m != null) {
        try {
          final extRaw = (m.group(1) ?? 'png').toLowerCase();
          final ext = extRaw == 'jpeg' ? 'jpg' : (extRaw.contains('svg') ? 'svg' : extRaw);
          final b64 = m.group(2)!.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(b64);
          final digest = sha256.convert(bytes).toString().substring(0, 24);
          final fileName = '$digest.$ext';

          Directory? iconsDir = iconsDirOverride;
          if (iconsDir == null) {
            final resolved = FilesystemPathResolver.resolveHikerFile('hiker://files/icons/$fileName');
            if (resolved != null) {
              iconsDir = resolved.parent;
            }
          }
          if (iconsDir != null) {
            if (!await iconsDir.exists()) {
              await iconsDir.create(recursive: true);
            }
            final target = File(p.join(iconsDir.path, fileName));
            if (!await target.exists()) {
              await target.writeAsBytes(bytes, flush: true);
            }
            updated = updated.copyWith(icon: 'hiker://files/icons/$fileName');
          }
        } catch (_) {}
      }
    }

    if (!updated.isDeepApp &&
        updated.sourceJson != null &&
        updated.sourceJson!.length > maxNonDeepAppSourceJsonChars) {
      updated = HikerRule(
        id: updated.id,
        title: updated.title,
        author: updated.author,
        version: updated.version,
        url: updated.url,
        colType: updated.colType,
        type: updated.type,
        className: updated.className,
        classUrl: updated.classUrl,
        findRule: updated.findRule,
        searchUrl: updated.searchUrl,
        searchFind: updated.searchFind,
        detailFindRule: updated.detailFindRule,
        sdetailFindRule: updated.sdetailFindRule,
        preRule: updated.preRule,
        pages: updated.pages,
        icon: updated.icon,
        group: updated.group,
        ua: updated.ua,
        sourceJson: null,
      );
    }
    return updated;
  }
}
