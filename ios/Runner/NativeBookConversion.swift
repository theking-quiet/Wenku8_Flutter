import Foundation

/// 占位实现：上游公开源码快照里没有这个文件（与缺失的 4 个 Dart 文件同类问题：
/// 作者本地有、上游仓库没提交），分叉后也一直缺失。
/// NativeLibraryPlugin.swift 里 Kindle / PDF 提取的调用链（extractKindle /
/// extractPdf 两个 Dart 方法）依赖这个类型，缺了它 Runner 编不过，
/// 所以先放一个能编译的占位：每个方法都抛“暂不可用”，不伪造任何转换结果。
/// 恢复办法：拿到原文件后直接替换本文件即可，调用方不用改。
final class NativeBookConversion {
  init(documents: ManagedBookDocuments, portableRoot: URL) throws {
    throw BookDocumentFailure(
      code: "conversion_unavailable",
      message: "格式转换暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func extractPdf(_ path: String, output: String, name: String) throws {
    throw BookDocumentFailure(
      code: "conversion_unavailable",
      message: "PDF 提取暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func extractKindle(_ path: String, output: String) throws -> Int {
    throw BookDocumentFailure(
      code: "conversion_unavailable",
      message: "Kindle 提取暂不可用：上游公开源码缺少此文件，待补回原实现")
  }
}
