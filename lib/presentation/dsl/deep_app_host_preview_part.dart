part of 'deep_app_host_page.dart';

extension _DeepAppHostPreview on _DeepAppHostPageState {
  void _schedulePreviewAck() {
    if (widget.onPreviewStatus == null || _loading || _previewAckedEpoch == _executionEpoch) return;
    final epoch = _executionEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _executionEpoch || _loading || ModalRoute.of(context)?.isCurrent == false) return;
      _previewAckedEpoch = epoch;
      widget.onPreviewStatus?.call(_loadError == null ? 'rendered' : 'failed', _loadError);
    });
  }
}
