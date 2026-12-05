// 阅读 · 书源联网与下载流程（book_source_client.dart）
//
// 由网页版 sources.js v1.2.0 直译：buildRequest / fetchPage / decodeHtml /
// searchSource / searchAll / fetchBookInfo / fetchToc / fetchChapterText /
// assembleTxt / downloadBook / downloadFile / pickFileLink，
// 以及 detectFormat / isSupportedFileUrl / pickFileLink 的调用方。
//
// 平台差异（与网页版不同，重测时注意）：
//  - 网页版是 WKWebView 里的 fetch，受 CORS 限制（只有返回
//    Access-Control-Allow-Origin 的源能直接用）；Dart 侧用 dart:io 的
//    HttpClient，不受 CORS 限制——跨域表现与网页版不同，需在真机上重测
//    各源（尤其是之前因无 CORS 头而下不了的 Gutenberg 书文件）。
//  - GBK 解码用 enough_convert 的 GbkCodec（pub.dev 已核实：
//    enough_convert ^1.6.0，`const GbkCodec(allowInvalid: true)`，
//    MPL-2.0）。其 GBK 映射表与浏览器 TextDecoder('gbk') 在极少数
//    生僻字上可能有出入，可接受。
//  - 相对链接：html 包不像 DOMParser 那样自动处理 base，调用方取到
//    href/src 后都必须自己 absUrl（本文件各处已这样做）。
//  - 超时、HTTP 状态、大小上限的语义与 sources.js 一致（20 秒 / 8MB
//    页面 / 200MB 文件）；JS 里被吞掉的求值错误在这里同样被吞掉，
//    只有 JS 规则错误（JsRuleError）会重抛。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_convert/enough_convert.dart';
import 'package:html/dom.dart' as html;

import '../catalog.dart';
import '../local_books.dart';
import 'book_source.dart';
import 'rule_engine.dart';

/// 搜索 / 详情页上限（与 Legado 一致）。
const pageMaxBytes = 8 * 1024 * 1024;

/// 下载文件上限（与本机导入上限一致）。
const fileMaxBytes = 200 * 1024 * 1024;

/// 一本书（搜索结果 + 详情）。字段可变，与 sources.js 里 book 对象
/// 被 fetchBookInfo 原地改写的做法一致。
class SourceBook {
  SourceBook({
    required this.title,
    required this.author,
    required this.intro,
    required this.kind,
    required this.lastChapter,
    required this.bookUrl,
    required this.coverUrl,
    required this.format,
    required this.sourceId,
    required this.sourceName,
    this.tocUrl = '',
    this.downloadUrl,
    this.downloadFormat,
    this.downloadUrls,
  });

  String title;
  String author;
  String intro;
  String kind;
  String lastChapter;
  String bookUrl;
  String coverUrl;
  String? format;
  String sourceId;
  String sourceName;

  /// 详情页取到的目录地址。
  String tocUrl;

  /// bookUrl 本身就是直接文件链接时，详情就是它。
  String? downloadUrl;
  String? downloadFormat;

  /// 详情页规则取到的直接下载链接（可能多个）。
  List<String>? downloadUrls;
}

class ChapterRef {
  const ChapterRef({required this.name, required this.url});
  final String name;
  final String url;
}

class FetchedPage {
  const FetchedPage({
    required this.url,
    required this.text,
    required this.json,
    required this.contentType,
  });
  final String url;
  final String text;
  final dynamic json;
  final String contentType;
}

class DownloadedBook {
  const DownloadedBook({
    required this.format,
    required this.filename,
    required this.buffer,
    required this.assembled,
    required this.sourceName,
    this.chapters,
    this.failed,
  });

  /// 'epub' 或 'txt'。
  final String format;
  final String filename;

  /// EPUB：原站字节原样；TXT：按章节拼成的 UTF-8 文本。
  final Uint8List buffer;

  /// true = 章节源拼成的 TXT；false = 文件源字节原样下载。
  final bool assembled;
  final String sourceName;
  final int? chapters;
  final int? failed;
}

/// 一个源的一次搜索结果（含错误时 items 为空）。
class SourceSearchGroup {
  const SourceSearchGroup({
    required this.source,
    required this.items,
    required this.error,
  });
  final BookSource source;
  final List<SourceBook> items;
  final String error;
}

/* ================= 联网 ================= */

final HttpClient _httpClient = HttpClient()
  ..connectionTimeout = const Duration(seconds: 20);

String _fetchErrorMessage(Object error) {
  if (error is TimeoutException) return '请求超时';
  if (error is SocketException) return error.message;
  if (error is HttpException) return error.message;
  if (error is FormatException) return error.message;
  return '网络不通或该源不允许跨域访问';
}

