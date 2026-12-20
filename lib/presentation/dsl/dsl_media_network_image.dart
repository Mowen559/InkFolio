import 'package:flutter/material.dart';
import '../components/hiker_image.dart';

Widget buildDslNetworkOrPlaceholderImage(
  String src, {
  double ratio = 16 / 9,
  int memCacheWidth = 480,
  String? fallbackReferer,
}) {
  if (src.trim().isEmpty) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E2436), Color(0xFF121622)],
        ),
      ),
      alignment: Alignment.center,
      child: const Icon(Icons.movie_filter_rounded,
          size: 28, color: Colors.white38),
    );
  }
  return HikerImage(
    imageUrl: HikerImageUrl.promoteToUltraHd(src),
    fit: BoxFit.cover,
    fallbackReferer: fallbackReferer,
  );
}
