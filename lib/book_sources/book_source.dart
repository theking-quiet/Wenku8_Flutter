// 阅读 · 书源模型与校验（book_source.dart）
//
// 由网页版 sources.js v1.2.0 直译：normalizeSource / exportSource /
// detectFormat / isSupportedFileUrl / isUnsupportedFileUrl / 内置源。
// 规则格式：Legado 开源书源规则 JSON（与网页版一致，自定义源不用重写）。
//
// 安全策略（与 sources.js 头部一致，一并带走）：
//  - 只出 EPUB / TXT：其他格式搜索结果直接过滤、下载时拒绝、不转格式。
//  - EPUB 文件字节原样保存，不经过任何 HTML 清洗。
//  - 导入拒收动态规则（@js: / <js> / <webjs> / @put: / @get: / {{…}}）；
//    运行时遇到 JS 规则抛错（见 rule_engine.dart 的 JsRuleError），绝不执行。
//  - 不支持登录源、发现页、音频 / 图片源。
import 'dart:convert';

/// 书源规则里的四组规则字段名（动态规则扫描只扫这四组；
/// searchUrl 里的 {{key}} / {{page}} 是模板占位，不在此列）。
const _ruleGroupKeys = <String>[
  'ruleSearch',
  'ruleBookInfo',
  'ruleToc',
  'ruleContent',
];

const _knownTopFields = <String>{
  'bookSourceName',
  'bookSourceUrl',
  'bookSourceGroup',
  'bookSourceType',
  'bookUrlPattern',
  'searchUrl',
  'header',
  'loginUrl',
  'loginUi',
  'ruleSearch',
  'ruleBookInfo',
  'ruleToc',
  'ruleContent',
  'ruleExplore',
  'exploreUrl',
  'enabled',
  'weight',
  'bookSourceComment',
  'note',
  '_builtin',
};

/// 一条规则组里的动态规则（任意代码）——导入时直接拒收。
final _dynamicRulePattern = RegExp(
  r'@js\s*:|@put\s*:|@get\s*:|<js\s*>|<webjs\s*>|\{\{[^}]*\}\}',
  caseSensitive: false,
);

String _trim(Object? value) => value == null ? '' : value.toString().trim();

/// 规则组：字符串时按 JSON 解析；解析失败时返回带 _parseError 的 Map
///（与 sources.js 的 ruleGroup 一致，错误由 normalizeSource 汇总）。
Map<String, dynamic>? _ruleGroup(Object? value) {
  if (value == null) return null;
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'_parseError': '规则组不是 JSON 对象'};
    } catch (e) {
      return {'_parseError': '规则组不是合法 JSON：$e'};
    }
  }
  if (value is Map<String, dynamic>) return Map<String, dynamic>.of(value);
  if (value is Map) {
    return value.map((key, v) => MapEntry(key.toString(), v));
  }
  return null;
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