/// 按 Content-Type / meta charset 解码页面字节（与 sources.js 的
/// decodeHtml 一致：charset 声明优先，否则 UTF-8，乱码多就试 GBK）。
String decodeHtml(List<int> bytes, String contentType) {
  final head = utf8.decode(
    bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
    allowMalformed: true,
  );
  var charset = '';
  final ctMatch = RegExp(
    r'charset=([\w-]+)',
    caseSensitive: false,
  ).firstMatch(contentType);
  if (ctMatch != null) charset = ctMatch.group(1)!.toLowerCase();
  if (charset.isEmpty) {
    final metaMatch = RegExp(
      r'''<meta[^>]+charset=["']?([\w-]+)''',
      caseSensitive: false,
    ).firstMatch(head);
    if (metaMatch != null) charset = metaMatch.group(1)!.toLowerCase();
  }
  const gbkCodec = GbkCodec(allowInvalid: true);
  if (charset == 'gbk' || charset == 'gb2312' || charset == 'gb18030') {
    try {
      return gbkCodec.decode(bytes);
    } catch (_) {
      // fall through
    }
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  final bad = '\u{FFFD}'.allMatches(text).length;
  if (bad > 20 && bad / (text.isEmpty ? 1 : text.length) > 0.005) {
    try {
      final gb = gbkCodec.decode(bytes);
      if ('\u{FFFD}'.allMatches(gb).length < bad) return gb;
    } catch (_) {
      // ignore
    }
  }
  return text;
}

Future<FetchedPage> fetchPage(
  String url, {
  String method = 'GET',
  Map<String, String>? headers,
  String? body,
  int timeoutMs = 20000,
}) async {
  late final HttpClientResponse res;
  try {
    final request = await _httpClient
        .openUrl(method.toUpperCase(), Uri.parse(url))
        .timeout(Duration(milliseconds: timeoutMs));
    headers?.forEach((key, value) {
      try {
        request.headers.set(key, value);
      } catch (_) {
        // 浏览器禁设的头会被 fetch 丢弃；HttpClient 这里同样忽略。
      }
    });
    if (body != null) request.write(body);
    res = await request.close().timeout(Duration(milliseconds: timeoutMs));
  } on TimeoutException {
    throw const FormatException('请求超时');
  } catch (e) {
    throw FormatException(_fetchErrorMessage(e));
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    // 先把响应体读掉再抛，避免连接挂起。
    try {
      await res.drain<void>();
    } catch (_) {}
    throw FormatException('HTTP ${res.statusCode}');
  }
  final bytes = <int>[];
  await for (final chunk in res.timeout(Duration(milliseconds: timeoutMs))) {
    bytes.addAll(chunk);
    if (bytes.length > pageMaxBytes) {
      throw const FormatException('页面太大（超过 8MB）');
    }
  }
  final contentType = res.headers.value('content-type') ?? '';
  final finalUrl = res.redirects.isNotEmpty
      ? res.redirects.last.location.toString()
      : url;
  final text = decodeHtml(bytes, contentType);
  return FetchedPage(
    url: finalUrl,
    text: text,
    json: tryParseJson(text),
    contentType: contentType,
  );
}

Map<String, String> _parseHeaderJson(Object? headerJson) {
  if (headerJson == null) return {};
  try {
    final decoded = headerJson is String
        ? jsonDecode(headerJson)
        : headerJson;
    if (decoded is Map) {
      return decoded.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    }
  } catch (_) {
    // 忽略
  }
  return {};
}

/// searchUrl 模板：{{key}} / {{page}}；末尾可接
/// ,{"method":"POST","body":"…","headers":{…}}。
/// 返回 (url, method, headers, body)，与 sources.js 的 buildRequest 一致。
({String url, String method, Map<String, String> headers, String? body})
buildRequest(
  String template,
  String key, {
  int page = 1,
  Object? headerJson,
}) {
  final tpl = template.trim();
  if (tpl.isEmpty) throw const FormatException('缺少搜索地址');
  var method = 'GET';
  String? body;
  final headers = <String, String>{};
  var url = tpl;
  final suffix = RegExp(r',\s*(\{.*\})\s*$').firstMatch(tpl);
  if (suffix != null) {
    try {
      final extra = jsonDecode(suffix.group(1)!) as Map<String, dynamic>;
      url = tpl.substring(0, suffix.start);
      if (extra['method'] is String) {
        method = (extra['method'] as String).toUpperCase();
      }
      if (extra['body'] != null) body = extra['body'].toString();
      if (extra['headers'] is Map) {
        (extra['headers'] as Map).forEach(
          (k, v) => headers[k.toString()] = v.toString(),
        );
      }
      if (extra['type'] is String) {
        headers['Content-Type'] = extra['type'] as String;
      }
    } catch (_) {
      // 不是合法 JSON 后缀，整串当 URL。
    }
  }
  final encodedKey = Uri.encodeComponent(key);
  url = url
      .replaceAll('{{key}}', encodedKey)
      .replaceAll('{{page}}', page.toString());
  if (body != null) {
    body = body
        .replaceAll('{{key}}', encodedKey)
        .replaceAll('{{page}}', page.toString());
    headers.putIfAbsent(
      'Content-Type',
      () => 'application/x-www-form-urlencoded',
    );
  }
  headers.addAll(_parseHeaderJson(headerJson));
  if (method == 'GET') body = null;
  return (url: url, method: method, headers: headers, body: body);
}

/* ================= 搜索 / 详情 / 目录 / 正文 / 下载 ================= */

/// 单站限流门：同一 host 最多同时在途 [maxPerHost] 路（原版
/// concurrentRate 的思路）。searchSource 每次请求前取号、用完归还；
/// Dart 单线程下计数增减是原子的，不会死锁。
class _HostGate {
  static const maxPerHost = 2;
  final Map<String, int> _inFlight = {};

  Future<void> acquire(String host) async {
    while ((_inFlight[host] ?? 0) >= maxPerHost) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    _inFlight[host] = (_inFlight[host] ?? 0) + 1;
  }

  void release(String host) {
    final left = (_inFlight[host] ?? 1) - 1;
    if (left <= 0) {
      _inFlight.remove(host);
    } else {
      _inFlight[host] = left;
    }
  }
}

final _searchHostGate = _HostGate();

SourceBook _extractSearchItem(
  BookSource source,
  Map<String, dynamic> rules,
  dynamic raw,
  String baseUrl, {
  html.Document? doc,
}) {
  String field(String? ruleKey) {
    final rule = rules[ruleKey];
    if (rule is! String || rule.trim().isEmpty) return '';
    return evalField(rule, raw, baseUrl, doc: doc);
  }

  final title = field('name');
  final author = field('author');
  final intro = cleanIntroText(field('intro'));
  final kind = field('kind');
  final lastChapter = field('lastChapter');
  var bookUrl = field('bookUrl');
  var coverUrl = field('coverUrl');
  if (bookUrl.isNotEmpty) bookUrl = absUrl(baseUrl, bookUrl);
  if (coverUrl.isNotEmpty) coverUrl = absUrl(baseUrl, coverUrl);
  return SourceBook(
    title: title,
    author: author,
    intro: intro,
    kind: kind,
    lastChapter: lastChapter,
    bookUrl: bookUrl,
    coverUrl: coverUrl,
    format: detectFormat(bookUrl, ''),
    sourceId: source.id,
    sourceName: source.bookSourceName,
  );
}

Future<List<SourceBook>> searchSource(
  BookSource source,
  String keyword, {
  int page = 1,
}) async {
  final rules = source.ruleSearch ?? {};
  if (source.searchUrl.isEmpty) {
    throw const FormatException('该源没有搜索地址');
  }
  if (rules['bookList'] == null ||
      (rules['bookList'] is String &&
          (rules['bookList'] as String).trim().isEmpty)) {
    throw const FormatException('该源缺少搜索规则（ruleSearch.bookList），尚未验证，暂不可用');
  }
  final req = buildRequest(
    source.searchUrl,
    keyword,
    page: page,
    headerJson: source.header,
  );
  // 单源限流：同一站最多 2 路同时在途（原版 concurrentRate 的思路），
  // 避免多个源同站时把一个站打爆；请求结束一定归还。
  final host = Uri.tryParse(req.url)?.host ?? '';
  await _searchHostGate.acquire(host);
  try {
    final res = await fetchPage(
      req.url,
      method: req.method,
      headers: req.headers.isEmpty ? null : req.headers,
      body: req.body,
    );
    final items = <SourceBook>[];
    if (res.json != null) {
      final rawItems = evalRuleList(
        rules['bookList'] as String?,
        RuleScope.json(json: res.json, text: res.text),
      );
      for (final raw in rawItems) {
        items.add(_extractSearchItem(source, rules, raw, res.url));
      }
    } else {
      final doc = parseHtml(res.text, res.url);
      final elements = evalRuleList(
        rules['bookList'] as String?,
        RuleScope.html(doc: doc, el: null, text: res.text),
      );
      for (final el in elements) {
        items.add(
          _extractSearchItem(source, rules, el, res.url, doc: doc),
        );
      }
    }
    return items.where((it) {
      if (it.title.isEmpty || it.bookUrl.isEmpty) return false;
      // 直接文件链接：只留 EPUB/TXT，其他格式不展示。
      if (isUnsupportedFileUrl(it.bookUrl)) return false;
      return true;
    }).toList(growable: false);
  } finally {
    _searchHostGate.release(host);
  }
}

/// 搜索并发限流：最多 8 路同时在途（原版固定线程池的思路），
/// 149 个源不再同时打出 149 个请求。page 从 1 开始，翻页时传下一页。
Future<List<SourceSearchGroup>> searchAll(
  List<BookSource> sources,
  String keyword, {
  List<String>? sourceIds,
  int page = 1,
}) async {
  final enabled = sources.where(
    (s) => s.enabled && (sourceIds == null || sourceIds.contains(s.id)),
  ).toList(growable: false);
  const maxConcurrent = 8;
  final groups = List<SourceSearchGroup?>.filled(enabled.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < enabled.length) {
      final i = next++;
      final s = enabled[i];
      try {
        final items = await searchSource(s, keyword, page: page);
        groups[i] = SourceSearchGroup(source: s, items: items, error: '');
      } catch (e) {
        groups[i] = SourceSearchGroup(
          source: s,
          items: const [],
          error: e is FormatException ? e.message : e.toString(),
        );
      }
    }
  }

  await Future.wait(List.generate(maxConcurrent, (_) => worker()));
  final out = groups.whereType<SourceSearchGroup>().toList(growable: false)
    ..sort((a, b) => (b.source.weight).compareTo(a.source.weight));
  return out;
}

