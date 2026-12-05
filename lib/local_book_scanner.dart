import 'book_documents.dart';
import 'local_import_batch.dart';

/// 一次文件夹扫描的结果汇总。
class LocalScanResult {
  const LocalScanResult({
    required this.report,
    required this.total,
    required this.unchanged,
    required this.warnings,
    required this.pending,
  });

  final LocalImportReport report;
  final int total;
  final int unchanged;
  final List<String> warnings;
  final int pending;

  String get summary {
    final parts = <String>[];
    if (report.added > 0) parts.add('已导入 ${report.added} 本');
    if (report.existing > 0) parts.add('${report.existing} 本已在书库');
    if (report.failures.isNotEmpty) {
      parts.add('${report.failures.length} 个文件未导入');
    }
    if (unchanged > 0) parts.add('$unchanged 本未变化');
    if (warnings.isNotEmpty) parts.add('${warnings.length} 条提醒');
    if (pending > 0) parts.add('还有 $pending 本未处理');
    if (parts.isEmpty) return '文件夹里没有新书';
    return parts.join('，');
  }
}

/// 逐个导入扫描到的书；单本失败只记失败，不中断整批。
///
/// 重建实现：本仓库公开快照从未提交过原文件（上游 master、各 tag 均无），
/// 行为按调用方（local_book_importer.dart）核对：linkText 时用
/// linkScanBook 关联原文件，否则用 stageScanBook 暂存；每本的导入结果
/// 由 importSource 返回并合并；current() 为 false 时提前停下。
Future<LocalScanResult> scanLocalBooks({
  required BookDocuments documents,
  required BookScanSnapshot snapshot,
  required Set<String> selectedTokens,
  required bool linkText,
  required Future<LocalImportReport> Function(BookDocumentSelection source)
  importSource,
  required bool Function() current,
  required void Function(int done, int total) onProgress,
}) async {
  final selected = [
    for (final book in snapshot.books)
      if (selectedTokens.contains(book.token)) book,
  ];
  final bookIds = <int>[];
  var added = 0;
  var existing = 0;
  final failures = <LocalImportFailure>[];
  final notices = <LocalImportNotice>[];
  var done = 0;
  for (final book in selected) {
    if (!current()) break;
    try {
      final selection = linkText
          ? await documents.linkScanBook(book.token)
          : await documents.stageScanBook(book.token);
      final report = await importSource(selection);
      bookIds.addAll(report.bookIds);
      added += report.added;
      existing += report.existing;
      failures.addAll(report.failures);
      notices.addAll(report.notices);
    } catch (error) {
      failures.add((
        name: book.name,
        message: error is FormatException && error.message.isNotEmpty
            ? error.message
            : '导入失败，请重试',
      ));
    } finally {
      done++;
      onProgress(done, selected.length);
    }
  }
  return LocalScanResult(
    report: LocalImportReport(
      bookIds: bookIds,
      added: added,
      existing: existing,
      failures: failures,
      notices: notices,
    ),
    total: snapshot.total,
    unchanged: snapshot.unchanged,
    warnings: snapshot.warnings,
    pending: selected.length - done,
  );
}
