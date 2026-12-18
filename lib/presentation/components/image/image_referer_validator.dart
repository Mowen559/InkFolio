/// HTTP Referer validation shared by comic and cached network image requests.
class ImageRefererValidator {
  const ImageRefererValidator._();

  static String? normalize(String? value) {
    final candidate = value?.trim() ?? '';
    if (candidate.isEmpty ||
        RegExp(r'[\r\n\u0000-\u001F\u007F]').hasMatch(candidate)) {
      return null;
    }
    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return uri.removeFragment().toString();
  }

  static void sanitize(Map<String, String> headers) {
    final keys =
        headers.keys.where((name) => name.toLowerCase() == 'referer').toList();
    if (keys.isEmpty) return;
    String? referer;
    for (final key in keys) {
      referer ??= normalize(headers[key]);
      headers.remove(key);
    }
    if (referer != null) headers['Referer'] = referer;
  }
}
