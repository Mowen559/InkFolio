import 'package:flutter/material.dart';

/// Pointer shortcuts; remote users select thumbnails without duplicate focus stops.
class HeroPointerArrows extends StatelessWidget {
  final double top;
  final VoidCallback onPrevious, onNext;
  const HeroPointerArrows(
      {super.key,
      required this.top,
      required this.onPrevious,
      required this.onNext});
  @override
  Widget build(BuildContext context) => Positioned(
      right: 22,
      top: top,
      child: Container(
          decoration: BoxDecoration(
              color: Colors.black.withOpacity(.42),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(.2))),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
                onTap: onPrevious,
                child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.chevron_left_rounded,
                        color: Colors.white, size: 20))),
            Container(
                width: 1, height: 12, color: Colors.white.withOpacity(.22)),
            GestureDetector(
                onTap: onNext,
                child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.chevron_right_rounded,
                        color: Colors.white, size: 20))),
          ])));
}
