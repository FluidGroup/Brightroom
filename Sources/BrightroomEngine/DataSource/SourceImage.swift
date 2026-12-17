//
// Copyright (c) 2026 Muukii <muukii.app@gmail.com>
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.

import CoreImage
import ImageIO
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

#if canImport(Photos)
import Photos
#endif

/// Errors thrown while creating a `SourceImage`.
public enum SourceImageError: Error {

  /// The URL passed as a local file is not a file URL.
  case notFileURL(URL)

  /// The data or file cannot be read as an image, or its pixel size cannot be
  /// determined.
  case unreadableImage

  /// The input was identified as RAW but its original cannot be developed.
  case unsupportedRAW

  /// The Photos library could not provide the asset's image data.
  case assetUnavailable(underlyingError: (any Error)?)
}

/// The image a document is authored over.
///
/// A source image is a lightweight value: it references encoded data, a
/// local file, or a decoded bitmap, and knows its orientation and oriented
/// pixel size from the moment it is created. Encoded data and files are
/// decoded only when something renders or prepares the image.
///
/// Features of a document are authored in the image's oriented pixel
/// coordinates, whose extent is `CGRect(origin: .zero, size: pixelSize)`.
///
/// Two source images are equal when they are the same load: copies of a
/// value are equal, and loading the same file twice gives two different
/// images. Comparing is constant time whatever the image size. Keep the
/// value you loaded (for example in a document) instead of loading again.
public struct SourceImage: Hashable, Sendable {

  /// The kind of input available to an editor. A RAW source retains its original bytes.
  public enum Kind: Equatable, Sendable {
    case bitmap
    case raw(RAWProperties)
  }

  /// The selected decoder and the settings it reads from the original.
  public struct RAWProperties: Equatable, Sendable {
    /// Neutral temperature in Kelvin.
    public let asShotTemperature: Float
    public let asShotTint: Float
    /// The decoder's baseline, in stops. Development compensation starts at zero.
    public let baselineExposure: Float
    public let decoderVersion: CIRAWDecoderVersion
  }

  /// Whether the document can redevelop this source from its original sensor data.
  public var kind: Kind {
    if case .raw(let original) = storage.backing { return .raw(original.properties) }
    return .bitmap
  }

  /// The pixel size with the orientation applied: the domain features of
  /// this image are authored in.
  public var pixelSize: CGSize {
    storage.pixelSize
  }

  let storage: Storage

  init(storage: Storage) {
    self.storage = storage
  }

  public static func == (lhs: SourceImage, rhs: SourceImage) -> Bool {
    lhs.storage === rhs.storage
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(storage))
  }

  /// The image with its orientation applied and a zero origin.
  ///
  /// - Parameter maxPixelSize: The largest length of the returned image's
  ///   longer side, in pixels. The image is never upsampled. When nil, the
  ///   image is the full-resolution, lazily decoded input documents render
  ///   over.
  public func makeCIImage(maxPixelSize: CGFloat? = nil) -> CIImage {
    Preprocessor(asShot: self).makeImage(maxPixelSize: maxPixelSize)
  }
}

// MARK: - Loading

extension SourceImage {

  /// Opens encoded image data. Supported RAW inputs retain the original for development.
  public init(data: Data) throws {
    try self.init(data: data, identifierHint: nil, requiresRAW: false)
  }

  /// Opens a local image. A bitmap file is read lazily and must stay in place.
  /// A RAW file's bytes are retained, so it can be moved after initialization.
  public init(contentsOf fileURL: URL) throws {
    try self.init(fileURL: fileURL, requiresRAW: false)
  }

  /// Creates an image from decoded pixels, oriented by `orientation`.
  public init(cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) {
    self.init(storage: Storage(bitmap: cgImage, orientation: orientation))
  }

  #if canImport(UIKit)
  /// Creates an image from a bitmap-backed `UIImage`, oriented by its
  /// `imageOrientation`.
  ///
  /// The decoded pixels stay in memory for as long as the value lives.
  /// Prefer `init(contentsOf:)` or `init(data:)` for large images.
  ///
  /// - Precondition: `image.cgImage` is not nil.
  public init(image: UIImage) {
    precondition(image.cgImage != nil, "SourceImage(image:) requires a bitmap-backed UIImage.")
    self.init(cgImage: image.cgImage!, orientation: CGImagePropertyOrientation(image.imageOrientation))
  }
  #endif

  /// Opens RAW data for non-destructive development.
  public init(rawData: Data) throws {
    try self.init(data: rawData, identifierHint: nil, requiresRAW: true)
  }

  /// Opens a local RAW file and retains the original bytes.
  public init(rawContentsOf fileURL: URL) throws {
    try self.init(fileURL: fileURL, requiresRAW: true)
  }

  private init(data: Data, identifierHint: String?, requiresRAW: Bool) throws {
    try self.init(
      identifierHint: identifierHint, requiresRAW: requiresRAW,
      imageSource: CGImageSourceCreateWithData(data as CFData, nil),
      declaresDNG: {
        DNGHeader.containsVersion { offset, count in
          guard offset <= data.count, count <= data.count - offset else { return Data() }
          let start = data.startIndex + offset
          return data.subdata(in: start..<(start + count))
        }
      },
      originalData: { data }
    )
  }

