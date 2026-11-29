import CoreImage
import ImageIO

/// Immutable decoder input. The default recipe also establishes the oriented
/// editing extent and makes the source's nonthrowing image access possible.
struct RAWOriginal: Sendable {
  let data: Data
  let identifier: String
  let properties: SourceImage.RAWProperties
  let orientation: CGImagePropertyOrientation
  let asShotImage: CIImage

  init(data: Data, identifier: String) throws {
    if identifier == "com.adobe.raw-image" {
      let options = [kCGImageSourceTypeIdentifierHint: identifier] as CFDictionary
      guard let source = CGImageSourceCreateWithData(data as CFData, options),
        let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        metadata[kCGImagePropertyDNGDictionary] != nil
      else { throw SourceImageError.unsupportedRAW }
    }
    guard let filter = CIRAWFilter(imageData: data, identifierHint: identifier),
      !filter.decoderVersion.rawValue.isEmpty,
      filter.supportedDecoderVersions.contains(filter.decoderVersion),
      let image = filter.outputImage, !image.extent.isEmpty, !image.extent.isInfinite
    else { throw SourceImageError.unsupportedRAW }

    self.data = data
    self.identifier = identifier
    self.properties = .init(
      asShotTemperature: filter.neutralTemperature, asShotTint: filter.neutralTint,
      baselineExposure: filter.baselineExposure, decoderVersion: filter.decoderVersion
    )
    self.orientation = filter.orientation
    self.asShotImage = image
  }
}

/// ImageIO can recognize only the first (bitmap) preview of a DNG. The
/// DNGVersion tag in the first TIFF directory identifies the original even
/// when the system has no decoder for its sensor data.
enum DNGHeader {
  static func containsVersion(read: (Int, Int) throws -> Data) rethrows -> Bool {
    let header = try read(0, 8)
    guard header.count == 8 else { return false }
    let littleEndian: Bool
    switch Array(header.prefix(4)) {
    case [0x49, 0x49, 42, 0]: littleEndian = true
    case [0x4d, 0x4d, 0, 42]: littleEndian = false
    default: return false
    }
    func integer<T: FixedWidthInteger>(_ data: Data, at offset: Int, as: T.Type) -> T {
      let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
      return littleEndian ? T(littleEndian: value) : T(bigEndian: value)
    }
    let directory = Int(integer(header, at: 4, as: UInt32.self))
    guard directory >= 8 else { return false }
    let count = try read(directory, 2)
    guard count.count == 2 else { return false }
    let size = Int(integer(count, at: 0, as: UInt16.self)) * 12
    guard size > 0 else { return false }
    let entries = try read(directory + 2, size)
    guard entries.count == size else { return false }
    for offset in stride(from: 0, to: size, by: 12) {
      if integer(entries, at: offset, as: UInt16.self) == 50706,
        integer(entries, at: offset + 2, as: UInt16.self) == 1,
        integer(entries, at: offset + 4, as: UInt32.self) == 4 {
        return true
      }
    }
    return false
  }
}
