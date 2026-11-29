//
//  RAWImportTests.swift
//  BrightroomEngineTests
//
//  Created by Muukii on 2021/04/06.
//  Copyright © 2021 muukii. All rights reserved.
//

import BrightroomParametric
import CoreImage
import ImageIO
import Testing

@testable import BrightroomEngine

@Suite(.serialized)
struct RAWImportTests {

  @Test(arguments: ["AppleRAW_1", "AppleRAW_2"])
  func linearDNGInputs(_ name: String) throws {
    let url = _url(forResource: name, ofType: "DNG")
    let data = try Data(contentsOf: url)
    let reference = try #require(CIRAWFilter(imageURL: url))
    let output = try #require(reference.outputImage)
    let region = CGRect(x: 128, y: 249, width: 48, height: 32)
    let expected = pixels(output, in: region)
    for source in try [
      SourceImage(contentsOf: url), SourceImage(data: data),
      SourceImage(rawContentsOf: url), SourceImage(rawData: data),
    ] {
      guard case .raw(let properties) = source.kind else {
        Issue.record("The Linear DNG must retain its RAW original.")
        return
      }
      #expect(properties.asShotTemperature == reference.neutralTemperature)
      #expect(properties.asShotTint == reference.neutralTint)
      #expect(properties.baselineExposure == reference.baselineExposure)
      #expect(source.storage.orientation == reference.orientation)
      #expect(source.pixelSize == output.extent.size)
      #expect(source.makeCIImage().extent.origin == .zero)
      #expect(pixels(source.makeCIImage(), in: region) == expected)
    }
  }

  @Test(arguments: [
    RAWDevelopment(whiteBalance: .temperatureTint(kelvin: 5000, tint: 10)),
    RAWDevelopment(exposureEV: 1),
  ])
  func changingOneSettingAndRestoringAsShot(_ settings: RAWDevelopment) throws {
    let url = _url(forResource: "AppleRAW_1", ofType: "DNG")
    let source = try SourceImage(contentsOf: url)
    var document = EditingDocument(source: source, feature: ExposureFeature(ev: 0))
    let region = CGRect(x: 100, y: 200, width: 32, height: 32)
    let asShot = pixels(source.makeCIImage(), in: region)
    let reference = try #require(CIRAWFilter(imageURL: url))
    reference.exposure += settings.exposureEV
    if case .temperatureTint(let kelvin, let tint) = settings.whiteBalance {
      reference.neutralTemperature = kelvin
      reference.neutralTint = tint
    }
    let expected = pixels(try #require(reference.outputImage), in: region)
    try document.setRAWDevelopment(settings)
    #expect(expected != asShot)
    #expect(try pixels(document.makeInputImage(), in: region) == expected)
    try document.setRAWDevelopment(.init())
    #expect(try pixels(document.makeInputImage(), in: region) == asShot)
  }

  @Test func previewUsesFullDevelopmentAndPreservesPrecision() async throws {
    let url = _url(forResource: "AppleRAW_1", ofType: "DNG")
    let source = try SourceImage(contentsOf: url)
    let settings = RAWDevelopment(whiteBalance: .temperatureTint(kelvin: 5000, tint: 2), exposureEV: 1)
    let preview = try #require(await PreviewSource.make(
      from: source, request: .init(rawDevelopment: settings, thumbnailShortSideLength: 90, previewShortSideLength: 378)
    ))
    let reference = try #require(CIRAWFilter(imageURL: url))
    reference.neutralTemperature = 5000
    reference.neutralTint = 2
    reference.exposure = 1
    let full = try #require(reference.outputImage)
    let resized = full.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
      kCIInputScaleKey: 0.125, kCIInputAspectRatioKey: 1,
    ]).cropped(to: CGRect(x: 0, y: 0, width: 378, height: 504))
    #expect(preview.image.extent == resized.extent)
    #expect(preview.thumbnail.extent.size == CGSize(width: 90, height: 120))
    let actual = pixels(preview.image, in: resized.extent)
    let expected = pixels(resized, in: resized.extent)
    let maximumError = zip(actual, expected).map { abs($0 - $1) }.max()
    #expect(try #require(maximumError) < 0.002)
    #expect(Set(stride(from: 0, to: actual.count, by: 4).map { actual[$0] }).count > 256)
  }

  private func pixels(_ image: CIImage, in bounds: CGRect) -> [Float] {
    let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    let context = CIContext(options: [.workingColorSpace: space, .workingFormat: CIFormat.RGBAh])
    let width = Int(bounds.width)
    var pixels = [Float](repeating: .nan, count: width * Int(bounds.height) * 4)
    context.render(image, toBitmap: &pixels, rowBytes: width * 16, bounds: bounds, format: .RGBAf, colorSpace: space)
    return pixels
  }
}
