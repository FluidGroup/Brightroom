// Copyright (c) 2026 Hiroshi Kimura (Muukii)

import BrightroomColorAdjustmentKernels
import CoreImage

/// A global tone curve with four overlapping regions. The three split positions
/// control where the curve changes from one region to the next.
///
/// Amounts range from −100 through 100. Positive values brighten the region.
/// Moving a split alone leaves the image unchanged.
public nonisolated struct ParametricCurveFeature: ImageEffect, Equatable, Sendable {

  /// Ordered positions on the tone axis, in percent from black to white.
  public struct Splits: Equatable, Sendable {

    public let shadow: Double
    public let midtone: Double
    public let highlight: Double

    /// Divides the tone axis into four equal regions.
    public init() {
      shadow = 25
      midtone = 50
      highlight = 75
    }

    /// Creates four regions at least one percentage point wide.
    public init?(shadow: Double, midtone: Double, highlight: Double) {
      guard shadow >= 1, midtone - shadow >= 1, highlight - midtone >= 1, highlight <= 99 else {
        return nil
      }
      self.shadow = shadow
      self.midtone = midtone
      self.highlight = highlight
    }
  }

  public var shadows: Double { didSet { shadows = Self.clamp(shadows) } }
  public var darks: Double { didSet { darks = Self.clamp(darks) } }
  public var lights: Double { didSet { lights = Self.clamp(lights) } }
  public var highlights: Double { didSet { highlights = Self.clamp(highlights) } }
  public var splits: Splits

  /// Clamps each amount to its range and replaces nonfinite amounts with zero.
  public init(
    shadows: Double = 0, darks: Double = 0, lights: Double = 0, highlights: Double = 0,
    splits: Splits = .init()
  ) {
    self.shadows = Self.clamp(shadows)
    self.darks = Self.clamp(darks)
    self.lights = Self.clamp(lights)
    self.highlights = Self.clamp(highlights)
    self.splits = splits
  }

  /// Restores a curve without changing invalid amounts.
  public init?(
    validatingShadows shadows: Double, darks: Double, lights: Double, highlights: Double,
    splits: Splits
  ) {
    guard [shadows, darks, lights, highlights].allSatisfy({ (-100...100).contains($0) }) else {
      return nil
    }
    self.init(shadows: shadows, darks: darks, lights: lights, highlights: highlights, splits: splits)
  }

  public func apply(to image: CIImage, context: FeatureEvaluationContext) throws -> CIImage {
    guard shadows != 0 || darks != 0 || lights != 0 || highlights != 0, !image.extent.isEmpty else {
      return image
    }
    if let output = try context.adjustmentRendering.apply(self, to: image, context: context) {
      return output
    }
    return try ColorAdjustmentKernelSpace.apply(to: image, kernelName: Self.kernelName) { input in
      let amounts = CIVector(x: shadows / 100, y: darks / 100, z: lights / 100, w: highlights / 100)
      let positions = CIVector(x: splits.shadow / 100, y: splits.midtone / 100, z: splits.highlight / 100)
      guard let output = try Self.kernel.get().apply(
        extent: input.extent, arguments: [input, amounts, positions]
      ) else {
        throw FeatureEvaluationError.imageCreationFailed(Self.kernelName)
      }
      return output.cropped(to: image.extent)
    }
  }

  private static func clamp(_ amount: Double) -> Double {
    amount.isFinite ? min(max(amount, -100), 100) : 0
  }

  private static let kernelName = "brightroomStandardParametricCurve"
  private static let kernel = Result {
    try CIColorKernel(functionName: kernelName, fromMetalLibraryData: ColorAdjustmentMetalLibrary.data())
  }
}
