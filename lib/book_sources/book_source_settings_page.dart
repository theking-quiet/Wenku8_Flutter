// 阅读 · 书源设置页（book_source_settings_page.dart）
//
// 设置页的书源区：导入（粘贴 JSON / 从网址拉取）、导出、校验、批量
// 启用 / 停用、列表、仅删自定义源。导入与导出放在最上面、列表之前，
// 不用翻到底才找得到。
// 校验只标记、不自动停用，由用户决定去留；校验结果只在本次页面里
// 显示，离开即清。风格跟着现有设置页走：ContentPanel + FeatureEntry
// 同款的列表项，开关用 Switch.adaptive，选择用 Checkbox.adaptive。
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_interactions.dart';
import '../app_language.dart';
import '../app_ui.dart';
import '../archive_design.dart';
import '../feature_pages.dart';
import '../library_state.dart';
import '../local_platform.dart';
import 'book_source.dart';
import 'book_source_client.dart';
import 'book_source_store.dart';

class BookSourceSettingsPage extends StatefulWidget {
  const BookSourceSettingsPage({super.key, required this.state});

  final LibraryState state;

  @override
  State<BookSourceSettingsPage> createState() =>
      _BookSourceSettingsPageState();
}

class _BookSourceSettingsPageState extends State<BookSourceSettingsPage> {
  final _jsonController = TextEditingController();
  final _urlController = TextEditingController();
  List<BookSource>? _sources;
  bool _importing = false;

  // 选择模式（批量启用 / 停用 / 导出）。
  bool _selecting = false;
  final _selected = <String>{};