/* ================= 书源校验 ================= */

/// 校验状态（原版 BookSourceCheckState 的四态）。
enum SourceCheckState {
  /// 尚未校验。
  needsCheck,

  /// 搜得到结果。
  passed,

  /// 站点不通、规则失效或搜不到结果。
  failed,

  /// 没有搜索地址或搜索规则，无法校验。
  uncheckable,
}

/// 一条源的校验结果。只标记、不自动停用，由用户决定去留。
class SourceCheckResult {
  const SourceCheckResult({
    required this.state,
    this.respondMs,
    this.error = '',
  });

  final SourceCheckState state;

  /// 从发请求到拿到结果的耗时（毫秒），uncheckable 时为空。
  final int? respondMs;

  /// 失败原因（failed 时有值）。
  final String error;
}

/// 探活一条源：按搜索规则实搜一次。先用中文常用字探，中英文站各一：
/// 没结果再用英文常用词探一次，两次都空才算失败。没有搜索地址或
/// 搜索规则的源直接记无法校验，不发请求。
Future<SourceCheckResult> checkSource(BookSource source) async {
  final rules = source.ruleSearch ?? {};
  final hasBookList = rules['bookList'] is String &&
      (rules['bookList'] as String).trim().isNotEmpty;
  if (source.searchUrl.isEmpty || !hasBookList) {
    return const SourceCheckResult(state: SourceCheckState.uncheckable);
  }
  final stopwatch = Stopwatch()..start();
  try {
    var items = await searchSource(source, '的');
    if (items.isEmpty) items = await searchSource(source, 'the');
    stopwatch.stop();
    if (items.isEmpty) {
      return SourceCheckResult(
        state: SourceCheckState.failed,
        respondMs: stopwatch.elapsedMilliseconds,
        error: '搜不到结果',
      );
    }
    return SourceCheckResult(
      state: SourceCheckState.passed,
      respondMs: stopwatch.elapsedMilliseconds,
    );
  } catch (e) {
    stopwatch.stop();
    return SourceCheckResult(
      state: SourceCheckState.failed,
      respondMs: stopwatch.elapsedMilliseconds,
      error: e is FormatException ? e.message : e.toString(),
    );
  }
}

