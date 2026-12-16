import BrightroomParametric
import BrightroomUI
import CoreImage
import Vision

/// The demo frames the first face Vision returns and centers the crop if there is none.
enum FaceFraming {

  static func automatic(aspectRatio: AspectRatio) -> InitialCrop {
    InitialCrop(framingAspectRatio: aspectRatio) { input in
      let boxes = await detectFaces(in: input.image)
      return crop(for: boxes.first, in: input.imageSize, aspectRatio: aspectRatio)
    }
  }

  /// Frames a normalized, bottom-left Vision box. A picker can pass the user's
  /// selection here without running the detector again.
  static func crop(for box: CGRect?, in size: CGSize, aspectRatio: AspectRatio) -> CropFeature {
    let bounds = CGRect(origin: .zero, size: size)
    var centered: CropFeature { CropFeature(rect: aspectRatio.rectThatFits(in: bounds)) }
    guard let box else { return centered }

    let face = VNImageRectForNormalizedRect(box, Int(size.width), Int(size.height))
    // Keep context around the face, then fit the ratio inside the visible region.
    let padded = face.insetBy(dx: -1.3 * face.width, dy: -1.3 * face.height)
    let visible = padded.intersection(bounds)
    guard !visible.isEmpty else { return centered }
    return CropFeature(rect: aspectRatio.rectThatFits(in: visible))
  }

  /// Vision's synchronous request runs on a dedicated queue to avoid blocking
  /// the main actor or a cooperative executor thread.
  private static let queue = DispatchQueue(label: "SwiftUIDemo.FaceFraming", qos: .userInitiated)

  static func detectFaces(in image: CIImage) async -> [CGRect] {
    guard !Task.isCancelled else { return [] }
    return await withCheckedContinuation { continuation in
      queue.async {
        let request = VNDetectFaceRectanglesRequest()
        request.revision = VNDetectFaceRectanglesRequestRevision2
        do {
          try VNImageRequestHandler(ciImage: image, orientation: .up).perform([request])
          continuation.resume(returning: request.results?.map(\.boundingBox) ?? [])
        } catch {
          continuation.resume(returning: [])
        }
      }
    }
  }
}
