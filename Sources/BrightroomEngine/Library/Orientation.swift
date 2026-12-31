import CoreGraphics
import ImageIO

#if canImport(UIKit)
import UIKit
#endif

extension CGSize {
  
  func applying(cgOrientation: CGImagePropertyOrientation) -> CGSize {
    switch cgOrientation {
    case .up, .upMirrored, .down, .downMirrored:
      return self
    case .left, .leftMirrored, .right, .rightMirrored:
      return .init(width: height, height: width)
    }
  }
  
}

#if canImport(UIKit)
extension CGImagePropertyOrientation {
  init(_ uiOrientation: UIImage.Orientation) {
    switch uiOrientation {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    @unknown default:
      fatalError()
    }
  }
}

extension UIImage.Orientation {
  init(_ cgOrientation: CGImagePropertyOrientation) {
    switch cgOrientation {
    case .up: self = .up
    case .upMirrored: self = .upMirrored
    case .down: self = .down
    case .downMirrored: self = .downMirrored
    case .left: self = .left
    case .leftMirrored: self = .leftMirrored
    case .right: self = .right
    case .rightMirrored: self = .rightMirrored
    }
  }
}
#endif
