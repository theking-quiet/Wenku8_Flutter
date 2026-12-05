import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_ui.dart';
import 'book_documents.dart';

/// 扫描结果待选页：勾选要导入的书，确认后返回选中的 token 集合。
class LocalScanSelection extends StatefulWidget {
  const LocalScanSelection({super.key, required this.snapshot});

  final BookScanSnapshot snapshot;

  @override
  State<LocalScanSelection> createState() => _LocalScanSelectionState();
}

class _LocalScanSelectionState extends State<LocalScanSelection> {
  late final _selected = {
    for (final book in widget.snapshot.books) book.token,
  };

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
              title: '选择要导入的书',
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
                  for (final book in widget.snapshot.books)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: ContentPanel(
                        child: Row(
                          children: [
                            Expanded(
                              child: AppText(
                                book.name,
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.6,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            AppControls.toggle(
                              context,
                              key: ValueKey(
                                'scan-select-${book.token}',
                              ),
                              value: _selected.contains(book.token),
                              onChanged: (value) => setState(() {
                                if (value) {
                                  _selected.add(book.token);
                                } else {
                                  _selected.remove(book.token);
                                }
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (widget.snapshot.books.isEmpty)
                    const AppText(
                      '文件夹里没有新书。',
                      style: TextStyle(fontSize: 17, height: 1.6),
                    ),
                  const SizedBox(height: 28),
                  GlassPillButton(
                    key: const ValueKey('local-scan-confirm'),
                    icon: CupertinoIcons.checkmark,
                    label: _selected.isEmpty
                        ? '完成'
                        : '导入 ${_selected.length} 本',
                    onPressed: () => Navigator.pop(context, _selected),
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
