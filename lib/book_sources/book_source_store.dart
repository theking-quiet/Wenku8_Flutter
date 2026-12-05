// 阅读 · 书源存储（book_source_store.dart）
//
// 由网页版 sources.js v1.2.0 的存储部分直译：loadStored /
// effectiveSources / findSource / setEnabled / deleteSource /
// addSources / importSourcesJson / importFromUrl。
//
// 存储方案（先读了分叉里现有的持久化方式再定）：
//  - 分叉里本地持久化以 SharedPreferences 为主（LibraryState、
//    ListeningStore、AppUpdates 都用 SharedPreferences.getInstance()），
//    本地书文件走应用文档目录。书源配置是小 JSON，跟 SharedPreferences
//    走，不另建文件或数据库。
//  - 存储键与网页版一致：'sources-v1'；值是 JSON 字符串，结构与网页版
//    的 stored 对象一致：{custom: [...], enabled: {id: bool},
//    deletedBuiltin: [id]}。自定义源以 normalize 后的完整形态存放。
//  - 初始化顺序问题不存在：SharedPreferences 是无模式键值存储，
//    不像 sources.js 的 IndexedDB 那样假定 app.js 已先建好 store；
//    本 store 首次使用时懒加载（ensureLoaded），main.dart 不需要加
//    任何初始化调用。
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'book_source.dart';
import 'book_source_client.dart';

/// 导入结果（与 sources.js 的 importSourcesJson 返回一致）。
class SourceImportResult {
  const SourceImportResult({
    required this.ok,
    required this.sources,
    required this.errors,
    required this.warnings,
  });

  final bool ok;
  final List<BookSource> sources;
  final List<String> errors;
  final List<String> warnings;
}

/// 书源配置的唯一入口（单例）。所有公开方法都会先 ensureLoaded。
class BookSourceStore {
  BookSourceStore._();

  static final BookSourceStore instance = BookSourceStore._();

  static const String storeKey = 'sources-v1';