  private init(fileURL: URL, requiresRAW: Bool) throws {
    guard fileURL.isFileURL else { throw SourceImageError.notFileURL(fileURL) }
    try self.init(
      identifierHint: UTType(filenameExtension: fileURL.pathExtension)?.identifier,
      requiresRAW: requiresRAW,
      imageSource: CGImageSourceCreateWithURL(fileURL as CFURL, nil),
      declaresDNG: {
        let file = try FileHandle(forReadingFrom: fileURL)
        defer { try? file.close() }
        return try DNGHeader.containsVersion { offset, count in
          try file.seek(toOffset: UInt64(offset))
          return try file.read(upToCount: count) ?? Data()
        }
      },
      originalData: { try Data(contentsOf: fileURL) }
    )
  }

  private init(
    identifierHint: String?, requiresRAW: Bool,
    imageSource: CGImageSource?, declaresDNG: () throws -> Bool, originalData: () throws -> Data
  ) throws {
    guard let source = imageSource, let type = CGImageSourceGetType(source) as String? else {
      throw SourceImageError.unreadableImage
    }
    var rawType: String?
    if UTType(type)?.conforms(to: .rawImage) == true {
      rawType = type
    } else if type == UTType.tiff.identifier, try declaresDNG() {
      rawType = "com.adobe.raw-image"
    }
    if rawType == nil, type == UTType.tiff.identifier, let identifierHint,
      UTType(identifierHint)?.conforms(to: .rawImage) == true {
      rawType = identifierHint
    }

    if let rawType {
      let raw = try RAWOriginal(data: originalData(), identifier: rawType)
      self.init(storage: Storage(backing: .raw(raw), orientation: raw.orientation, pixelSize: raw.asShotImage.extent.size))
    } else {
      guard !requiresRAW else { throw SourceImageError.unsupportedRAW }
      guard let metadata = ImageDecoding.makeImageMetadata(from: source) else {
        throw SourceImageError.unreadableImage
      }
      self.init(storage: Storage(backing: .imageSource(source), orientation: metadata.orientation, pixelSize: metadata.pixelSize))
    }
  }
}

#if canImport(Photos)
extension SourceImage {

  /// Requests the current version of a Photos asset's image data, from the
  /// network when needed, and keeps it.
  ///
  /// Cancelling the calling task cancels the request.
  public init(asset: PHAsset) async throws {
    let options = PHImageRequestOptions()
    options.deliveryMode = .highQualityFormat
    options.isNetworkAccessAllowed = true
    options.version = .current

    let requestID = PhotosRequestID()
    let (data, identifier): (Data, String?) = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        requestID.value = PHImageManager.default().requestImageDataAndOrientation(
          for: asset,
          options: options
        ) { data, identifier, _, info in
          if let data {
            continuation.resume(returning: (data, identifier))
          } else {
            continuation.resume(
              throwing: SourceImageError.assetUnavailable(
                underlyingError: info?[PHImageErrorKey] as? any Error
              )
            )
          }
        }
      }
    } onCancel: {
      requestID.cancel()
    }
    try self.init(data: data, identifierHint: identifier, requiresRAW: false)
  }
}

/// The in-flight Photos request, cancelled from the cancellation handler.
private final class PhotosRequestID: @unchecked Sendable {
  private let lock = NSLock()
  private var _value: PHImageRequestID?

  var value: PHImageRequestID? {
    get { lock.withLock { _value } }
    set { lock.withLock { _value = newValue } }
  }

  func cancel() {
    if let value {
      PHImageManager.default().cancelImageRequest(value)
    }
  }
}
#endif

// MARK: - Storage

extension SourceImage {

  /// The immutable backing of a source image, shared by its copies.
  ///
  /// `@unchecked Sendable`: every stored property is immutable after init, and
  /// the Core Graphics and ImageIO objects it holds are thread-safe for
  /// reading.
  final class Storage: @unchecked Sendable {

    enum Backing {
      /// Encoded data or a file, read through ImageIO.
      case imageSource(CGImageSource)
      /// Bitmap-backed input.
      case bitmap(CGImage)
      case raw(RAWOriginal)
    }

    let backing: Backing

    /// The orientation applied to the unoriented pixels.
    let orientation: CGImagePropertyOrientation

    let pixelSize: CGSize

    init(backing: Backing, orientation: CGImagePropertyOrientation, pixelSize: CGSize) {
      self.backing = backing
      self.orientation = orientation
      self.pixelSize = pixelSize
    }

    init(bitmap: CGImage, orientation: CGImagePropertyOrientation) {
      self.backing = .bitmap(bitmap)
      self.orientation = orientation
      self.pixelSize = CGSize(width: bitmap.width, height: bitmap.height)
        .applying(cgOrientation: orientation)
    }
  }
}
