// Copyright (c) 2026 Hiroshi Kimura (Muukii)

import BrightroomColorAdjustmentKernels
import CoreImage

/// Adjusts the contribution of the red, green and blue primaries to every pixel
/// of a developed image. The feature runs after any RAW development.
///
/// All amounts range from −100 through 100. Zero is neutral. Nonfinite amounts
/// become zero and finite amounts outside the range clamp to the nearest endpoint.
public nonisolated struct ColorCalibrationFeature: ImageEffect, Equatable, Sendable {

  /// Changes to one primary. Positive hue moves red toward green, green toward
  /// blue and blue toward red. Positive saturation increases color separation.
  public struct Primary: Equatable, Sendable {

    public var hue: Double { didSet { hue = Self.clamp(hue) } }
    public var saturation: Double { didSet { saturation = Self.clamp(saturation) } }

    public init(hue: Double = 0, saturation: Double = 0) {
      self.hue = Self.clamp(hue)
      self.saturation = Self.clamp(saturation)
    }

    /// Restores both signed amounts, rejecting invalid input.
    public init?(validatingHue hue: Double, saturation: Double) {
      guard (-100...100).contains(hue), (-100...100).contains(saturation) else { return nil }
      self.init(hue: hue, saturation: saturation)
    }

    fileprivate static func clamp(_ amount: Double) -> Double {
      amount.isFinite ? min(max(amount, -100), 100) : 0
    }
  }

  public var red: Primary
  public var green: Primary
  public var blue: Primary
  /// Green (negative) to magenta (positive) correction in dark tones.
  /// Its response depends on the installed calculation.
  public var shadowTint: Double { didSet { shadowTint = Primary.clamp(shadowTint) } }

  public init(
    red: Primary = .init(), green: Primary = .init(), blue: Primary = .init(), shadowTint: Double = 0
  ) {
    self.red = red
    self.green = green
    self.blue = blue
    self.shadowTint = Primary.clamp(shadowTint)
  }

  /// Restores a calibration, rejecting an invalid shadow tint.
  public init?(validatingRed red: Primary, green: Primary, blue: Primary, shadowTint: Double) {
    guard (-100...100).contains(shadowTint) else { return nil }
    self.init(red: red, green: green, blue: blue, shadowTint: shadowTint)
  }

  public func apply(to image: CIImage, context: FeatureEvaluationContext) throws -> CIImage {
    guard self != Self(), !image.extent.isEmpty else { return image }
    if let output = try context.adjustmentRendering.apply(self, to: image, context: context) {
      return output
    }
    return try ColorAdjustmentKernelSpace.apply(to: image, kernelName: Self.kernelName) { input in
      let hue = CIVector(x: red.hue / 100, y: green.hue / 100, z: blue.hue / 100)
      let saturation = CIVector(x: red.saturation / 100, y: green.saturation / 100, z: blue.saturation / 100)
      guard let output = try Self.kernel.get().apply(
        extent: input.extent, arguments: [input, hue, saturation, shadowTint / 100]
      ) else {
        throw FeatureEvaluationError.imageCreationFailed(Self.kernelName)
      }
      return output.cropped(to: image.extent)
    }
  }

  private static let kernelName = "brightroomStandardColorCalibration"
  private static let kernel = Result {
    try CIColorKernel(functionName: kernelName, fromMetalLibraryData: ColorAdjustmentMetalLibrary.data())
  }
}
