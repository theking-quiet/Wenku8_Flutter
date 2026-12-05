import 'dart:io';

import 'package:flutter/services.dart';

import 'book_documents.dart';
import 'catalog.dart';
import 'local_books.dart';

/// 单条导入提醒（书名 + 文案）。
typedef LocalImportNotice = ({String name, String message});

/// 单条导入失败（文件名 + 原因）。
typedef LocalImportFailure = ({String name, String message});

/// 一次导入的结果汇总。
class LocalImportReport {
  const LocalImportReport({
    required this.bookIds,
    required this.added,
    required this.existing,
    this.failures = const [],
    this.notices = const [],
  });

  final List<int> bookIds;
  final int added;
  final int existing;
  final List<LocalImportFailure> failures;
  final List<LocalImportNotice> notices;

  String get summary {
    final parts = <String>[];
    if (added > 0) parts.add('已导入 $added 本');
    if (existing > 0) parts.add('$existing 本已在书库');
    if (failures.isNotEmpty) parts.add('${failures.length} 个文件未导入');
    if (notices.isNotEmpty) parts.add('${notices.length} 条提醒');
    if (parts.isEmpty) return '没有新书导入';
    return parts.join('，');
  }
}

/// 按导入顺序逐个导入；单本失败只记失败，不中断整批。
///
/// 重建实现：本仓库公开快照从未提交过原文件（上游 master、各 tag 均无），
/// 行为按调用方（local_book_importer.dart、local_import_review.dart、
/// book_open_monitor.dart）逐一核对：带引用/来源引用的选书走 importSelection，
/// 纯路径文件走 importFile；added 为本次新进书库的本数，existing 为已在
/// 书库的本数；releaseSources 时用后释放已导入的来源，释放失败交
/// onCleanupFailed 留待重试。
Future<LocalImportReport> importLocalDocuments({
  required List<BookDocumentSelection> selections,
  required BookDocuments documents,
  required LocalBookStore books,
  required Future<Novel> Function(String name, String path) importFile,
  required Future<Novel> Function(BookDocumentSelection selected)
  importSelection,
  required bool releaseSources,
  required void Function(Iterable<BookDocumentSelection>) onCleanupFailed,
  required void Function(int done, int total) onProgress,
}) async {
  final known = books.originals.map((book) => book.id).toSet();
  final bookIds = <int>[];
  var added = 0;
  var existing = 0;
  final failures = <LocalImportFailure>[];
  final imported = <BookDocumentSelection>[];
  for (var i = 0; i < selections.length; i++) {
    final selection = selections[i];
    try {
      if (selection.error case final error?) {
        failures.add((name: selection.name, message: error));
      } else {
        final novel =
            selection.reference != null || selection.originReference != null
                ? await importSelection(selection)
                : await importFile(selection.name, selection.path!);
        bookIds.add(novel.id);
        if (known.add(novel.id)) {
          added++;
        } else {
          existing++;
        }
        imported.add(selection);
      }
    } catch (error) {
      failures.add((
        name: selection.name,
        message: _importFailureMessage(error),
      ));
    } finally {
      onProgress(i + 1, selections.length);
    }
  }
  if (releaseSources && imported.isNotEmpty) {
    try {
      await documents.releaseBooks(imported);
    } catch (_) {
      onCleanupFailed(imported);
    }
  }
  return LocalImportReport(
    bookIds: bookIds,
    added: added,
    existing: existing,
    failures: failures,
  );
}

String _importFailureMessage(Object error) => switch (error) {
  FormatException e => e.message.isEmpty ? '导入的数据格式有误' : e.message,
  PlatformException e => e.message ?? '文件操作失败，请重新选择原书',
  FileSystemException _ => '无法读取或保存原书，请检查文件与存储空间',
  _ => '导入失败，请重试',
};

/// 同系列分卷的合并建议。
class LocalImportGroup {
  const LocalImportGroup({
    required this.seed,
    required this.needsTarget,
    required this.title,
    required this.volumes,
    this.targetId,
  });

  /// 该组在界面里的键：组内第一本刚导入的分卷。
  final int seed;

  /// 是否需要用户先选合订本（已有合订本时为 false）。
  final bool needsTarget;

  final String title;

  /// 合订本的全部卷（书名 + 书号），含未参与本次导入的卷。
  final List<({int bookId, String title})> volumes;

  /// 已有合订本的书号；没有时为 null。
  final int? targetId;
}

/// 从刚导入的书里找出属于已有合订本的组；未成系列的书不建组。
List<LocalImportGroup> localImportGroups(
  LocalBookStore books,
  Iterable<int> bookIds,
) {
  final groups = <LocalImportGroup>[];
  final seen = <int>{};
  for (final id in bookIds) {
    final series = books.seriesFor(id);
    if (series == null || !seen.add(series.id)) continue;
    final volumes = [
      for (final volume in series.volumes)
        (bookId: volume.bookId, title: volume.title),
    ];
    if (volumes.length < 2) continue;
    groups.add(
      LocalImportGroup(
        seed: id,
        needsTarget: false,
        title: series.title,
        volumes: volumes,
        targetId: series.id,
      ),
    );
  }
  return groups;
}