/// 批量校验：最多 4 路同时探，每完成一条就回调一次（界面逐条刷新进度）。
/// 校验本身不改任何源的启用状态。
Future<void> checkSources(
  List<BookSource> sources, {
  void Function(
    int done,
    int total,
    BookSource source,
    SourceCheckResult result,
  )? onResult,
}) async {
  const maxConcurrent = 4;
  var next = 0;
  var done = 0;
  Future<void> worker() async {
    while (next < sources.length) {
      final s = sources[next++];
      final result = await checkSource(s);
      done++;
      onResult?.call(done, sources.length, s, result);
    }
  }

  await Future.wait(List.generate(maxConcurrent, (_) => worker()));
}

Future<SourceBook> fetchBookInfo(BookSource source, SourceBook item) async {
  final book = SourceBook(
    title: item.title,
    author: item.author,
    intro: item.intro,
    kind: item.kind,
    lastChapter: item.lastChapter,
    bookUrl: item.bookUrl,
    coverUrl: item.coverUrl,
    format: item.format,
    sourceId: item.sourceId,
    sourceName: item.sourceName,
    tocUrl: item.tocUrl,
    downloadUrl: item.downloadUrl,
    downloadFormat: item.downloadFormat,
    downloadUrls: item.downloadUrls,
  );
  final rules = source.ruleBookInfo ?? {};
  // bookUrl 本身就是直接文件链接：详情就是它。
  if (isSupportedFileUrl(item.bookUrl)) {
    book.downloadUrl = item.bookUrl;
    book.downloadFormat = detectFormat(item.bookUrl, '');
    return book;
  }
  String? ruleStr(String key) {
    final v = rules[key];
    return v is String ? v : null;
  }

  if (ruleStr('name') == null &&
      ruleStr('author') == null &&
      ruleStr('downloadUrls') == null &&
      ruleStr('tocUrl') == null &&
      ruleStr('init') == null) {
    return book; // 没有详情规则：只靠搜索结果。
  }
  final res = await fetchPage(item.bookUrl);
  final isJson = res.json != null;
  final doc = isJson ? null : parseHtml(res.text, res.url);
  html.Element? ctxEl;
  if (ruleStr('init') != null && doc != null) {
    final inits = evalRuleList(
      ruleStr('init'),
      RuleScope.html(doc: doc, el: null, text: res.text),
    );
    if (inits.isNotEmpty && inits[0] is html.Element) {
      ctxEl = inits[0] as html.Element;
    }
  }

  String field(String? rule, String fallback) {
    if (rule == null || rule.trim().isEmpty) return fallback;
    final scope = isJson
        ? RuleScope.json(json: res.json, text: res.text)
        : RuleScope.html(doc: doc, el: ctxEl, text: res.text);
    final vals = evalRuleText(rule, scope);
    return vals.isNotEmpty ? vals[0] : fallback;
  }

  book.title = field(ruleStr('name'), book.title);
  book.author = field(ruleStr('author'), book.author);
  book.intro = cleanIntroText(field(ruleStr('intro'), book.intro));
  final cover = field(ruleStr('coverUrl'), '');
  if (cover.isNotEmpty) book.coverUrl = absUrl(res.url, cover);
  final tocUrl = field(ruleStr('tocUrl'), '');
  if (tocUrl.isNotEmpty) book.tocUrl = absUrl(res.url, tocUrl);
  if (ruleStr('downloadUrls') != null) {
    final scope = isJson
        ? RuleScope.json(json: res.json, text: res.text)
        : RuleScope.html(doc: doc, el: ctxEl, text: res.text);
    final urls = evalRuleText(ruleStr('downloadUrls'), scope);
    book.downloadUrls = urls
        .map((u) => absUrl(res.url, u))
        .toList(growable: false);
  }
  return book;
}

