import 'package:flutter/material.dart';
import '../hiker_image.dart';

/// 拟真黑胶唱机大转盘与机械唱针组件 (VinylTurntable)
class VinylTurntable extends StatefulWidget {
  final bool isPlaying;
  final String? coverUrl;
  final double size;

  const VinylTurntable({
    super.key,
    required this.isPlaying,
    this.coverUrl,
    this.size = 280,
  });

  @override
  State<VinylTurntable> createState() => _VinylTurntableState();
}

class _VinylTurntableState extends State<VinylTurntable>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _discController;
  late final AnimationController _needleController;
  late final Animation<double> _needleAngle;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _discController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );

    _needleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    // 唱针旋转角度: 0.22 弧度 (约 13° 落在黑胶音轨上) <-> 0.52 弧度 (约 30° 顺时针抬起离开唱片)
    _needleAngle = Tween<double>(begin: 0.52, end: 0.22).animate(
      CurvedAnimation(parent: _needleController, curve: Curves.easeInOut),
    );

    if (widget.isPlaying) {
      _discController.repeat();
      _needleController.forward();
    }
  }

  @override
  void didUpdateWidget(VinylTurntable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        if (!_discController.isAnimating) _discController.repeat();
        _needleController.forward();
      } else {
        _discController.stop();
        _needleController.reverse();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (_appResumed && widget.isPlaying) {
      if (!_discController.isAnimating) _discController.repeat();
    } else if (_discController.isAnimating) {
      _discController.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discController.dispose();
    _needleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final discSize = widget.size;
    final needleWidth = discSize * 0.32;
    final needleHeight = discSize * 0.52;

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: discSize + 30,
          height: discSize + 40,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              // 1. 黑胶底座外圈发光投影
              Container(
                width: discSize,
                height: discSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.4),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
              ),

              // 2. 旋转黑胶唱盘主体（独立重绘层避免污染外围背景）
              RepaintBoundary(
                child: RotationTransition(
                  turns: _discController,
                  child: _buildVinylDisc(discSize, theme),
                ),
              ),

              // 3. 拟物机械唱针 (固定在唱盘右上角顶端并旋转落地)
              Positioned(
                top: -12,
                right: discSize * 0.16,
                child: AnimatedBuilder(
                  animation: _needleAngle,
                  builder: (context, child) {
                    return Transform(
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.001)
                        ..rotateZ(_needleAngle.value),
                      alignment: Alignment.topCenter,
                      child: child,
                    );
                  },
                  child: _buildTonearm(needleWidth, needleHeight, theme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVinylDisc(double size, ThemeData theme) {
    final centerCoverSize = size * 0.62;
    final centerCoreSize = size * 0.16;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF111111),
        border: Border.all(color: const Color(0xFF262626), width: 7),
        gradient: const RadialGradient(
          colors: [
            Color(0xFF141414),
            Color(0xFF090909),
            Color(0xFF181818),
            Color(0xFF0F0F0F),
          ],
          stops: [0.3, 0.6, 0.85, 1.0],
        ),
      ),
      child: Center(
        child: Container(
          width: centerCoverSize,
          height: centerCoverSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFF222222), width: 3),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.6),
                blurRadius: 10,
              ),
            ],
          ),
          child: ClipOval(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (widget.coverUrl != null && widget.coverUrl!.isNotEmpty)
                  HikerImage(
                    imageUrl: widget.coverUrl!,
                    fit: BoxFit.cover,
                    placeholder: _buildPlaceholder(theme),
                    errorWidget: _buildPlaceholder(theme),
                  )
                else
                  _buildPlaceholder(theme),

                // 中心金属轴孔
                Center(
                  child: Container(
                    width: centerCoreSize,
                    height: centerCoreSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF1C1C1E),
                      border: Border.all(
                        color: theme.colorScheme.primary.withOpacity(0.7),
                        width: 2.5,
                      ),
                    ),
                    child: Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholder(ThemeData theme) {
    return Container(
      color: theme.colorScheme.primaryContainer,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: widget.size * 0.22,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildTonearm(double width, double height, ThemeData theme) {
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          // 顶部基座轴承
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF4A4A4A),
              border: Border.all(color: const Color(0xFFCCCCCC), width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.3),
                  blurRadius: 4,
                ),
              ],
            ),
          ),
          // 唱臂金属杆
          Positioned(
            top: 14,
            left: width * 0.45,
            child: Container(
              width: 4,
              height: height * 0.75,
              decoration: BoxDecoration(
                color: const Color(0xFFDDDDDD),
                borderRadius: BorderRadius.circular(2),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black38,
                    blurRadius: 2,
                    offset: Offset(1, 1),
                  ),
                ],
              ),
            ),
          ),
          // 底部唱头与拾音器
          Positioned(
            bottom: 2,
            left: width * 0.35,
            child: Container(
              width: 16,
              height: 24,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(3),
                boxShadow: const [
                  BoxShadow(color: Colors.black45, blurRadius: 4),
                ],
              ),
              child: Center(
                child: Container(
                  width: 3,
                  height: 12,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