/// 一条书源（normalizeSource 的产物）。字段与 sources.js 的 src 对象一一对应。
class BookSource {
  BookSource({
    required this.bookSourceName,
    required this.bookSourceUrl,
    this.bookSourceGroup = '',
    this.bookSourceType = 0,
    this.bookUrlPattern = '',
    this.searchUrl = '',
    this.header = '',
    this.loginUrl = '',
    this.loginUi = '',
    this.ruleSearch,
    this.ruleBookInfo,
    this.ruleToc,
    this.ruleContent,
    this.ruleExplore,
    this.exploreUrl = '',
    this.enabled = true,
    this.weight = 0,
    this.bookSourceComment = '',
    this.note = '',
    this.builtin = false,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? {};

  final String bookSourceName;
  final String bookSourceUrl;
  final String bookSourceGroup;
  final int bookSourceType;
  final String bookUrlPattern;
  final String searchUrl;
  final Object? header;
  final String loginUrl;
  final String loginUi;
  final Map<String, dynamic>? ruleSearch;
  final Map<String, dynamic>? ruleBookInfo;
  final Map<String, dynamic>? ruleToc;
  final Map<String, dynamic>? ruleContent;
  final Map<String, dynamic>? ruleExplore;
  final String exploreUrl;

  /// 是否启用（界面开关改的就是它；自定义源直接改本体，内置源改覆盖表）。
  bool enabled;
  final int weight;
  final String bookSourceComment;
  final String note;
  final bool builtin;

  /// 导入时原样保留的未知顶层字段，导出时带回。
  final Map<String, dynamic> extra;

  /// 源 id：源站地址 + 源名（与 sources.js 一致）。
  String get id => '$bookSourceUrl|$bookSourceName';

  /// 是否内置源（内置源不允许删除，只能停用）。
  bool get isBuiltin => builtin;

  BookSource copyWith({bool? enabled, String? note}) => BookSource(
    bookSourceName: bookSourceName,
    bookSourceUrl: bookSourceUrl,
    bookSourceGroup: bookSourceGroup,
    bookSourceType: bookSourceType,
    bookUrlPattern: bookUrlPattern,
    searchUrl: searchUrl,
    header: header,
    loginUrl: loginUrl,
    loginUi: loginUi,
    ruleSearch: ruleSearch == null
        ? null
        : Map<String, dynamic>.of(ruleSearch!),
    ruleBookInfo: ruleBookInfo == null
        ? null
        : Map<String, dynamic>.of(ruleBookInfo!),
    ruleToc: ruleToc == null ? null : Map<String, dynamic>.of(ruleToc!),
    ruleContent: ruleContent == null
        ? null
        : Map<String, dynamic>.of(ruleContent!),
    ruleExplore: ruleExplore == null
        ? null
        : Map<String, dynamic>.of(ruleExplore!),
    exploreUrl: exploreUrl,
    enabled: enabled ?? this.enabled,
    weight: weight,
    bookSourceComment: bookSourceComment,
    note: note ?? this.note,
    builtin: builtin,
    extra: Map<String, dynamic>.of(extra),
  );

  /// 存进 SharedPreferences 的完整形态（与 sources.js 的 src 对象同构，
  /// _extra 嵌套存放；另见 exportSource，那是给 Legado 导出的形态）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'bookSourceName': bookSourceName,
    'bookSourceUrl': bookSourceUrl,
    'bookSourceGroup': bookSourceGroup,
    'bookSourceType': bookSourceType,
    'bookUrlPattern': bookUrlPattern,
    'searchUrl': searchUrl,
    'header': header,
    'loginUrl': loginUrl,
    'loginUi': loginUi,
    'ruleSearch': ruleSearch,
    'ruleBookInfo': ruleBookInfo,
    'ruleToc': ruleToc,
    'ruleContent': ruleContent,
    'ruleExplore': ruleExplore,
    'exploreUrl': exploreUrl,
    'enabled': enabled,
    'weight': weight,
    'bookSourceComment': bookSourceComment,
    'note': note,
    '_builtin': builtin,
    '_extra': extra,
  };

  factory BookSource.fromJson(Map<String, dynamic> json) {
    final raw = Map<String, dynamic>.of(json);
    final storedExtra = raw['_extra'];
    final extra = <String, dynamic>{};
    if (storedExtra is Map) {
      storedExtra.forEach((key, value) => extra[key.toString()] = value);
    }
    // 兼容直接拿 Legado 导出 JSON 当存储 JSON 的情况：未知顶层字段进 extra。
    for (final entry in raw.entries) {
      if (!_knownTopFields.contains(entry.key) &&
          entry.key != '_extra' &&
          !extra.containsKey(entry.key)) {
        extra[entry.key] = entry.value;
      }
    }
    final normalized = normalizeSource(raw);
    if (!normalized.ok || normalized.source == null) {
      throw FormatException(
        '书源无效：${normalized.errors.join('；')}',
      );
    }
    return normalized.source!;
  }

  /// 导出成 Legado 规则 JSON（与 sources.js 的 exportSource 一致）：
  /// _extra 的键回到顶层，已知字段只在非空时写出。
  Map<String, dynamic> exportSource() {
    final out = Map<String, dynamic>.of(extra);
    void put(String key, Object? value) {
      if (value == null) return;
      if (value is String && value.isEmpty) return;
      out[key] = value;
    }

    put('bookSourceName', bookSourceName);
    put('bookSourceUrl', bookSourceUrl);
    put('bookSourceGroup', bookSourceGroup);
    put('bookSourceType', bookSourceType);
    put('bookUrlPattern', bookUrlPattern);
    put('searchUrl', searchUrl);
    put('header', header);
    put('loginUrl', loginUrl);
    put('loginUi', loginUi);
    put('ruleSearch', ruleSearch);
    put('ruleBookInfo', ruleBookInfo);
    put('ruleToc', ruleToc);
    put('ruleContent', ruleContent);
    put('ruleExplore', ruleExplore);
    put('exploreUrl', exploreUrl);
    put('enabled', enabled);
    put('weight', weight);
    put('bookSourceComment', bookSourceComment);
    put('note', note);
    return out;
  }
}

/// normalizeSource 的结果。
class NormalizeResult {
  const NormalizeResult({
    required this.ok,
    required this.source,
    required this.errors,
    required this.warnings,
  });