/// EPUB 优先于 TXT；同格式里去掉 kepub / _advanced 变体优先取普通版。
({String url, String format})? pickFileLink(List<String>? urls) {
  if (urls == null || urls.isEmpty) return null;
  final eps = urls
      .where((u) => detectFormat(u, '') == 'epub')
      .toList(growable: false);
  final txts = urls
      .where((u) => detectFormat(u, '') == 'txt')
      .toList(growable: false);
  String prefer(List<String> list) {
    final plain = list.where((u) {
      final l = u.toLowerCase();
      return !l.contains('kepub') && !l.contains('_advanced');
    }).toList(growable: false);
    return plain.isNotEmpty ? plain[0] : list[0];
  }

  if (eps.isNotEmpty) return (url: prefer(eps), format: 'epub');
  if (txts.isNotEmpty) return (url: prefer(txts), format: 'txt');
  return null;
}

/// 下载文件：字节原样。有些站先回“下载已开始”页，用 meta refresh 跳到
/// 带 token 的真文件，最多跟 2 跳。
Future<DownloadedBook> downloadFile(String url, {int depth = 0}) async {
  late final HttpClientResponse res;
  try {
    final request = await _httpClient
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 60));
    res = await request.close().timeout(const Duration(seconds: 60));
  } on TimeoutException {
    throw const FormatException('请求超时');
  } catch (e) {
    throw FormatException(_fetchErrorMessage(e));
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    try {
      await res.drain<void>();
    } catch (_) {}
    throw FormatException('HTTP ${res.statusCode}');
  }
  final contentType = res.headers.value('content-type') ?? '';
  final finalUrl = res.redirects.isNotEmpty
      ? res.redirects.last.location.toString()
      : url;
  final isHtmlPage =
      RegExp(r'text/html|application/xhtml', caseSensitive: false)
          .hasMatch(contentType);
  if (isHtmlPage && depth < 2) {
    final bytes = <int>[];
    await for (final chunk
        in res.timeout(const Duration(seconds: 60))) {
      bytes.addAll(chunk);
      if (bytes.length > pageMaxBytes) {
        throw const FormatException('页面太大');
      }
    }
    final pageHtml = decodeHtml(bytes, contentType);
    final refresh = RegExp(
      r'''<meta[^>]+http-equiv=["']?refresh["']?[^>]*content=["']?\d+\s*;\s*url=([^"'\s>]+)''',
      caseSensitive: false,
    ).firstMatch(pageHtml) ??
        RegExp(
          r'''content=["']?\d+\s*;\s*url=([^"'\s>]+)''',
          caseSensitive: false,
        ).firstMatch(pageHtml);
    if (refresh != null) {
      return downloadFile(
        absUrl(finalUrl, refresh.group(1)!.replaceAll('&amp;', '&')),
        depth: depth + 1,
      );
    }
    throw const FormatException('这个链接没有直接给文件（只返回了一个页面）');
  }
  final bytes = <int>[];
  await for (final chunk in res.timeout(const Duration(seconds: 60))) {
    bytes.addAll(chunk);
    if (bytes.length > fileMaxBytes) {
      throw const FormatException('文件太大（超过 200MB）');
    }
  }
  if (bytes.isEmpty) throw const FormatException('下载到空文件');
  final format = detectFormat(finalUrl, contentType);
  if (format == null) {
    throw const FormatException('这个文件不是 EPUB/TXT，暂不支持');
  }
  var filename = '';
  final disposition = res.headers.value('content-disposition') ?? '';
  final cdMatch = RegExp(
    r'''filename\*=UTF-8''([^;]+)|filename=["']?([^;"']+)''',
    caseSensitive: false,
  ).firstMatch(disposition);
  if (cdMatch != null) {
    final rawName = cdMatch.group(1) ?? cdMatch.group(2) ?? '';
    try {
      filename = Uri.decodeComponent(rawName);
    } catch (_) {
      filename = cdMatch.group(2) ?? '';
    }
  }
  if (filename.isEmpty) filename = fileNameOf(finalUrl);
  if (filename.isEmpty ||
      !RegExp(r'\.(epub|txt)$', caseSensitive: false).hasMatch(filename)) {
    filename = '${filename.isEmpty ? 'book' : filename}.$format';
  }
  return DownloadedBook(
    format: format,
    filename: filename,
    buffer: Uint8List.fromList(bytes),
    assembled: false,
    sourceName: '',
  );
}

