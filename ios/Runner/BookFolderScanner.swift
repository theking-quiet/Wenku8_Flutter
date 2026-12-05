import Foundation

/// 占位实现：上游公开源码快照里没有这个文件（与缺失的 4 个 Dart 文件同类问题：
/// 作者本地有、上游仓库没提交），分叉后也一直缺失。
/// NativeLibraryPlugin.swift 里文件夹扫描的调用链（scanFolderInfo / scanBooks /
/// stageScanBook / linkScanBook 等 Dart 方法）依赖这个类型，缺了它 Runner 编不过，
/// 所以先放一个能编译的占位：每个方法都抛“暂不可用”，不伪造任何扫描结果。
/// 恢复办法：拿到原文件后直接替换本文件即可，调用方不用改。
final class BookFolderScanner {
  init(stateFile: URL, documentsDirectory: URL) throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func info() throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func selectApplicationDocuments() throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func formats() throws -> [String] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func setFormats(_ extensions: [String]) throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func setAutomatic(_ value: Bool) throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func disconnect() throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func scan() throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func stage(_ token: String, documents: ManagedBookDocuments) throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func link(_ token: String, documents: LinkedBookDocuments) throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func markImported(_ token: String) throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func finish() throws {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }

  func select(_ url: URL) throws -> [String: Any] {
    throw BookDocumentFailure(
      code: "scan_unavailable",
      message: "文件夹扫描暂不可用：上游公开源码缺少此文件，待补回原实现")
  }
}
