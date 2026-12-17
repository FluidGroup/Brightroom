/// Parameters applied to the original RAW before the document's root feature.
public struct RAWDevelopment: Hashable, Sendable {

  public enum WhiteBalance: Hashable, Sendable {
    case asShot
    /// Neutral temperature in Kelvin (2,000...50,000) and tint (−150...150).
    case temperatureTint(kelvin: Float, tint: Float)
  }

  public enum ValidationError: Error, Equatable {
    case requiresRAWSource
    case invalidWhiteBalance
    case invalidExposure
  }

  public var whiteBalance: WhiteBalance

  /// Compensation in stops, relative to the decoder's baseline exposure.
  public var exposureEV: Float

  public init(whiteBalance: WhiteBalance = .asShot, exposureEV: Float = 0) {
    self.whiteBalance = whiteBalance
    self.exposureEV = exposureEV
  }

  func validate() throws {
    guard exposureEV.isFinite else { throw ValidationError.invalidExposure }
    if case .temperatureTint(let kelvin, let tint) = whiteBalance {
      guard (2000...50000).contains(kelvin), (-150...150).contains(tint) else {
        throw ValidationError.invalidWhiteBalance
      }
    }
  }
}