Future<List<ChapterRef>> fetchToc(BookSource source, SourceBook book) async {
  final rules = source.ruleToc ?? {};
  final chapterList = rules['chapterList'];
  if (chapterList is! String || chapterList.trim().isEmpty) {
    throw const FormatException('该源没有目录规则（ruleToc.chapterList），下不了章节');
  }
  final chapters = <ChapterRef>[];
  final seen = <String>{};
  var url = book.tocUrl.isNotEmpty ? book.tocUrl : book.bookUrl;
  var guard = 0;
  while (url.isNotEmpty && guard < 5) {
    guard++;
    final res = await fetchPage(url);
    final isJson = res.json != null;
    final doc = isJson ? null : parseHtml(res.text, res.url);
    final scope = isJson
        ? RuleScope.json(json: res.json, text: res.text)
        : RuleScope.html(doc: doc, el: null, text: res.text);
    final items = evalRuleList(chapterList, scope);
    for (final it in items) {
      final name = evalField(
        rules['chapterName'] is String ? rules['chapterName'] as String : null,
        it,
        res.url,
        doc: doc,
      );
      var chUrl = evalField(
        rules['chapterUrl'] is String ? rules['chapterUrl'] as String : null,
        it,
        res.url,
        doc: doc,
      );
      if (name.isEmpty && chUrl.isEmpty) continue;
      if (chUrl.isNotEmpty) chUrl = absUrl(res.url, chUrl);
      if (chUrl.isNotEmpty && seen.contains(chUrl)) continue;
      if (chUrl.isNotEmpty) seen.add(chUrl);
      chapters.add(
        ChapterRef(name: name.isEmpty ? '未命名章节' : name, url: chUrl),
      );
    }
    var next = '';
    final nextRule = rules['nextTocUrl'];
    if (nextRule is String && nextRule.trim().isNotEmpty) {
      next = evalField(nextRule, isJson ? res.json : doc, res.url, doc: doc);
    }
    final nextUrl = next.isNotEmpty ? absUrl(res.url, next) : '';
    if (nextUrl.isEmpty || nextUrl == url) break;
    url = nextUrl;
  }
  if (chapters.isEmpty) throw const FormatException('目录是空的');
  return chapters;
}

String _nextContentUrl(BookSource source, String text, String baseUrl) {
  final rules = source.ruleContent ?? {};
  final rule = rules['nextContentUrl'];
  if (rule is! String || rule.trim().isEmpty) return '';
  final json = tryParseJson(text);
  final scope = json != null
      ? RuleScope.json(json: json, text: text)
      : RuleScope.html(doc: parseHtml(text, baseUrl), el: null, text: text);
  final vals = evalRuleText(rule, scope);
  return vals.isNotEmpty ? absUrl(baseUrl, vals[0]) : '';
}

Future<String> _extractContentText(
  BookSource source,
  String text,
  String baseUrl,
) async {
  final rules = source.ruleContent ?? {};
  final json = tryParseJson(text);
  final scope = json != null
      ? RuleScope.json(json: json, text: text)
      : RuleScope.html(doc: parseHtml(text, baseUrl), el: null, text: text);
  final vals = evalRuleText(
    rules['content'] is String ? rules['content'] as String : null,
    scope,
    forContent: true,
  );
  return vals.join('\n');
}

/// 正文内置清洗：块级标签换行、去剩余标签、解 HTML 实体、压空行。
/// 只用于 TXT 拼书（fetchChapterText），EPUB 直下不走这里。
String _cleanChapterText(String input) {
  var text = input.replaceAll(RegExp(r'\r\n?'), '\n');
  // 块级标签（开标签和收标签）先换成换行，避免段落粘在一起。
  text = text.replaceAll(
    RegExp(
      r'</?(p|div|li|tr|h[1-6]|blockquote|section|article)(\s[^>]*)?>',
      caseSensitive: false,
    ),
    '\n',
  );
  text = text.replaceAll(RegExp(r'<br[^>]*>', caseSensitive: false), '\n');
  // 去掉剩余标签（只认字母开头的真标签，避免吃掉正文里的 < 比较符）。
  text = text.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '');
  // 解 HTML 实体。
  text = _decodeHtmlEntities(text);
  // 每行去首尾空白，多余空行最多留两个，首尾 trim。
  final lines = text.split('\n').map((line) => line.trim()).toList();
  final kept = <String>[];
  var blanks = 0;
  for (final line in lines) {
    if (line.isEmpty) {
      blanks++;
      if (blanks <= 2) kept.add('');
    } else {
      blanks = 0;
      kept.add(line);
    }
  }
  return kept.join('\n').trim();
}