  final bool ok;
  final BookSource? source;
  final List<String> errors;
  final List<String> warnings;
}

/// 校验并归一化一条导入的书源（与 sources.js 的 normalizeSource 一致）。
NormalizeResult normalizeSource(Object? raw) {
  if (raw is! Map) {
    return const NormalizeResult(
      ok: false,
      source: null,
      errors: ['书源不是 JSON 对象'],
      warnings: [],
    );
  }
  final errors = <String>[];
  final warnings = <String>[];
  final map = raw is Map<String, dynamic>
      ? raw
      : raw.map((key, value) => MapEntry(key.toString(), value));

  final ruleSearch = _ruleGroup(map['ruleSearch']);
  final ruleBookInfo = _ruleGroup(map['ruleBookInfo']);
  final ruleToc = _ruleGroup(map['ruleToc']);
  final ruleContent = _ruleGroup(map['ruleContent']);
  final ruleExplore = _ruleGroup(map['ruleExplore']);

  final enabledRaw = map['enabled'];
  final enabled = !(
    enabledRaw == false || enabledRaw == 0 || enabledRaw == 'false'
  );

  final extra = <String, dynamic>{};
  for (final entry in map.entries) {
    // '_extra' 是存储形态的嵌套字段、'id' 由地址 + 源名算出，都不进 extra。
    if (!_knownTopFields.contains(entry.key) &&
        entry.key != '_extra' &&
        entry.key != 'id') {
      extra[entry.key] = entry.value;
    }
  }

  final source = BookSource(
    bookSourceName: _trim(map['bookSourceName']),
    bookSourceUrl: _trim(map['bookSourceUrl']),
    bookSourceGroup: map['bookSourceGroup'] == null
        ? ''
        : map['bookSourceGroup'].toString(),
    bookSourceType: _asInt(map['bookSourceType']),
    bookUrlPattern: _trim(map['bookUrlPattern']),
    searchUrl: _trim(map['searchUrl']),
    header: map['header'],
    loginUrl: _trim(map['loginUrl']),
    loginUi: map['loginUi'] == null ? '' : map['loginUi'].toString(),
    ruleSearch: ruleSearch,
    ruleBookInfo: ruleBookInfo,
    ruleToc: ruleToc,
    ruleContent: ruleContent,
    ruleExplore: ruleExplore,
    exploreUrl: _trim(map['exploreUrl']),
    enabled: enabled,
    weight: _asInt(map['weight']),
    bookSourceComment: _trim(map['bookSourceComment']),
    note: _trim(map['note']),
    builtin: map['_builtin'] == true,
    extra: extra,
  );

  if (source.bookSourceName.isEmpty) errors.add('缺少 bookSourceName（源名）');
  if (source.bookSourceUrl.isEmpty) errors.add('缺少 bookSourceUrl（源站地址）');
  if (source.searchUrl.isEmpty && source.exploreUrl.isEmpty) {
    errors.add('缺少 searchUrl（搜索地址），本版只做搜索');
  }
  if (source.bookSourceType != 0 && source.bookSourceType != 3) {
    warnings.add('bookSourceType=${source.bookSourceType}（音频/图片源），阅读器只收文字书');
  }
  if (source.loginUrl.isNotEmpty || source.loginUi.isNotEmpty) {
    warnings.add('该源需要登录，本版暂不支持');
  }
  for (final group in [ruleSearch, ruleBookInfo, ruleToc, ruleContent]) {
    final parseError = group?['_parseError'];
    if (parseError is String) errors.add(parseError);
  }

  // 动态规则（任意代码）导入时直接拒收：只扫真正会执行的四组规则。
  String dynamicHit = '';
  for (final group in [ruleSearch, ruleBookInfo, ruleToc, ruleContent]) {
    if (group == null || dynamicHit.isNotEmpty) continue;
    var hit = '';
    void scan(Object? value) {
      if (hit.isNotEmpty) return;
      if (value is String) {
        if (_dynamicRulePattern.hasMatch(value)) {
          hit = value.length > 60 ? value.substring(0, 60) : value;
        }
        return;
      }
      if (value is Map) {
        for (final v in value.values) {
          scan(v);
          if (hit.isNotEmpty) return;
        }
      }
      if (value is List) {
        for (final v in value) {
          scan(v);
          if (hit.isNotEmpty) return;
        }
      }
    }

    scan(group);
    dynamicHit = hit;
  }
  if (dynamicHit.isNotEmpty) {
    errors.add(
      '该源含动态规则（@js:/<js>/webJs/@put:/@get:/{{…}}），本阅读器拒绝执行导入源里的代码：$dynamicHit',
    );
  }

  return NormalizeResult(
    ok: errors.isEmpty,
    source: source,
    errors: errors,
    warnings: warnings,
  );
}

/* ================= 格式门禁：只出 EPUB / TXT ================= */

/// 由 URL 后缀或响应 Content-Type 判断文件格式；不是 EPUB/TXT 返回 null。
String? detectFormat(String? url, String? contentType) {
  final u = (url ?? '').split('?').first.split('#').first.toLowerCase();
  if (u.endsWith('.epub')) return 'epub';
  if (u.endsWith('.txt')) return 'txt';
  final ct = (contentType ?? '').toLowerCase();
  if (ct.contains('application/epub+zip')) return 'epub';
  if (ct.contains('text/plain')) return 'txt';
  return null;
}

/// 明确不支持的文件后缀（搜索结果直接过滤、下载时拒绝，不转格式）。
bool isUnsupportedFileUrl(String? url) {
  final u = (url ?? '').split('?').first.split('#').first.toLowerCase();
  return RegExp(
    r'\.(mobi|azw3|azw|mobi8|pdf|kepub|apk|zip|rar|7z|exe|dmg)$',
  ).hasMatch(u);
}

/// 是否 EPUB/TXT 直接下载链接。
bool isSupportedFileUrl(String? url) {
  final format = detectFormat(url, '');
  return format == 'epub' || format == 'txt';
}

/* ================= 工具 ================= */

/// 相对链接按 base 解析成绝对链接（与 sources.js 的 absUrl 一致）。
String absUrl(String? base, String? href) {
  if (href == null || href.isEmpty) return '';
  try {
    final baseUri = (base == null || base.isEmpty)
        ? null
        : Uri.parse(base);
    final resolved = baseUri == null
        ? Uri.parse(href)
        : baseUri.resolve(href);
    return resolved.toString();
  } catch (_) {
    return href;
  }
}

String fileNameOf(String url) {
  try {
    final path = Uri.parse(url).path;
    final base = path.split('/').last;
    if (base.isEmpty) return 'book';
    return Uri.decodeComponent(base);
  } catch (_) {
    return url
            .split('/')
            .last
            .split('?')
            .first
            .split('#')
            .first
            .isEmpty
        ? 'book'
        : url.split('/').last.split('?').first.split('#').first;
  }
}

String sanitizeFileName(String? name) {
  final cleaned = (name == null || name.isEmpty ? '未命名' : name)
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isEmpty ? '未命名' : cleaned;
}

/* ================= 内置书源（与网页版一致，不内置任何盗版站） ================= */

/// 内置源在启动时同样走 normalizeSource 自检（与 sources.js 一致）；
/// 规则写错会在初始化日志里报出来（见 book_source_store.dart）。
final List<BookSource> builtinSources = () {
  final raws = <Map<String, dynamic>>[
    {
      '_builtin': true,
      'bookSourceName': 'Standard Ebooks',
      'bookSourceGroup': '公共版权',
      'bookSourceUrl': 'https://standardebooks.org',
      'bookSourceType': 0,
      'enabled': true,
      'weight': 10,
      'bookSourceComment': '公共版权英文书，可直接下载 EPUB。',
      'searchUrl': 'https://standardebooks.org/ebooks?query={{key}}',
      'ruleSearch': {
        'bookList': 'ol.ebooks-list > li',
        'name': 'span[property="schema:name"]@text',
        'author': 'p.author span[property="schema:name"]@text',
        'bookUrl': 'p a@href',
        'coverUrl': 'picture img@src',
      },
      'ruleBookInfo': {
        'name': 'h1@text',
        'author': 'p.author span@text',
        'downloadUrls': 'a.epub[href\$=".epub"]@href',
      },
      'note': '公共版权书源，搜索与下载均已实测可用。',
    },
    {
      '_builtin': true,
      'bookSourceName': 'Project Gutenberg',
      'bookSourceGroup': '公共版权',
      'bookSourceUrl': 'https://gutendex.com',
      'bookSourceType': 0,
      'enabled': false,
      'weight': 9,
      'bookSourceComment': 'Gutendex 搜索接口 + Gutenberg 书文件。',
      'searchUrl':
          'https://gutendex.com/books/?search={{key}}&languages=en',
      'ruleSearch': {
        'bookList': r'$.results[*]',
        'name': r'$.title',
        'author': r'$.authors[0].name',
        'intro': r'$.subjects[0]',
        'bookUrl': r'https://gutendex.com/books/{$.id}',
        'coverUrl': r'$.formats.image/jpeg',
      },
      'ruleBookInfo': {
        'downloadUrls': r'$.formats.application/epub+zip',
      },
      'note':
          '默认关闭：沙箱里连不上 gutendex.com（待真机验证）；且书文件在 gutenberg.org 上不放行跨域请求，App 里暂时下不了。',
    },
    {
      '_builtin': true,
      'bookSourceName': '文库8',
      'bookSourceGroup': '轻小说',
      'bookSourceUrl': 'https://www.wenku8.net',
      'bookSourceType': 0,
      'enabled': false,
      'weight': 8,
      'bookSourceComment': '轻小说文库。',
      'searchUrl':
          'https://www.wenku8.net/modules/article/search.php?searchkey={{key}}',
      // ruleSearch 置 null：尚未实测，绝不编造选择器。
      'ruleSearch': null,
      'note':
          '默认关闭：尚未实测——沙箱访问被站点防火墙拦截（403），搜索页选择器未验证；且该站不返回跨域头，App 里直接搜会被浏览器拦截。以后接原生请求或在真机上验证通过后再开。',
    },
  ];
  final out = <BookSource>[];
  for (final raw in raws) {
    final result = normalizeSource(raw);
    if (!result.ok || result.source == null) {
      // 与 sources.js 的 console.warn 对应：Dart 侧只记录，不让坏内置源进列表。
      // ignore: avoid_print
      print('[阅读] 内置书源规则有误：${raw['bookSourceName']} ${result.errors}');
      continue;
    }
    out.add(result.source!);
  }
  return out;
}();
