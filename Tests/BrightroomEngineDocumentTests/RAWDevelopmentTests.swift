import BrightroomEngine
import BrightroomParametric
import CoreImage
import Foundation
import ImageIO
import Testing

/// Public API only. The fixture is synthetic RGGB data with a 32 px green
/// embedded preview and the first TIFF directory at EOF, as in the Bayer sample.
@Suite(.serialized)
struct RAWDevelopmentTests {
  private static let url = Bundle.module.url(forResource: "Bayer", withExtension: "dng")!
  private static let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
  private static let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])

  private struct Edit: Feature, Equatable {
    var crop: CropFeature?
    var adjustment: LocalAdjustmentFeature<ExposureFeature>?

    var body: some Feature {
      crop
      adjustment
    }
  }

  private func pixels(_ image: CIImage) -> Data {
    let bounds = image.extent
    let stride = Int(bounds.width) * 8
    var bytes = Data(count: stride * Int(bounds.height))
    bytes.withUnsafeMutableBytes {
      Self.context.render(image, toBitmap: $0.baseAddress!, rowBytes: stride, bounds: bounds,
                          format: .RGBAh, colorSpace: Self.space)
    }
    return bytes
  }

  @Test func allImportsRetainTheSameBayerOriginalAfterMovingTheFile() throws {
    let data = try Data(contentsOf: Self.url)
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: temporary)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let sources = try [
      SourceImage(contentsOf: temporary), SourceImage(data: data),
      SourceImage(rawContentsOf: temporary), SourceImage(rawData: data),
    ]
    try FileManager.default.removeItem(at: temporary)
    let filter = try #require(CIRAWFilter(imageData: data, identifierHint: "com.adobe.raw-image"))
    let original = try #require(filter.outputImage)
    let expected = pixels(original)
    for source in sources {
      guard case .raw(let properties) = source.kind else {
        Issue.record("Opened the embedded preview instead of the original.")
        return
      }
      #expect(properties.asShotTemperature == filter.neutralTemperature)
      #expect(properties.asShotTint == filter.neutralTint)
      #expect(properties.decoderVersion == filter.decoderVersion)
      #expect(source.pixelSize == CGSize(width: 256, height: 320))
      #expect(pixels(source.makeCIImage()) == expected)
      var document = EditingDocument(source: source, feature: Edit())
      try document.setRAWDevelopment(.init(exposureEV: 1))
      #expect(try pixels(document.makeInputImage()) != expected)
      #expect(pixels(source.makeCIImage()) == expected)
    }
  }

  @Test func editedCropAndMaskSurviveDevelopmentUndoAndConcurrentExport() async throws {
    typealias Document = EditingDocument<Edit>
    let source = try SourceImage(contentsOf: Self.url)
    var document = Document(source: source, feature: Edit())
    let mask = Mask.brush(BrushMask(strokes: [
      .init(stampCenters: [CGPoint(x: 18, y: 16)], brush: .init(diameter: 22, hardness: 0.8, opacity: 1)),
    ]))
    document.feature.crop = CropFeature(rect: CGRect(x: 56, y: 88, width: 72, height: 64))
    document.feature.adjustment = LocalAdjustmentFeature(mask: mask) { ExposureFeature(ev: 1) }
    document.commit()
    let asShot = document
    let settings = RAWDevelopment(whiteBalance: .temperatureTint(kelvin: 5000, tint: -8), exposureEV: 1)
    try document.setRAWDevelopment(settings)
    #expect(document.hasUncommittedChanges)
    document.commit()
    let adjusted = document

    async let first = asShot.render(options: .init(outputFormat: .RGBAh))
    async let second = adjusted.render(options: .init(outputFormat: .RGBAh))
    document.undo()
    #expect(document.rawDevelopment == RAWDevelopment())
    #expect(document.feature == adjusted.feature)
    let original = try await first.cgImage
    let changed = try await second.cgImage
    #expect(original.width == 72 && original.height == 64)
    #expect(changed.colorSpace?.name == CGColorSpace.extendedLinearDisplayP3)
    let before = pixels(CIImage(cgImage: original))
    let after = pixels(CIImage(cgImage: changed))
    #expect(before != after)
    let undone = try await document.render(options: .init(outputFormat: .RGBAh))
    #expect(try pixels(CIImage(cgImage: undone.cgImage)) == before)

    let filter = try #require(CIRAWFilter(imageURL: Self.url))
    filter.neutralTemperature = 5000
    filter.neutralTint = -8
    filter.exposure = 1
    let reference = try ExportRenderer().render(
      from: #require(filter.outputImage), feature: adjusted.feature,
      options: .init(outputFormat: .RGBAh, outputColorSpace: Self.space)
    )
    #expect(try pixels(CIImage(cgImage: reference.cgImage)) == after)

    let saved = Document.History(undoSnapshots: document.history.undoSnapshots,
                                 redoSnapshots: document.history.redoSnapshots, limit: document.history.limit)
    var restored = try Document(source: source, snapshot: document.snapshot, history: saved)
    restored.redo()
    #expect(restored == adjusted)
    let tagged = try await restored.render(options: .init(outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
    #expect(try tagged.cgImage.colorSpace?.name == CGColorSpace.sRGB)
  }

  @Test func validationAndFeatureOnlyHistory() throws {
    let source = try SourceImage(contentsOf: Self.url)
    var document = EditingDocument(source: source, feature: Edit())
    let initial = document
    for invalid in [
      RAWDevelopment(exposureEV: .nan),
      RAWDevelopment(whiteBalance: .temperatureTint(kelvin: 100, tint: 0)),
      RAWDevelopment(whiteBalance: .temperatureTint(kelvin: 5000, tint: .infinity)),
    ] {
      #expect(throws: RAWDevelopment.ValidationError.self) { try document.setRAWDevelopment(invalid) }
      #expect(document == initial)
    }
    try document.setRAWDevelopment(.init(exposureEV: 2))
    document.discardUncommittedChanges()
    #expect(document == initial)
    try document.setRAWDevelopment(.init(exposureEV: 2))
    document.commit()
    document.history = .init(undoStack: [Edit()], redoStack: [])
    document.undo()
    #expect(document.rawDevelopment == RAWDevelopment())
    document.redo()
    #expect(document.rawDevelopment?.exposureEV == 2)
  }

  @Test func fileExportUsesTheCurrentDevelopment() async throws {
    let source = try SourceImage(contentsOf: Self.url)
    var document = EditingDocument(source: source, feature: CropFeature(rect: CGRect(x: 20, y: 24, width: 64, height: 40)))
    try document.setRAWDevelopment(.init(exposureEV: 1))
    let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let result = try await document.render(options: .init(outputColorSpace: srgb, output: .file(url: url, fileType: .png)))
    #expect(result.fileURL == url)
    let exported = try result.cgImage
    let reference = try await document.render(options: .init(outputColorSpace: srgb))
    #expect(exported.width == 64 && exported.height == 40)
    #expect(try pixels(CIImage(cgImage: exported)) == pixels(CIImage(cgImage: reference.cgImage)))
  }

  @Test(arguments: ["public.tiff", "public.jpeg"])
  func ordinaryEncodedImagesAreBitmaps(_ type: String) throws {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    let cgImage = try #require(Self.context.createCGImage(CIImage(color: .red), from: CGRect(x: 0, y: 0, width: 32, height: 24)))
    CGImageDestinationAddImage(destination, cgImage, nil)
    try #require(CGImageDestinationFinalize(destination))
    let source = try SourceImage(data: data as Data)
    #expect(source.kind == .bitmap)
    #expect(SourceImage(cgImage: cgImage).kind == .bitmap)
    #expect(throws: SourceImageError.self) { try SourceImage(rawData: data as Data) }
    var document = EditingDocument(source: source, feature: Edit())
    #expect(document.rawDevelopment == nil)
    #expect(throws: RAWDevelopment.ValidationError.requiresRAWSource) { try document.setRAWDevelopment(.init()) }
  }

  @Test func anUnreadableRAWDirectoryDoesNotOpenItsEmbeddedPreview() throws {
    var bytes = try Data(contentsOf: Self.url)
    let directory = Int(bytes.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) })
    let count = Int(bytes[directory]) * 256 + Int(bytes[directory + 1])
    let entry = try #require((0..<count).map { directory + 2 + 12 * $0 }.first {
      Int(bytes[$0]) * 256 + Int(bytes[$0 + 1]) == 330
    })
    bytes.replaceSubrange((entry + 8)..<(entry + 12), with: [0, 0, 0, 0])
    #expect(throws: SourceImageError.self) { try SourceImage(data: bytes) }
    #expect(throws: SourceImageError.self) { try SourceImage(rawData: bytes) }
  }
}