/// 解常见 HTML 实体：命名实体、十进制数字实体、十六进制数字实体。
/// 认不出的原样保留，避免把正文里的 & 吃掉。
String _decodeHtmlEntities(String input) {
  const named = <String, String>{
    'nbsp': ' ',
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    '#39': "'",
    'hellip': '…',
    'mdash': '—',
    'ndash': '–',
    'lsquo': '‘',
    'rsquo': '’',
    'ldquo': '“',
    'rdquo': '”',
  };
  var text = input.replaceAllMapped(
    RegExp(r'&([a-zA-Z]+|#\d+);'),
    (match) => named[match.group(1)!] ?? match.group(0)!,
  );
  text = text.replaceAllMapped(
    RegExp(r'&#(\d+);'),
    (match) {
      final code = int.tryParse(match.group(1)!);
      if (code == null || code <= 0 || code > 0x10FFFF) {
        return match.group(0)!;
      }
      return String.fromCharCode(code);
    },
  );
  text = text.replaceAllMapped(
    RegExp(r'&#[xX]([0-9a-fA-F]+);'),
    (match) {
      final code = int.tryParse(match.group(1)!, radix: 16);
      if (code == null || code <= 0 || code > 0x10FFFF) {
        return match.group(0)!;
      }
      return String.fromCharCode(code);
    },
  );
  return text;
}

/// 简介清洗（原版 formatIntro 的思路）：去标签、解 HTML 实体、压空白。
/// 与正文清洗共用同一套实体表（_decodeHtmlEntities），但简介是单段
/// 显示（搜索卡片限两行、详情页一段），换行与多余空白都压成一个空格。
String cleanIntroText(String input) {
  var text = input.replaceAll(RegExp(r'\r\n?'), '\n');
  text = text.replaceAll(RegExp(r'<br[^>]*>', caseSensitive: false), '\n');
  text = text.replaceAll(
    RegExp(
      r'</?(p|div|li|tr|h[1-6]|blockquote|section|article)(\s[^>]*)?>',
      caseSensitive: false,
    ),
    '\n',
  );
  text = text.replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '');
  text = _decodeHtmlEntities(text);
  return text
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .join(' ');
}

Future<String> fetchChapterText(BookSource source, String chapterUrl) async {
  final rules = source.ruleContent ?? {};
  final contentRule = rules['content'];
  if (contentRule is! String || contentRule.trim().isEmpty) {
    throw const FormatException('该源没有正文规则（ruleContent.content）');
  }
  final res = await fetchPage(chapterUrl);
  var text = res.text;
  // sourceRegex：先从原页面里截出正文区，再按 content 规则取。
  final sourceRegex = rules['sourceRegex'];
  if (sourceRegex is String && sourceRegex.isNotEmpty) {
    try {
      final caps = regexCaptures(sourceRegex, text);
      if (caps.isNotEmpty) {
        text = caps[0].length > 1 ? caps[0].sublist(1).join('') : caps[0][0];
      }
    } catch (_) {
      // 忽略，用全文。
    }
  }
  var out = await _extractContentText(source, text, res.url);
  // nextContentUrl：分页正文（按完整页面取，不用 sourceRegex 截过的文本）。
  var guard = 0;
  var nextUrl = _nextContentUrl(source, res.text, res.url);
  while (nextUrl.isNotEmpty && guard < 5) {
    guard++;
    final res2 = await fetchPage(nextUrl);
    out += '\n${await _extractContentText(source, res2.text, res2.url)}';
    nextUrl = _nextContentUrl(source, res2.text, res2.url);
    if (nextUrl.isNotEmpty) nextUrl = absUrl(res2.url, nextUrl);
  }
  // replaceRegex：##pattern##replacement，可多行多条（规则自带的清理）。
  final replaceRegex = rules['replaceRegex'];
  if (replaceRegex != null) {
    for (final rawLine in replaceRegex.toString().split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split('##');
      late final String pattern;
      late final String replacement;
      late final bool firstOnly;
      if (parts[0].isEmpty) {
        pattern = parts.length > 1 ? parts[1] : '';
        replacement = parts.length > 2 ? parts[2] : '';
        firstOnly = parts.length > 3;
      } else {
        pattern = parts[0];
        replacement = parts.length > 1 ? parts[1] : '';
        firstOnly = parts.length > 2;
      }
      if (pattern.isEmpty) continue;
      try {
        out = regexReplaceAll(pattern, out, replacement, firstOnly);
      } catch (_) {
        // 忽略
      }
    }
  }
  // 内置清洗：不管规则有没有 replaceRegex 都跑一遍——规则抓到的正文
  // 常带原始 HTML（<br>、&nbsp; 等），不洗就原样拼进 TXT 全是乱码。
  // 只动 TXT 拼书这条路（assembleTxt ← fetchChapterText），EPUB 直下不受影响。
  return _cleanChapterText(out);
}

