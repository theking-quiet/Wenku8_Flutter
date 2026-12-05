import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// 书脊翻页的几何数据：每张纸的正反两面各有一份纸面网格与一份墨迹网格。
///
/// 占位实现：本仓库公开快照从未提交过原文件（上游 master、各 tag 均无），
/// 拿到原文件可直接替换本文件。当前实现是平铺几何：翻页时不做卷曲，
/// 只做平移（PageView 自身的滑动仍在），内容、墨迹朝向均正常显示，
/// 无卷曲阴影；翻页功能本身不受影响。
class ReaderPaperMesh {
  const ReaderPaperMesh({
    required this.positions,
    required this.normals,
    required this.indices,
    required this.uv,
    required this.outline,
  });

  /// 顶点坐标（逻辑像素），每 2 个一组。
  final Float32List positions;

  /// 顶点法线（-1..1），用于明暗；平铺为 1。
  final Float32List normals;

  /// 三角形顶点索引。
  final Uint16List indices;

  /// 贴图坐标（逻辑像素），每 2 个一组。
  final Float32List uv;

  /// 该面在页内的可见轮廓。
  final Path outline;
}

class ReaderPaperGeometry {
  ReaderPaperGeometry({
    required this.size,
    required this.gap,
    required this.progress,
    required this.touchY,
  });

  final Size size;
  final double gap;
  final double progress;
  final double touchY;

  /// 卷曲抬起高度；平铺为 0，不画阴影。
  double get lift => 0;

  /// 整张翻页纸的轮廓（正反两面并集；平铺即整页）。
  Path get sheet => Path()..addRect(Offset.zero & size);

  ReaderPaperMesh get front => _quad(mirrored: false, outline: true);
  ReaderPaperMesh get frontInk => _quad(mirrored: false, outline: true);
  ReaderPaperMesh get back => _quad(mirrored: true, outline: false);
  ReaderPaperMesh get backInk => _quad(mirrored: true, outline: false);

  ReaderPaperMesh _quad({required bool mirrored, required bool outline}) {
    final w = size.width;
    final h = size.height;
    // 正面按正常朝向排布；反面横向镜像，绘制时贴图再镜像一次，正好抵消。
    final List<double> xs = mirrored ? [w, 0.0, w, 0.0] : [0.0, w, 0.0, w];
    return ReaderPaperMesh(
      positions: Float32List.fromList([
        xs[0],
        0.0,
        xs[1],
        0.0,
        xs[2],
        h,
        xs[3],
        h,
      ]),
      normals: Float32List.fromList([1, 1, 1, 1]),
      indices: Uint16List.fromList([0, 1, 2, 2, 1, 3]),
      uv: Float32List.fromList([0.0, 0.0, w, 0.0, 0.0, h, w, h]),
      outline: outline ? (Path()..addRect(Offset.zero & size)) : Path(),
    );
  }
}
