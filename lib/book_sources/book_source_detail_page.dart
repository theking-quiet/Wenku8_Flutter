// 阅读 · 找书结果详情页（book_source_detail_page.dart）
//
// 点搜索结果卡片打开：完整简介、作者、格式、来源、目录列表。
// 目录用引擎方法 fetchBookInfo / fetchToc；源没有目录规则时只显示简介，不报错。
// 下载走搜索页传进来的 onDownload（与列表下载同一条逻辑）。
// 样式跟找书页走：GlassHeaderLayout + ContentPanel + AppText，干净简洁。
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app_language.dart';
import '../app_ui.dart';
import '../feature_pages.dart';
import 'book_source.dart';
import 'book_source_client.dart';

class BookSourceDetailPage extends StatefulWidget {
  const BookSourceDetailPage({
    super.key,
    required this.source,
    required this.book,
    required this.onDownload,
    required this.isDownloading,
  });

  final BookSource source;
  final SourceBook book;
  final Future<void> Function(BookSource source, SourceBook book) onDownload;
  final bool Function(String bookUrl) isDownloading;

  @override
  State<BookSourceDetailPage> createState() => _BookSourceDetailPageState();
}

class _BookSourceDetailPageState extends State<BookSourceDetailPage> {
  late SourceBook _book = widget.book;
  List<ChapterRef>? _chapters;
  bool _loadingToc = false;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // 先取详情（补简介/作者/目录地址/直接下载链接），没有详情规则时原样返回。
    SourceBook book = widget.book;
    try {
      book = await fetchBookInfo(widget.source, widget.book);
    } catch (_) {
      // 详情取不到：用搜索结果里的书名/作者/简介继续显示。
    }
    if (!mounted) return;
    setState(() => _book = book);
    // 再取目录；源没有目录规则时 fetchToc 会抛错——只显示简介，不报错。
    setState(() => _loadingToc = true);
    try {
      final chapters = await fetchToc(widget.source, book);
      if (!mounted) return;
      setState(() => _chapters = chapters);
    } catch (_) {
      // 没有目录：不显示目录区。
    } finally {
      if (mounted) setState(() => _loadingToc = false);
    }
  }

  Future<void> _onDownloadPressed() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await widget.onDownload(widget.source, _book);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 与找书页一致：文本样式显式定死（颜色跟随主题、无下划线）。
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        decoration: TextDecoration.none,
      ),
      child: GlassHeaderLayout(
        header: ArchiveHeaderBar(
          leading: GlassIconButton(
            icon: CupertinoIcons.back,
            label: '返回',
            onPressed: () => Navigator.pop(context),
          ),
          title: const AppText(
            '图书详情',
            style: TextStyle(
              fontSize: 18,
              height: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        body: ListView.builder(
          padding: featurePadding(context),
          itemCount: _chapters == null ? 1 : _chapters!.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) return _info(context);
            final chapter = _chapters![index - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 34,
                    child: AppText(
                      '$index',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: AppText(
                      chapter.name,
                      style: const TextStyle(fontSize: 14, height: 1.5),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _info(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final downloading =
        _downloading || widget.isDownloading(_book.bookUrl);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppText(
          _book.title,
          style: const TextStyle(
            fontSize: 20,
            height: 1.3,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (_book.author.isNotEmpty)
              Expanded(
                child: AppText(
                  _book.author,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (_book.format != null)
              AppText(
                _book.format!.toUpperCase(),
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        AppText(
          '来源：${_book.sourceName}',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        GlassTextButton(
          onPressed: downloading ? null : _onDownloadPressed,
          child: AppText(downloading ? '下载中…' : '下载'),
        ),
        if (_book.intro.isNotEmpty) ...[
          const SizedBox(height: 20),
          AppText(
            _book.intro,
            style: const TextStyle(fontSize: 14, height: 1.7),
          ),
        ],
        const SizedBox(height: 24),
        if (_loadingToc)
          AppText(
            '目录加载中…',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          )
        else if (_chapters != null && _chapters!.isNotEmpty)
          AppText(
            '目录 · 共 ${_chapters!.length} 章',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}