/// 章节源按规则抓正文拼成 UTF-8 TXT（4 路并发，与 sources.js 一致）。
/// 文件头注明来源与「按章节拼成 TXT，非原站文件」。
Future<({Uint8List buffer, int chapters, int failed})> assembleTxt(
  BookSource source,
  SourceBook book,
  List<ChapterRef> chapters, {
  void Function(double progress, String message)? onProgress,
}) async {
  const maxChapters = 5000;
  final list = chapters.length > maxChapters
      ? chapters.sublist(0, maxChapters)
      : chapters;
  final texts = List<String?>.filled(list.length, null);
  var done = 0;
  var failed = 0;
  var idx = 0;

  Future<void> worker() async {
    while (idx < list.length) {
      final i = idx++;
      try {
        texts[i] = list[i].url.isNotEmpty
            ? await fetchChapterText(source, list[i].url)
            : '';
      } catch (_) {
        texts[i] = '';
        failed++;
      }
      done++;
      onProgress?.call(
        done / list.length,
        '正在下载第 $done/${list.length} 章…',
      );
    }
  }

  await Future.wait([worker(), worker(), worker(), worker()]);
  if (list.isNotEmpty && failed == list.length) {
    throw const FormatException('全部章节都取不到正文，下载失败');
  }
  final parts = <String>[];
  parts.add(book.title.isNotEmpty ? book.title : '未命名');
  if (book.author.isNotEmpty) parts.add('作者：${book.author}');
  parts.add('来源：${source.bookSourceName}（按章节拼成 TXT，非原站文件）');
  parts.add('');
  for (var i = 0; i < list.length; i++) {
    parts.add(list[i].name);
    parts.add('');
    if (texts[i] != null && texts[i]!.isNotEmpty) parts.add(texts[i]!);
    parts.add('');
  }
  final buffer = Uint8List.fromList(utf8.encode(parts.join('\n')));
  if (buffer.length > fileMaxBytes) {
    throw const FormatException('拼出来的 TXT 太大（超过 200MB）');
  }
  return (buffer: buffer, chapters: list.length, failed: failed);
}

/// 下载一本书：文件源字节原样下；章节源拼成 TXT。
Future<DownloadedBook> downloadBook(
  BookSource source,
  SourceBook item, {
  void Function(double progress, String message)? onProgress,
}) async {
  // 1. 搜索结果本身就是直接文件链接。
  if (isSupportedFileUrl(item.bookUrl)) {
    final f = await downloadFile(item.bookUrl);
    return DownloadedBook(
      format: f.format,
      filename: f.filename,
      buffer: f.buffer,
      assembled: false,
      sourceName: source.bookSourceName,
    );
  }
  // 2. 取详情。
  final book = await fetchBookInfo(source, item);
  // 3. 详情里有直接下载链接 → 字节原样下。
  if (book.downloadUrls != null && book.downloadUrls!.isNotEmpty) {
    final picked = pickFileLink(book.downloadUrls);
    if (picked != null) {
      final f = await downloadFile(picked.url);
      return DownloadedBook(
        format: f.format,
        filename: f.filename,
        buffer: f.buffer,
        assembled: false,
        sourceName: source.bookSourceName,
      );
    }
    throw FormatException(
      '该源只有 ${book.downloadUrls!.map(fileNameOf).join('、')}，没有 EPUB/TXT，暂不支持',
    );
  }
  // 4. 章节源 → 拼 TXT。
  final tocRules = source.ruleToc ?? {};
  final contentRules = source.ruleContent ?? {};
  final hasToc = tocRules['chapterList'] is String &&
      (tocRules['chapterList'] as String).trim().isNotEmpty;
  final hasContent = contentRules['content'] is String &&
      (contentRules['content'] as String).trim().isNotEmpty;
  if (hasToc && hasContent) {
    onProgress?.call(0, '正在取目录…');
    final chapters = await fetchToc(source, book);
    final txt = await assembleTxt(source, book, chapters, onProgress: onProgress);
    return DownloadedBook(
      format: 'txt',
      filename: '${sanitizeFileName(book.title)}.txt',
      buffer: txt.buffer,
      assembled: true,
      chapters: txt.chapters,
      failed: txt.failed,
      sourceName: source.bookSourceName,
    );
  }
  throw const FormatException('该源没有可下载的 EPUB/TXT，也没有目录规则');
}

/* ================= 入库 ================= */

/// 把下载到的书交进本地书库（与网页版 importOne 入库对应）。
/// 直接用 LocalBookStore.import(LocalBookInput(name, bytes))：
/// EPUB 字节原样入库、TXT 按 UTF-8 解析，不写临时文件。
Future<Novel> importDownloadedBook(
  LocalBookStore local,
  DownloadedBook downloaded,
) {
  return local.import(
    LocalBookInput(downloaded.filename, downloaded.buffer),
  );
}