  // 校验（本次页面内有效，离开即清；只标记、不自动停用）。
  bool _checking = false;
  int _checkedCount = 0;
  int _checkTotal = 0;
  final _checks = <String, SourceCheckResult>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _jsonController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final sources = await BookSourceStore.instance.loadSources();
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _selected.removeWhere(
        (id) => !sources.any((source) => source.id == id),
      );
      _checks.removeWhere(
        (id, _) => !sources.any((source) => source.id == id),
      );
    });
  }

  Future<void> _toggle(BookSource source, bool on) async {
    await BookSourceStore.instance.setEnabled(source.id, on);
    if (!mounted) return;
    setState(() => source.enabled = on);
  }

  Future<void> _delete(BookSource source) async {
    await BookSourceStore.instance.deleteSource(source.id);
    _selected.remove(source.id);
    _checks.remove(source.id);
    await _reload();
    if (mounted) showNovelFeedback(context, '已删除「${source.bookSourceName}」');
  }

  Future<void> _importJson() async {
    final text = _jsonController.text.trim();
    if (text.isEmpty) {
      showNovelFeedback(context, '先粘贴书源 JSON');
      return;
    }
    setState(() => _importing = true);
    try {
      final result = BookSourceStore.instance.importSourcesJson(text);
      await _finishImport(result);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      showNovelFeedback(context, '先输入书源 JSON 的网址');
      return;
    }
    setState(() => _importing = true);
    try {
      final result = await BookSourceStore.instance.importFromUrl(url);
      await _finishImport(result);
    } catch (e) {
      if (mounted) showNovelFeedback(context, '拉取失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _finishImport(SourceImportResult result) async {
    if (result.sources.isNotEmpty) {
      final added = await BookSourceStore.instance.addSources(result.sources);
      await _reload();
      if (!mounted) return;
      final parts = <String>[];
      if (added.added.isNotEmpty) parts.add('已导入：${added.added.join('、')}');
      if (added.skipped.isNotEmpty) parts.add('已存在，跳过：${added.skipped.join('、')}');
      if (result.warnings.isNotEmpty) {
        parts.add('提醒：${result.warnings.join('；')}');
      }
      if (result.errors.isNotEmpty) {
        parts.add('${result.errors.length} 条失败：${result.errors.first}');
      }
      showNovelFeedback(context, parts.join('\n'));
      _jsonController.clear();
      _urlController.clear();
      return;
    }
    if (!mounted) return;
    showNovelFeedback(
      context,
      result.errors.isNotEmpty ? '导入失败：${result.errors.join('；')}' : '没有可导入的书源',
    );
  }

  /// 导出书源：选择态下只导已选的，否则导全部。存成 Legado 规则 JSON
  /// 文件（备份页同款存文件方式），没有存文件能力的平台改走剪贴板。
  Future<void> _exportSources() async {
    final sources = _sources;
    if (sources == null || sources.isEmpty) {
      showNovelFeedback(context, '暂无书源可导出');
      return;
    }
    final targets = _selecting
        ? sources.where((s) => _selected.contains(s.id)).toList()
        : sources;
    if (targets.isEmpty) {
      showNovelFeedback(context, '先选要导出的书源');
      return;
    }
    final json = jsonEncode(
      targets.map((s) => s.exportSource()).toList(growable: false),
    );
    final date = DateTime.now().toIso8601String().substring(0, 10);
    try {
      if (LocalPlatform.fileActions) {
        final saved = await LocalPlatform.exportBackup(
          json,
          'book-sources-$date.json',
        );
        if (!mounted) return;
        showNovelFeedback(
          context,
          saved ? '已导出 ${targets.length} 条书源' : '导出已取消',
        );
      } else {
        await Clipboard.setData(ClipboardData(text: json));
        if (!mounted) return;
        showNovelFeedback(
          context,
          '已复制 ${targets.length} 条书源，可粘贴保存',
        );
      }
    } catch (_) {
      if (mounted) showNovelFeedback(context, '导出失败，请重试');
    }
  }

  /// 校验全部：逐条按搜索规则实搜探活，失败的只标出来、不自动停用。
  Future<void> _startCheck() async {
    final sources = _sources;
    if (sources == null || sources.isEmpty) {
      showNovelFeedback(context, '暂无书源可校验');
      return;
    }
    setState(() {
      _checking = true;
      _checkedCount = 0;
      _checkTotal = sources.length;
      _checks.clear();
    });
    await checkSources(
      sources,
      onResult: (done, total, source, result) {
        if (!mounted) return;
        setState(() {
          _checks[source.id] = result;
          _checkedCount = done;
          _checkTotal = total;
        });
      },
    );
    if (!mounted) return;
    final passed = _checks.values
        .where((r) => r.state == SourceCheckState.passed)
        .length;
    final failed = _checks.values
        .where((r) => r.state == SourceCheckState.failed)
        .length;
    setState(() => _checking = false);
    showNovelFeedback(context, '校验完成：$passed 条可用，$failed 条失败');
  }

  void _enterSelection({String? initial}) {
    setState(() {
      _selecting = true;
      if (initial != null) _selected.add(initial);
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelect(BookSource source) {
    setState(() {
      if (_selected.contains(source.id)) {
        _selected.remove(source.id);
      } else {
        _selected.add(source.id);
      }
    });
  }

  void _selectAll() {
    final sources = _sources;
    if (sources == null) return;
    setState(() {
      if (_selected.length == sources.length) {
        _selected.clear();
      } else {
        _selected.addAll(sources.map((s) => s.id));
      }
    });
  }

  Future<void> _batchSetEnabled(bool on) async {
    if (_selected.isEmpty) {
      showNovelFeedback(context, '先选要操作的书源');
      return;
    }
    final count = _selected.length;
    await BookSourceStore.instance.setEnabledBatch(_selected, on);
    if (!mounted) return;
    setState(() {
      for (final source in _sources ?? const <BookSource>[]) {
        if (_selected.contains(source.id)) source.enabled = on;
      }
    });
    showNovelFeedback(context, on ? '已启用 $count 条书源' : '已停用 $count 条书源');
  }

  Widget _checkLine(BookSource source) {
    final result = _checks[source.id];
    if (result == null || result.state == SourceCheckState.needsCheck) {
      return const SizedBox.shrink();
    }
    final String text;
    final Color color;
    switch (result.state) {
      case SourceCheckState.passed:
        text = '校验通过 · ${result.respondMs ?? 0}ms';
        color = Theme.of(context).colorScheme.onSurfaceVariant;
      case SourceCheckState.failed:
        text = '校验失败：${result.error}';
        color = Theme.of(context).colorScheme.error;
      case SourceCheckState.uncheckable:
        text = '无法校验：没有搜索规则';
        color = Theme.of(context).colorScheme.onSurfaceVariant;
      case SourceCheckState.needsCheck:
        return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: AppText(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: color),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    return ListView(
      key: const PageStorageKey('settings-book-sources'),
      padding: featurePadding(context),
      children: [
        AppText(
          '只出 EPUB / TXT；含动态规则（@js: 等）、需要登录、音频 / 图片源会被拒收；仅可删除自定义源。',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        // 导入与导出放在最上面、列表之前。
        ContentPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppText(
                '导入与导出',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _jsonController,
                maxLines: 5,
                minLines: 3,
                decoration: const InputDecoration(
                  hintText: '粘贴 Legado 书源 JSON（单个或数组）',
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.all(12),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  GlassTextButton(
                    onPressed: _importing ? null : _importJson,
                    child: AppText(_importing ? '导入中…' : '导入 JSON'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlController,
                decoration: const InputDecoration(
                  hintText: '或输入书源 JSON 的网址',
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  GlassTextButton(
                    onPressed: _importing ? null : _importUrl,
                    child: AppText(_importing ? '拉取中…' : '从网址导入'),
                  ),
                ],
              ),
              const Divider(height: 24),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  GlassTextButton(
                    onPressed: _importing || _checking ? null : _exportSources,
                    child: const AppText('导出书源'),
                  ),
                  GlassTextButton(
                    onPressed: _importing || _checking ? null : _startCheck,
                    child: AppText(_checking ? '校验中…' : '校验全部'),
                  ),
                  GlassTextButton(
                    onPressed: _importing || _checking
                        ? null
                        : (_selecting ? _exitSelection : _enterSelection),
                    child: AppText(_selecting ? '完成' : '选择'),
                  ),
                ],
              ),
              if (_checking) ...[
                const SizedBox(height: 10),
                AppText(
                  '正在校验 $_checkedCount/$_checkTotal…',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_selecting)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ContentPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(
                    '已选 ${_selected.length} 个',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      GlassTextButton(
                        onPressed: _selectAll,
                        child: AppText(
                          _sources != null &&
                                  _selected.length == _sources!.length
                              ? '取消全选'
                              : '全选',
                        ),
                      ),
                      GlassTextButton(
                        onPressed: () => _batchSetEnabled(true),
                        child: const AppText('启用'),
                      ),
                      GlassTextButton(
                        onPressed: () => _batchSetEnabled(false),
                        child: const AppText('停用'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (sources != null && sources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppText(
              '书源（${sources.length}）',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (sources == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: AppText('正在加载书源…')),
          )
        else if (sources.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: AppText('暂无书源')),
          )
        else
          for (final source in sources)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GestureDetector(
                onTap: _selecting ? () => _toggleSelect(source) : null,
                onLongPress: _selecting
                    ? null
                    : () => _enterSelection(initial: source.id),
                child: ContentPanel(
                  child: Row(
                    children: [
                      if (_selecting) ...[
                        Checkbox.adaptive(
                          value: _selected.contains(source.id),
                          onChanged: (_) => _toggleSelect(source),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: AppText(
                                    source.bookSourceName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (source.isBuiltin)
                                  AppText(
                                    '内置',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                            if (source.bookSourceGroup.isNotEmpty ||
                                source.note.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              AppText(
                                [
                                  source.bookSourceGroup,
                                  if (source.note.isNotEmpty) source.note,
                                ].where((s) => s.isNotEmpty).join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                            _checkLine(source),
                          ],
                        ),
                      ),
                      if (!_selecting) ...[
                        const SizedBox(width: 8),
                        Switch.adaptive(
                          value: source.enabled,
                          onChanged: (value) => _toggle(source, value),
                        ),
                        if (!source.isBuiltin)
                          IconButton(
                            key: ValueKey(
                              'book-source-delete-${source.bookSourceName}',
                            ),
                            tooltip: '删除该书源',
                            icon: const Icon(CupertinoIcons.trash, size: 18),
                            onPressed: () => _delete(source),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