  bool _loaded = false;
  List<BookSource> _custom = [];
  Map<String, bool> _enabled = {};
  List<String> _deletedBuiltin = [];

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storeKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final custom = decoded['custom'];
          if (custom is List) {
            _custom = custom
                .whereType<Map<String, dynamic>>()
                .map((item) {
                  try {
                    return BookSource.fromJson(item);
                  } catch (_) {
                    return null;
                  }
                })
                .whereType<BookSource>()
                .toList(growable: true);
          }
          final enabled = decoded['enabled'];
          if (enabled is Map) {
            _enabled = enabled.map(
              (key, value) =>
                  MapEntry(key.toString(), value == true),
            );
          }
          final deleted = decoded['deletedBuiltin'];
          if (deleted is List) {
            _deletedBuiltin = deleted
                .map((v) => v.toString())
                .toList(growable: true);
          }
        }
      } catch (_) {
        // 存坏了就按空配置走，不让书源功能把 App 拖垮。
        _custom = [];
        _enabled = {};
        _deletedBuiltin = [];
      }
    }
    _loaded = true;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      storeKey,
      jsonEncode(<String, dynamic>{
        'custom': _custom.map((s) => s.toJson()).toList(growable: false),
        'enabled': _enabled,
        'deletedBuiltin': _deletedBuiltin,
      }),
    );
  }

  List<BookSource> _effective() {
    final list = <BookSource>[];
    for (final builtin in builtinSources) {
      if (_deletedBuiltin.contains(builtin.id)) continue;
      var source = builtin;
      if (_enabled.containsKey(source.id)) {
        source = source.copyWith(enabled: _enabled[source.id]!);
      }
      list.add(source);
    }
    list.addAll(_custom);
    list.sort((a, b) => b.weight.compareTo(a.weight));
    return list;
  }

  /// 读出全部生效书源（内置 + 自定义，按 weight 倒序）。
  Future<List<BookSource>> loadSources() async {
    await _ensureLoaded();
    return _effective();
  }

  Future<List<BookSource>> getSources() => loadSources();

  Future<BookSource?> findSource(String id) async {
    final all = await loadSources();
    for (final source in all) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// 启用 / 停用。内置源只记覆盖表（本体不动）；自定义源同时改本体。
  Future<void> setEnabled(String id, bool on) async {
    await _ensureLoaded();
    _enabled[id] = on;
    for (final custom in _custom) {
      if (custom.id == id) custom.enabled = on;
    }
    await _save();
  }

  /// 批量启用 / 停用：一次改完、一次写盘（原版 enableSelection /
  /// disableSelection 的思路）。
  Future<void> setEnabledBatch(Iterable<String> ids, bool on) async {
    await _ensureLoaded();
    final idSet = ids.toSet();
    for (final id in idSet) {
      _enabled[id] = on;
    }
    for (final custom in _custom) {
      if (idSet.contains(custom.id)) custom.enabled = on;
    }
    await _save();
  }

  /// 删除一条源。按任务要求：界面只删自定义源；内置源删了会进
  /// deletedBuiltin（与 sources.js 的 deleteSource 一致），但本 App
  /// 的设置页不提供内置源的删除入口。
  Future<void> deleteSource(String id) async {
    await _ensureLoaded();
    final index = _custom.indexWhere((s) => s.id == id);
    if (index >= 0) {
      _custom.removeAt(index);
    } else if (builtinSources.any((b) => b.id == id)) {
      if (!_deletedBuiltin.contains(id)) _deletedBuiltin.add(id);
    }
    await _save();
  }

  /// 批量加入已校验过的源（跳过已存在的 id）。
  Future<({List<String> added, List<String> skipped})> addSources(
    List<BookSource> list,
  ) async {
    await _ensureLoaded();
    final added = <String>[];
    final skipped = <String>[];
    final existing = _effective();
    for (final source in list) {
      if (existing.any((x) => x.id == source.id)) {
        skipped.add(source.bookSourceName);
        continue;
      }
      _custom.add(source);
      added.add(source.bookSourceName);
    }
    await _save();
    return (added: added, skipped: skipped);
  }

  /// 解析一段导入 JSON（单个对象或数组），只做校验，不写存储。
  /// 有警告的源会被标成停用并在 note 里写明原因（与 sources.js 一致）。
  SourceImportResult importSourcesJson(String text) {
    dynamic data;
    try {
      data = jsonDecode(text);
    } catch (e) {
      return SourceImportResult(
        ok: false,
        sources: const [],
        errors: ['JSON 解析失败：$e'],
        warnings: const [],
      );
    }
    final arr = data is List ? data : <dynamic>[data];
    final sources = <BookSource>[];
    final errors = <String>[];
    final warnings = <String>[];
    for (var idx = 0; idx < arr.length; idx++) {
      final raw = arr[idx];
      final result = normalizeSource(raw);
      if (!result.ok || result.source == null) {
        errors.add('第 ${idx + 1} 个：${result.errors.join('；')}');
        continue;
      }
      var source = result.source!;
      if (result.warnings.isNotEmpty) {
        // 有警告的源默认停用，并在 note 里写明原因（与 sources.js 一致）。
        final noteSuffix = result.warnings.join('；');
        source = source.copyWith(
          enabled: false,
          note: source.note.isEmpty
              ? noteSuffix
              : '${source.note}；$noteSuffix',
        );
        warnings.add('${source.bookSourceName}：${result.warnings.join('；')}');
      }
      sources.add(source);
    }
    return SourceImportResult(
      ok: sources.isNotEmpty,
      sources: sources,
      errors: errors,
      warnings: warnings,
    );
  }

  /// 从网址拉一段书源 JSON 再导入（与 sources.js 的 importFromUrl 一致）。
  Future<SourceImportResult> importFromUrl(String url) async {
    final page = await fetchPage(url);
    return importSourcesJson(page.text);
  }
}
