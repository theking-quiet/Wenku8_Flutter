import 'package:url_launcher/url_launcher.dart';

/// 词典页（dictionary_sheet/dictionary_store）在分叉时已按用户决定删掉，
/// 这里不再导出它们；查词仍走下方基于 url_launcher 的外部打开。
export 'reader_text_picker.dart';

Uri? readerDictionaryUri(String selectedText) {
  final query = selectedText.trim();
  return query.isEmpty
      ? null
      : Uri.https('dict.youdao.com', '/search', {'q': query});
}

/// Uses the installed browser capability; a rejected launch stays a failure.
Future<bool> launchReaderDictionary(
  String selectedText, {
  Future<bool> Function(LaunchMode mode)? supports,
  Future<bool> Function(Uri uri, LaunchMode mode)? launch,
}) async {
  final uri = readerDictionaryUri(selectedText);
  if (uri == null) return false;
  final embedded = await (supports ?? supportsLaunchMode)(
    LaunchMode.inAppBrowserView,
  );
  final mode = embedded
      ? LaunchMode.inAppBrowserView
      : LaunchMode.externalApplication;
  final open =
      launch ??
      ((Uri target, LaunchMode selectedMode) =>
          launchUrl(target, mode: selectedMode));
  return open(uri, mode);
}
