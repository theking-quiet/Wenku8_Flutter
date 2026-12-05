import Foundation
import ImageIO

struct LibraryImageExport {
  let data: Data
  let name: String
}

/// Import format gate for "Open in" and document staging. The upstream
/// snapshot never shipped this type's definition file (same class of gap as
/// the 14 missing files fixed in 11004c7), so it is rebuilt here from the
/// Dart-side policy in lib/book_import_limits.dart — same extension set and
/// same per-format byte limits — rather than reviving any deleted feature.
enum BookImportFormatPolicy {
  static let extensions: Set<String> = [
    "txt", "epub", "mobi", "azw", "azw3", "prc", "fb2", "pdf",
    "doc", "docx", "rtf", "html", "htm", "xhtml", "md", "markdown", "zip",
  ]

  static func byteLimit(_ fileExtension: String) -> Int {
    switch fileExtension.lowercased() {
    case "zip", "epub", "pdf", "docx":
      return 512 * 1024 * 1024
    case "mobi", "azw", "azw3", "prc":
      return 256 * 1024 * 1024
    case "html", "htm", "xhtml", "md", "markdown":
      return 32 * 1024 * 1024
    default:
      return 128 * 1024 * 1024
    }
  }
}

/// Match the existing backup/excerpt/original-image limits. Metadata probing
/// does not allocate decoded full-size bitmaps or recompress original images.
enum LibraryExportPolicy {
  static let backupLimit = 4 * 1024 * 1024

  static func backup(_ text: String) throws -> Data {
    let bytes = Data(text.utf8)
    guard bytes.count <= backupLimit else {
      throw BookDocumentFailure(code: "backup_size", message: "备份超过 4 MiB，请减少本地记录后重试")
    }
    return bytes
  }

  static func image(_ data: Data, name: String, original: Bool) throws -> LibraryImageExport {
    let limit = (original ? 8 : 12) * 1024 * 1024
    guard data.count >= 16, data.count <= limit,
          let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let kind = CGImageSourceGetType(source) as String?,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else {
      throw BookDocumentFailure(code: "image_input", message: "图片格式或大小无效")
    }
    let pixels = Int64(width) * Int64(height)
    let suffix: String
    if original {
      guard pixels <= 80_000_000 else {
        throw BookDocumentFailure(code: "image_dimensions", message: "图片尺寸过大，无法导出")
      }
      switch kind {
      case "public.jpeg": suffix = "jpg"
      case "public.png": suffix = "png"
      case "com.compuserve.gif": suffix = "gif"
      case "org.webmproject.webp", "public.webp": suffix = "webp"
      default: throw BookDocumentFailure(code: "image_format", message: "不支持此图片格式")
      }
    } else {
      guard kind == "public.png", width <= 4096, height <= 8192, pixels <= 12_000_000 else {
        throw BookDocumentFailure(code: "excerpt_image", message: "摘录图片格式或尺寸无效")
      }
      suffix = "png"
    }
    let fallback = original ? "文库插图" : "文库摘录"
    let stem = (name.isEmpty ? fallback : name) as NSString
    return LibraryImageExport(data: data, name: "\(stem.deletingPathExtension).\(suffix)")
  }
}
