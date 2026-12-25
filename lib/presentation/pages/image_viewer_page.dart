import 'package:flutter/material.dart';
import '../components/hiker_image.dart';

/// 内置图片查看页：用于图片帖/图集/轮播图片条目的点击预览。
///
/// 支持 url@image=.js:... 解密后缀（复用 HikerImage 的解密通道）与捏合缩放。
class ImageViewerPage extends StatelessWidget {
  final String imageUrl;
  final String title;

  const ImageViewerPage({super.key, required this.imageUrl, this.title = ''});

  static Future<void> open(BuildContext context,
      {required String url, String title = ''}) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImageViewerPage(imageUrl: url, title: title),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          title.isNotEmpty ? title : '查看图片',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : screen.width;
          final h = constraints.maxHeight.isFinite && constraints.maxHeight > 0
              ? constraints.maxHeight
              : screen.height;
          return InteractiveViewer(
            minScale: 0.8,
            maxScale: 5,
            child: Center(
              child: HikerImage(
                imageUrl: imageUrl,
                width: w,
                height: h,
                fit: BoxFit.contain,
                placeholder: const SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
