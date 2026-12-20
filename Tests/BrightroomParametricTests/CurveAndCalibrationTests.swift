import BrightroomParametric
import CoreImage
import Testing

/// Public API only. Rendering goes through the same renderer a host uses.
struct CurveAndCalibrationTests {

  private func gray(_ value: CGFloat, alpha: CGFloat = 1) throws -> CIImage {
    let color = try #require(CIColor(red: value, green: value, blue: value, alpha: alpha,
      colorSpace: RenderingFixtures.workingColorSpace))
    return CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
  }

  @Test func curveAmountsAndSplitsRoundTrip() throws {
    typealias Splits = ParametricCurveFeature.Splits
    let splits = try #require(Splits(shadow: 12.5, midtone: 43, highlight: 80))
    let curve = ParametricCurveFeature(shadows: -100, darks: 12.5, lights: -16, highlights: 100, splits: splits)
    #expect(ParametricCurveFeature(validatingShadows: curve.shadows, darks: curve.darks,
      lights: curve.lights, highlights: curve.highlights, splits: curve.splits) == curve)
    #expect(Splits(shadow: 0, midtone: 50, highlight: 75) == nil)
    #expect(Splits(shadow: 20, midtone: 20, highlight: 75) == nil)
    #expect(Splits(shadow: 20, midtone: 70, highlight: 69) == nil)
    #expect(Splits(shadow: 20, midtone: 70, highlight: 100) == nil)
    #expect(Splits(shadow: 20, midtone: .nan, highlight: 75) == nil)
    var repaired = ParametricCurveFeature(shadows: -101, darks: .nan)
    repaired.lights = .infinity
    repaired.highlights = 150
    #expect(repaired == ParametricCurveFeature(shadows: -100, highlights: 100))
    for invalid in [Double.nan, .infinity, -.infinity, -101, 101] {
      #expect(ParametricCurveFeature(validatingShadows: 0, darks: 0, lights: invalid,
        highlights: 0, splits: splits) == nil)
    }
    let input = try gray(0.2)
    let neutral = ParametricCurveFeature(splits: splits)
    #expect(try FeatureRenderer().makeImage(from: input, feature: neutral) === input)
  }

  @Test func standardCurveAtRegionCrossovers() throws {
    // At the centre of a region the corresponding two weights are both 1/2.
    let samples: [(ParametricCurveFeature, CGFloat, CGFloat)] = [
      (.init(shadows: 100), 0.25, 0.3125),
      (.init(darks: 100), 0.5, 0.625),
      (.init(lights: -100), 0.5, 0.375),
      (.init(highlights: -100), 0.75, 0.6875),
      (.init(shadows: 100, splits: try #require(.init(shadow: 12.5, midtone: 50, highlight: 75))),
       0.125, 0.171875),
    ]
    for (curve, x, y) in samples {
      let input = try gray(x * x, alpha: 0.5)
      let output = try FeatureRenderer().makeImage(from: input, feature: curve)
      let expected = try gray(y * y, alpha: 0.5)
      #expect(output.extent == input.extent)
      #expect(RenderingFixtures.maximumDifference(output, expected) < RenderingFixtures.tolerance)
    }
  }

  @Test func primariesAndShadowTintRoundTrip() {
    typealias Primary = ColorCalibrationFeature.Primary
    var calibration = ColorCalibrationFeature(red: .init(hue: 20, saturation: -28),
      green: .init(hue: 40), blue: .init(saturation: 100), shadowTint: -12)
    #expect(Primary(validatingHue: 20, saturation: -28) == calibration.red)
    #expect(ColorCalibrationFeature(validatingRed: calibration.red, green: calibration.green,
      blue: calibration.blue, shadowTint: calibration.shadowTint) == calibration)
    for invalid in [Double.nan, .infinity, -.infinity, -101, 101] {
      #expect(Primary(validatingHue: invalid, saturation: 0) == nil)
      #expect(Primary(validatingHue: 0, saturation: invalid) == nil)
      #expect(ColorCalibrationFeature(validatingRed: .init(), green: .init(), blue: .init(),
        shadowTint: invalid) == nil)
    }
    calibration.red.hue = -.infinity
    calibration.red.saturation = -500
    calibration.shadowTint = 110
    #expect(calibration.red == Primary(saturation: -100))
    #expect(calibration.shadowTint == 100)
  }

  @Test func standardPrimaryMatchesChannelMatrix() throws {
    let input = try RenderingFixtures.normalizedSource()
    let calibration = ColorCalibrationFeature(red: .init(hue: 80, saturation: 20))
    let result = try FeatureRenderer().makeImage(from: input, feature: calibration)
    let expected = input.applyingFilter("CIColorMatrix", parameters: [
      "inputGVector": CIVector(x: 0.15, y: 0.85, z: 0, w: 0),
      "inputBVector": CIVector(x: -0.25, y: 0, z: 1.25, w: 0),
    ])
    #expect(result.extent == input.extent)
    #expect(RenderingFixtures.maximumDifference(result, expected) < RenderingFixtures.tolerance)
    #expect(RenderingFixtures.maximumDifference(result, input) > RenderingFixtures.visibleDifference)
  }

  @Test func standardShadowTintAffectsDarkGrayOnly() throws {
    let feature = ColorCalibrationFeature(shadowTint: 100)
    for value in [0.125, 0.75] {
      let input = try gray(value, alpha: 0.5)
      let output = try FeatureRenderer().makeImage(from: input, feature: feature)
      let pixel = RenderingFixtures.pixels(of: output)
      let delta: Float = value < 0.5 ? 0.125 * 0.1 * (1 - 0.15625) : 0
      let v = Float(value)
      let expected: [Float] = [(v + delta) / 2, (v - delta) / 2, (v + delta) / 2, 0.5]
      #expect(RenderingFixtures.maximumDifference(Array(pixel.prefix(4)), expected) < RenderingFixtures.tolerance)
    }
  }
}
