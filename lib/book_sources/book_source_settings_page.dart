// 阅读 · 书源设置页（book_source_settings_page.dart）
//
// 设置页的书源区：列表、启用 / 停用、导入（粘贴 JSON / 从网址拉取）、
// 仅删自定义源。风格跟着现有设置页走：ContentPanel + FeatureEntry
// 同款的列表项，开关用 Switch.adaptive。
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app_interactions.dart';
import '../app_language.dart';
import '../app_ui.dart';
import '../archive_design.dart';
import '../feature_pages.dart';
import '../library_state.dart';
import 'book_source.dart';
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
    setState(() => _sources = sources);
  }

  Future<void> _toggle(BookSource source, bool on) async {
    await BookSourceStore.instance.setEnabled(source.id, on);
    if (!mounted) return;
    setState(() => source.enabled = on);
  }

  Future<void> _delete(BookSource source) async {
    await BookSourceStore.instance.deleteSource(source.id);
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
              child: ContentPanel(
                child: Row(
                  children: [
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
                        ],
                      ),
                    ),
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
                ),
              ),
            ),
        const SizedBox(height: 14),
        ContentPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppText(
                '导入书源',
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
            ],
          ),
        ),
      ],
    );
  }
}
