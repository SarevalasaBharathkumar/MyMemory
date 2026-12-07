import 'package:url_launcher/url_launcher.dart';

/// Opens a link outside the app. Android hands it to the app that owns that
/// address (Instagram, YouTube, Maps ...) or to the browser otherwise.
Future<bool> safeLaunchUrl(String? href) async {
  if (href == null || href.trim().isEmpty) return false;
  var text = href.trim();
  // url_launcher cannot open a link without a scheme.
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:').hasMatch(text)) {
    text = 'https://$text';
  }
  final uri = Uri.tryParse(text);
  if (uri == null) return false;
  try {
    // No canLaunchUrl check: on Android 11+ it wrongly says "no" for web links.
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return true;
  } catch (_) {}
  try {
    return await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
  } catch (_) {
    return false;
  }
}

Future<bool> Function(String? href) editorLaunchUrl = safeLaunchUrl;
