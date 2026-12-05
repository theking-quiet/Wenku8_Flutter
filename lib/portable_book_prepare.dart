import 'dart:io';

import 'package:flutter/services.dart';

/// 便携文档准备（MOBI/AZW3/KINDLE/PDF 转换入口）。
///
/// 占位实现：本仓库公开快照从未提交过原文件（上游 master、各 tag 均无），
/// 拿到原文件可直接替换本文件。当前实现把 prepare() 直接交给原生侧的
/// convert（prepareBook 通道）处理；Kindle/PDF 提取仍走原生通道，
/// 原生侧暂不可用时会抛错、调用方按“暂不可用”提示，不伪造结果。
typedef PreparedBookDocument = ({String name, String? path, String? error});

class PortableBookPreparer {
  PortableBookPreparer({
    required this.directory,
    required this.textCodecToken,
    required this.decodeNames,
    required this.convert,
    required this.extractKindle,
    this.extractPdf,
  });

  final Directory directory;
  final RootIsolateToken textCodecToken;
  final Future<List<String>> Function(List<String> names) decodeNames;
  final Future<List<PreparedBookDocument>> Function(String name, String path)
  convert;
  final Future<int> Function(String source, String output) extractKindle;
  final Future<void> Function(String name, String source, String output)?
  extractPdf;

  /// 清理历史转换缓存目录（临时目录，重建即可）。
  static Future<void> clearPreviousRuns(Directory directory) async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    await directory.create(recursive: true);
  }

  /// 准备一份便携文档：当前直接调用原生 convert，返回原生侧的拆分结果。
  Future<List<PreparedBookDocument>> prepare(String name, String path) =>
      convert(name, path);

  /// 释放已暂存的便携文档副本：删除给定路径下的暂存文件。
  ///
  /// 只删本准备目录（临时目录 portable-book-import）内的文件；目录外的
  /// 路径（原书、用户字体等）不动，不存在的路径跳过。调用方另有原生侧
  /// 释放（releaseBooks 通道），这里只做 Dart 侧暂存清理。
  Future<void> releasePaths(Iterable<String> paths) async {
    final prefix = '${directory.path}/';
    for (final path in paths) {
      if (!path.startsWith(prefix)) continue;
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
  }
}
