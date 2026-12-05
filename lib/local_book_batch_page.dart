import 'package:flutter/widgets.dart';

import 'app_interactions.dart';
import 'library_state.dart';
import 'local_books.dart';

/// 批量整理本地书的入口。
///
/// 占位实现：本仓库公开快照从未提交过原文件（上游 master、各 tag 均无），
/// 拿到原文件可直接替换本文件。当前点“批量整理”只提示暂不可用；
/// 单本操作（分类、分卷、删除）在书页里照常可用。
Future<void> openLocalBookBatch(
  BuildContext context, {
  required LocalBookStore books,
  required LibraryState library,
  Set<int>? selected,
}) async {
  showNovelFeedback(context, '批量整理暂不可用，单本整理请在书页里操作');
}
