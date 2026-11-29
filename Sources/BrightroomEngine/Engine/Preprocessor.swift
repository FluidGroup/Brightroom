import CoreImage
import ImageIO
import Metal

import BrightroomParametric

/// Prepares the oriented input to the feature chain at the requested resolution.
struct Preprocessor {

  static let rawColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!

  private static let previewContext: CIContext = {
    let options: [CIContextOption: Any] = [
      .workingColorSpace: rawColorSpace,
      .workingFormat: CIFormat.RGBAh,
      .cacheIntermediates: false,
    ]
    if let device = MTLCreateSystemDefaultDevice() {
      return CIContext(mtlDevice: device, options: options)
    }
    return CIContext(options: options)
  }()

  private enum Input {
    case encoded(CGImageSource)
    case bitmap(CGImage)
    case raw(CIImage)
  }

  private let input: Input
  private let pixelSize: CGSize

  /// The RAW decoder already applies the file's orientation.
  private let orientation: CGImagePropertyOrientation
}

extension Preprocessor {

  init(asShot source: SourceImage) {
    pixelSize = source.pixelSize
    switch source.storage.backing {
    case .imageSource(let encoded):
      input = .encoded(encoded)
      orientation = source.storage.orientation
    case .bitmap(let bitmap):
      input = .bitmap(bitmap)
      orientation = source.storage.orientation
    case .raw(let raw):
      input = .raw(raw.asShotImage)
      orientation = .up
    }
  }

  init(source: SourceImage, development: RAWDevelopment?) throws {
    guard case .raw(let raw) = source.storage.backing else {
      guard development == nil else { throw RAWDevelopment.ValidationError.requiresRAWSource }
      self.init(asShot: source)
      return
    }
    let development = development ?? RAWDevelopment()
    try development.validate()
    guard let filter = CIRAWFilter(imageData: raw.data, identifierHint: raw.identifier) else {
      throw SourceImageError.unsupportedRAW
    }
    filter.decoderVersion = raw.properties.decoderVersion
    filter.scaleFactor = 1
    filter.exposure += development.exposureEV
    if case .temperatureTint(let kelvin, let tint) = development.whiteBalance {
      filter.neutralTemperature = kelvin
      filter.neutralTint = tint
    }
    guard let image = filter.outputImage, image.extent.size == source.pixelSize else {
      throw SourceImageError.unsupportedRAW
    }
    self.init(input: .raw(image), pixelSize: source.pixelSize, orientation: .up)
  }

  func makeImage(maxPixelSize: CGFloat? = nil) -> CIImage {
    let longest = max(pixelSize.width, pixelSize.height)
    let scale = maxPixelSize.map { min(1, $0 / longest) } ?? 1
    let image: CIImage
    switch input {
    case .encoded(let source):
      if let maxPixelSize, scale < 1,
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
          kCGImageSourceCreateThumbnailWithTransform: false,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) {
        return oriented(CIImage(cgImage: thumbnail))
      }
      image = CIImage(cgImageSource: source, index: 0, options: [:])
    case .bitmap(let bitmap):
      image = CIImage(cgImage: bitmap)
    case .raw(let developed):
      let full = oriented(developed)
      guard let maxPixelSize else { return full }
      return ImageGeometry.downsampled(full, maxPixelSize: maxPixelSize)
    }
    let result = oriented(image)
    return scale == 1 ? result : result.transformed(by: .init(scaleX: scale, y: scale))
  }

  /// The preview uses a short-side limit. Encoded bitmaps can downsample
  /// during decode. RAW always scales the full-resolution development.
  func makePreviewImage(shortSideLength: CGFloat, gpuResident: Bool) -> CIImage? {
    let bitmap: CGImage?
    switch input {
    case .encoded(let source):
      bitmap = ImageDecoding.makeResizedCGImage(from: source, shortSideLength: shortSideLength)
    case .bitmap(let source):
      bitmap = ImageDecoding.makeResizedCGImage(from: source, shortSideLength: shortSideLength)
    case .raw(let developed):
      let scale = min(1, shortSideLength / min(pixelSize.width, pixelSize.height))
      let longest = scale * max(pixelSize.width, pixelSize.height)
      let image = ImageGeometry.downsampled(oriented(developed), maxPixelSize: longest)
      if gpuResident, let uploaded = PreviewTextureUpload.makeGPUResidentSource(
        image: image, pixelFormat: .rgba16Float, colorSpace: Self.rawColorSpace, context: Self.previewContext
      ) {
        return uploaded
      }
      return Self.previewContext.createCGImage(
        image, from: image.extent, format: .RGBAh, colorSpace: Self.rawColorSpace, deferred: false
      ).map { CIImage(cgImage: $0) }
    }
    guard let bitmap else { return nil }
    if gpuResident, let uploaded = PreviewTextureUpload.makeGPUResidentSource(cgImage: bitmap, orientation: orientation) {
      return uploaded
    }
    return oriented(CIImage(cgImage: bitmap))
  }

  private func oriented(_ image: CIImage) -> CIImage {
    ImageGeometry.removingExtentOffset(image.oriented(orientation))
  }
}
