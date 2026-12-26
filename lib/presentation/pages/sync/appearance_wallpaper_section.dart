import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/config/app_directory_resolver.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/theme/dcskin_adapter.dart';
import '../../components/tv_focusable_card.dart';

/// 自定义背景壁纸设置卡片（支持本地选图持久化、模糊切换与一键清除）
class AppearanceWallpaperSection extends StatelessWidget {
  final AppearanceConfigService service;

  const AppearanceWallpaperSection({super.key, required this.service});

  static Future<String?> pickAndStoreWallpaper() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      dialogTitle: '选择自定义背景图片',
    );
    final srcPath = picked?.files.singleOrNull?.path?.trim() ?? '';
    if (srcPath.isEmpty) return null;
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) return null;

    final supportDir = await AppDirectoryResolver.resolveSupportDirectory();
    final wpDir = Directory(p.join(supportDir.path, 'wallpapers'));
    if (!await wpDir.exists()) {
      await wpDir.create(recursive: true);
    }

    final ext = p.extension(srcPath).trim().isNotEmpty ? p.extension(srcPath) : '.jpg';
    final destPath = p.join(wpDir.path, 'custom_bg_${DateTime.now().millisecondsSinceEpoch}$ext');
    await srcFile.copy(destPath);

    // 清理旧拷贝，避免重复积累
    try {
      await for (final ent in wpDir.list()) {
        if (ent is File && ent.path != destPath) {
          await ent.delete();
        }
      }
    } catch (_) {}

    await AppearanceConfigService.instance.setCustomBackgroundPath(destPath);
    return destPath;
  }

  /// 从本地壁纸采样代表性高饱和主题色并经 WCAG 归一化。
  static Future<Color?> extractAccentFromWallpaper(String filePath) async {
    try {
      final file = File(filePath.trim());
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 24, targetHeight: 24);
      final frame = await codec.getNextFrame();
      final bd = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (bd == null) return null;
      Color? best;
      var bestScore = -1.0;
      for (var i = 0; i + 3 < bd.lengthInBytes; i += 4) {
        final r = bd.getUint8(i);
        final g = bd.getUint8(i + 1);
        final b = bd.getUint8(i + 2);
        final c = Color.fromARGB(255, r, g, b);
        final hsl = HSLColor.fromColor(c);
        final score = hsl.saturation * (1.0 - (hsl.lightness - 0.5).abs() * 1.4);
        if (score > bestScore) {
          bestScore = score;
          best = c;
        }
      }
      return best == null ? null : DcSkinAdapter.normalizeContrastColor(best);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearWallpaper() async {
    final current = AppearanceConfigService.instance.customBackgroundPath.trim();
    await AppearanceConfigService.instance.setCustomBackgroundPath('');
    if (current.isNotEmpty) {
      try {
        final f = File(current);
        if (f.path.contains('wallpapers') && await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = service.accentColor;
    final hasBg = service.hasCustomBackground;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.03),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06),
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusable(
            borderRadius: BorderRadius.circular(18),
            scaleMultiplier: 1.01,
            onTap: () => pickAndStoreWallpaper(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      color: Color(0xFF22C55E),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.photo_library_rounded, color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('自定义背景', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                        Text(
                          hasBg ? '点击更换本地壁纸图片' : '选择相册或本地图片作为应用底图',
                          style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                  if (hasBg)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: clearWallpaper,
                      child: Text('清除', style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
                    ),
                  Text(
                    hasBg ? '已设置' : '未设置',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: hasBg ? accent : theme.hintColor,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
                ],
              ),
            ),
          ),
          if (hasBg) ...[
            Divider(height: 1, indent: 60, color: theme.dividerColor.withOpacity(0.45)),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 12, 4),
              child: Row(
                children: [
                  const SizedBox(width: 46),
                  Expanded(
                    child: Text(
                      '壁纸柔焦模糊',
                      style: TextStyle(fontSize: 13, color: theme.colorScheme.onSurface.withOpacity(0.85)),
                    ),
                  ),
                  Switch.adaptive(
                    value: service.customBackgroundBlur,
                    activeColor: accent,
                    onChanged: service.setCustomBackgroundBlur,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(60, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('壁纸暗度 · ${(service.wallpaperDim * 100).round()}%', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                      const Spacer(),
                      TextButton.icon(
                        style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)),
                        onPressed: () async {
                          final picked = await extractAccentFromWallpaper(service.customBackgroundPath);
                          if (picked != null) await service.setAccentColor(picked.value);
                        },
                        icon: Icon(Icons.colorize_rounded, size: 15, color: accent),
                        label: Text('以图取色', style: TextStyle(fontSize: 12, color: accent)),
                      ),
                    ],
                  ),
                  Slider.adaptive(
                    value: service.wallpaperDim.clamp(0.0, 0.75),
                    min: 0.0,
                    max: 0.75,
                    divisions: 15,
                    activeColor: accent,
                    onChanged: service.setWallpaperDim,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
