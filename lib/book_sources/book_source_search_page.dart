// 阅读 · 找书页（book_source_search_page.dart）
//
// 书架「找书」入口打开的页面：在启用的书源里搜书，下载后进本地书架。
// 只出 EPUB / TXT（引擎层已过滤，这里不再放行其他格式）。
// 风格跟着现有设置页走：GlassHeaderLayout + ContentPanel + AppText。
import 'package:flutter/material.dart';

import '../app_interactions.dart';
import '../app_language.dart';
import '../app_ui.dart';
import '../archive_design.dart';
import '../feature_pages.dart';
import '../local_books.dart';
import 'book_source.dart';
import 'book_source_client.dart';
import 'book_source_detail_page.dart';
import 'book_source_store.dart';

class BookSourceSearchPage extends StatefulWidget {
  const BookSourceSearchPage({
    super.key,
    required this.localBooks,
    this.showHeader = true,
  });

  /// 本地书库（为 null 时只能搜、不能下载入库）。
  final LocalBookStore? localBooks;
  final bool showHeader;

  Widget buildHeader(BuildContext context) => const Align(
    alignment: Alignment.centerLeft,
    child: ArchiveMasthead(title: '找书', code: 'BOOK SOURCES / SEARCH'),
  );

  @override
  State<BookSourceSearchPage> createState() => _BookSourceSearchPageState();
}

