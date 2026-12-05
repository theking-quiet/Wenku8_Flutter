import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'book_documents.dart';
import 'local_book_scanner.dart';

/// 文件夹扫描页：显示扫描进度、结果或失败原因，可再次发起扫描。
///
/// 原生扫描入口目前暂不可用（BookFolderScanner 为占位实现），打开本页后
/// 点“开始扫描”会显示失败原因；单本导入不受影响。
class LocalScanPage extends StatefulWidget {
  const LocalScanPage({
    super.key,
    required this.documents,
    required this.changes,
    required this.isBusy,
    required this.progress,
    required this.result,
    required this.failure,
    required this.onScan,
  });

  final BookDocuments documents;
  final Listenable changes;
  final bool Function() isBusy;
  final (int, int)? Function() progress;
  final LocalScanResult? Function() result;
  final String? Function() failure;
  final Future<void> Function(BuildContext context) onScan;

  @override
  State<LocalScanPage> createState() => _LocalScanPageState();
}

class _LocalScanPageState extends State<LocalScanPage> {
  @override
  Widget build(BuildContext context) => PopScope<void>(
    child: Scaffold(
      body: Atmosphere(
        child: GlassHeaderLayout(
          header: ArchiveHeaderBar(
            leading: GlassIconButton(
              icon: CupertinoIcons.back,
              label: '返回',
              onPressed: () => Navigator.pop(context),
            ),
            title: const ArchiveRouteTitle(
              title: '扫描文件夹',
              code: 'LOCAL / SCAN',
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  24,
                  MediaQuery.paddingOf(context).top +
                      FrostedHeader.toolbarHeight +
                      24,
                  24,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  AnimatedBuilder(
                    animation: widget.changes,
                    builder: (context, _) {
                      final result = widget.result();
                      final failure = widget.failure();
                      final progress = widget.progress();
                      final busy = widget.isBusy();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (busy) ...[
                            const AppText(
                              '正在扫描…',
                              style: TextStyle(fontSize: 17, height: 1.6),
                            ),
                            const SizedBox(height: 12),
                            if (progress != null)
                              AppText(
                                '已处理 ${progress.$1} / ${progress.$2} 本',
                                style: const TextStyle(height: 1.6),
                              ),
                            const SizedBox(height: 12),
                            const LinearProgressIndicator(),
                          ] else if (result != null) ...[
                            AppText(
                              result.summary,
                              style: const TextStyle(
                                fontSize: 17,
                                height: 1.6,
                              ),
                            ),
                          ] else if (failure != null) ...[
                            AppText(
                              failure,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.6,
                                color: Theme.of(
                                  context,
                                ).colorScheme.error,
                              ),
                            ),
                          ] else ...[
                            const AppText(
                              '扫描导入目录里的新书，TXT 与 EPUB 会出现在待选列表里。',
                              style: TextStyle(fontSize: 17, height: 1.6),
                            ),
                          ],
                          const SizedBox(height: 28),
                          GlassPillButton(
                            key: const ValueKey('local-scan-start'),
                            icon: CupertinoIcons.doc_text,
                            label: busy ? '正在扫描' : '开始扫描',
                            onPressed: busy
                                ? null
                                : () => widget.onScan(context),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
