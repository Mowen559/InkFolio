import '../contribution_models.dart';
import '../contribution_registry.dart';

/// 将宿主既有内置播放器与阅读器登记为 ViewerRegistry 的默认兜底项
class BuiltinViewersRegistrar {
  BuiltinViewersRegistrar._();

  static void registerDefaults(
    ContributionRegistry registry, {
    Future<bool> Function(ViewerOpenContext ctx)? onVideo,
    Future<bool> Function(ViewerOpenContext ctx)? onAudio,
    Future<bool> Function(ViewerOpenContext ctx)? onImage,
    Future<bool> Function(ViewerOpenContext ctx)? onPdf,
    Future<bool> Function(ViewerOpenContext ctx)? onNovel,
    Future<bool> Function(ViewerOpenContext ctx)? onComic,
    Future<bool> Function(ViewerOpenContext ctx)? onText,
    Future<bool> Function(ViewerOpenContext ctx)? onSystem,
  }) {
    final entries = <ContributedViewerDescriptor>[
      ContributedViewerDescriptor(
        id: 'builtin:video',
        providerId: 'builtin',
        title: '内置高清视频播放器',
        kind: ViewerKind.video,
        carrier: ViewerCarrier.builtin,
        extensions: const ['mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'rm', 'rmvb', 'ts', 'm3u8'],
        priority: 10,
        onDispatch: onVideo,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:audio',
        providerId: 'builtin',
        title: '内置黑胶音频播放器',
        kind: ViewerKind.audio,
        carrier: ViewerCarrier.builtin,
        extensions: const ['mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'opus'],
        priority: 10,
        onDispatch: onAudio,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:image',
        providerId: 'builtin',
        title: '内置图片查看器',
        kind: ViewerKind.image,
        carrier: ViewerCarrier.builtin,
        extensions: const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg', 'ico', 'avif'],
        priority: 10,
        onDispatch: onImage,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:pdf',
        providerId: 'builtin',
        title: '内置 PDF 阅读器',
        kind: ViewerKind.document,
        carrier: ViewerCarrier.builtin,
        extensions: const ['pdf'],
        priority: 10,
        onDispatch: onPdf,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:novel',
        providerId: 'builtin',
        title: '内置小说阅读器',
        kind: ViewerKind.novel,
        carrier: ViewerCarrier.builtin,
        extensions: const ['epub', 'mobi', 'azw3', 'azw'],
        priority: 10,
        onDispatch: onNovel,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:comic',
        providerId: 'builtin',
        title: '内置漫画阅读器',
        kind: ViewerKind.comic,
        carrier: ViewerCarrier.builtin,
        extensions: const ['cbz', 'cbr'],
        priority: 10,
        onDispatch: onComic,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:text',
        providerId: 'builtin',
        title: '内置文本与源码查看器',
        kind: ViewerKind.text,
        carrier: ViewerCarrier.builtin,
        extensions: const ['txt', 'md', 'log', 'json', 'xml', 'yaml', 'yml', 'py', 'js', 'ts', '*'],
        priority: 5,
        onDispatch: onText,
      ),
      ContributedViewerDescriptor(
        id: 'builtin:system',
        providerId: 'builtin',
        title: '系统默认程序',
        kind: ViewerKind.custom,
        carrier: ViewerCarrier.builtin,
        extensions: const ['*'],
        priority: 1,
        onDispatch: onSystem,
      ),
    ];

    for (final item in entries) {
      registry.viewers.register(item);
    }
  }
}