class _BookSourceSearchPageState extends State<BookSourceSearchPage> {
  final _query = TextEditingController();
  bool _searching = false;
  List<SourceSearchGroup> _groups = const [];
  String _status = '输入书名或作者，在启用的书源里搜索。只出 EPUB / TXT。';
  final _downloading = <String>{};
  String _progress = '';
  // 翻页：本次搜索的关键词、当前页、是否正在加载下一页、是否已到底。
  String _keyword = '';
  int _currentPage = 1;
  bool _loadingMore = false;
  bool _allLoaded = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final keyword = _query.text.trim();
    if (keyword.isEmpty) {
      showNovelFeedback(context, '先输入要找的书名或作者');
      return;
    }
    setState(() {
      _searching = true;
      _status = '正在搜索…';
      _progress = '';
      _keyword = keyword;
      _currentPage = 1;
      _allLoaded = false;
    });
    try {
      final sources = await BookSourceStore.instance.loadSources();
      final groups = await searchAll(sources, keyword);
      if (!mounted) return;
      final total = groups.fold<int>(0, (sum, g) => sum + g.items.length);
      setState(() {
        _groups = groups;
        _status = total == 0 ? '没有找到相关书籍，换个关键词试试。' : '找到 $total 本书。';
        _allLoaded = total == 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '搜索失败：$e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// 加载更多：按源逐页追加，不重置已有结果；下一页没有任何新结果
  /// 时记为已到底，不再显示加载按钮。
  Future<void> _loadMore() async {
    if (_loadingMore || _allLoaded || _keyword.isEmpty) return;
    setState(() => _loadingMore = true);
    try {
      final sources = await BookSourceStore.instance.loadSources();
      final nextPage = _currentPage + 1;
      final fresh = await searchAll(sources, _keyword, page: nextPage);
      if (!mounted) return;
      var added = 0;
      final merged = _groups.map((group) {
        SourceSearchGroup? hit;
        for (final g in fresh) {
          if (g.source.id == group.source.id) {
            hit = g;
            break;
          }
        }
        if (hit == null || hit.items.isEmpty) return group;
        added += hit.items.length;
        return SourceSearchGroup(
          source: group.source,
          items: [...group.items, ...hit.items],
          error: group.error,
        );
      }).toList(growable: false);
      // 之前没结果的源在下一页出了结果：按原顺序追加到末尾。
      final known = _groups.map((g) => g.source.id).toSet();
      final extra = fresh
          .where((g) => g.items.isNotEmpty && !known.contains(g.source.id))
          .toList(growable: false);
      added += extra.fold<int>(0, (sum, g) => sum + g.items.length);
      final total = merged.fold<int>(0, (sum, g) => sum + g.items.length) +
          extra.fold<int>(0, (sum, g) => sum + g.items.length);
      setState(() {
        _groups = [...merged, ...extra];
        _currentPage = nextPage;
        _allLoaded = added == 0;
        if (added > 0) _status = '找到 $total 本书。';
      });
    } catch (e) {
      if (mounted) showNovelFeedback(context, '加载更多失败：$e');
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _download(BookSource source, SourceBook book) async {
    final local = widget.localBooks;
    if (local == null) {
      showNovelFeedback(context, '本地书库未启用，暂不能下载入库');
      return;
    }
    if (_downloading.contains(book.bookUrl)) return;
    setState(() {
      _downloading.add(book.bookUrl);
      _progress = '正在下载《${book.title}》…';
    });
    try {
      final downloaded = await downloadBook(
        source,
        book,
        onProgress: (progress, message) {
          if (mounted) setState(() => _progress = message);
        },
      );
      final novel = await importDownloadedBook(local, downloaded);
      if (!mounted) return;
      showNovelFeedback(
        context,
        downloaded.assembled
            ? '已加入书架：《${novel.title}》（按章节拼成 TXT${downloaded.failed != null && downloaded.failed! > 0 ? '，${downloaded.failed} 章未取到' : ''}）'
            : '已加入书架：《${novel.title}》',
      );
    } catch (e) {
      if (mounted) showNovelFeedback(context, '下载失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _downloading.remove(book.bookUrl);
          _progress = '';
        });
      }
    }
  }

  void _openDetail(BookSource source, SourceBook book) {
    pushNovelPage<void>(
      context,
      BookSourceDetailPage(
        source: source,
        book: book,
        onDownload: _download,
        isDownloading: (url) => _downloading.contains(url),
      ),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 本页文本样式全部显式定死（颜色跟随主题、无下划线），不依赖继承，
    // 避免外面的残留样式串进来导致标题发红、正文带黄下划线。
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        decoration: TextDecoration.none,
      ),
      child: GlassHeaderLayout(
        showHeader: widget.showHeader,
        header: widget.buildHeader(context),
        body: Column(
          children: [
            Padding(
              padding: featurePadding(context).copyWith(bottom: 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: const InputDecoration(
                        hintText: '输入书名或作者',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GlassTextButton(
                    onPressed: _searching ? null : _search,
                    child: AppText(_searching ? '搜索中…' : '搜索'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: AppText(
                  _progress.isNotEmpty ? _progress : _status,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _groups.isEmpty
                  // 空状态不再重复显示 _status：顶部 12px 提示已经写了，
                  // 这里留空，保持页面干净。
                  ? const SizedBox.shrink()
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 120),
                      children: [
                        for (final group in _groups) ...[
                          if (group.error.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: ContentPanel(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText(
                                      group.source.bookSourceName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    AppText(
                                      '搜索失败：${group.error}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          for (final book in group.items)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: GestureDetector(
                                onTap: () => _openDetail(group.source, book),
                                child: ContentPanel(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: AppText(
                                              book.title,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          if (book.format != null)
                                            AppText(
                                              book.format!.toUpperCase(),
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (book.author.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        AppText(
                                          book.author,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                      if (book.intro.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        AppText(
                                          book.intro,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          AppText(
                                            '来源：${book.sourceName}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                          ),
                                          const Spacer(),
                                          GlassTextButton(
                                            onPressed:
                                                _downloading.contains(book.bookUrl)
                                                ? null
                                                : () => _download(
                                                    group.source,
                                                    book,
                                                  ),
                                            child: AppText(
                                              _downloading.contains(book.bookUrl)
                                                  ? '下载中…'
                                                  : '下载',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                ),
                            ),
                        ],
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 8),
                          child: Center(
                            child: _allLoaded
                                ? AppText(
                                    '没有更多了',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  )
                                : GlassTextButton(
                                    onPressed: _loadingMore ? null : _loadMore,
                                    child: AppText(
                                      _loadingMore ? '正在加载…' : '加载更多',
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
