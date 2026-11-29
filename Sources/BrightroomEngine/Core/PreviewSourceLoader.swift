//
// Copyright (c) 2018 Muukii <muukii.app@gmail.com>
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
import StateGraph

import BrightroomParametric

/// The pixels an editor shows for one source image: a small thumbnail and the
/// downsampled editing source.
package struct PreviewSource: Equatable, Sendable {

  /// The source image these pixels were prepared from. Its `pixelSize` is the
  /// domain documents of this image are authored in.
  package let source: SourceImage

  /// A small oriented thumbnail (short side at most 180 pixels), used for
  /// previews such as filter swatches.
  package let thumbnail: CIImage

  /// The oriented, downsampled editing source (zero origin). It is
  /// GPU-resident when a Metal device is available.
  package let image: CIImage
}

/// Prepares the preview pixels of one source image for BrightroomUI's editors.
///
/// Package access: editors in BrightroomUI (`ImageEditorCanvas`,
/// `ImageEditor`) create a loader for their document's source image through
/// `PreviewSourceReader` and keep it while they are shown. Apps never create
/// one. A custom editor can obtain its developed input with `EditingDocument.makeInputImage()`.
///
/// The loader holds no edit and no history: `EditingDocument` does. It only
/// prepares the current development into a `PreviewSource`, which the editor's views
/// share. Releasing the loader releases its prepared preview.
@MainActor
package final class PreviewSourceLoader {

  // MARK: - Nested Types

  /// Where the loader is in preparing its `PreviewSource`.
  package enum Phase: Equatable {
    /// `load()` has not been called.
    case idle
    /// The image is being decoded and uploaded.
    case loading
    /// The preview is ready.
    case loaded(PreviewSource)
    /// Preparation failed, for example because the image's pixels cannot be
    /// decoded although its header was readable, or because the file behind
    /// the image changed. Editors show the failure and keep an exit available.
    /// The loader does not retry.
    case failed
  }

  // MARK: - State Properties

  /// Published on the main actor. During a refresh, the last loaded image stays visible.
  @GraphStored package private(set) var phase: Phase = .idle

  /// The prepared preview; nil until `phase` is `.loaded`.
  package var previewSource: PreviewSource? {
    guard case .loaded(let previewSource) = phase else {
      return nil
    }
    return previewSource
  }

  // MARK: - Stored Properties

  /// The source image this loader prepares.
  package let source: SourceImage

  struct Request: Equatable, Sendable {
    var rawDevelopment: RAWDevelopment?
    var thumbnailShortSideLength = PreviewSource.thumbnailShortSideLength
    var previewShortSideLength = PreviewSource.previewShortSideLength
  }

  private let prepare: @Sendable (SourceImage, Request) async -> PreviewSource?
  private var requested: Request?
  private var displayed: Request?
  private var decoding: Task<PreviewSource?, Never>?
  private var preparation: Task<Void, Never>?

  package convenience init(source: SourceImage) {
    self.init(source: source, prepare: { await PreviewSource.make(from: $0, request: $1) })
  }

  init(
    source: SourceImage,
    prepare: @escaping @Sendable (SourceImage, Request) async -> PreviewSource?
  ) {
    self.source = source
    self.prepare = prepare
  }

  /// Concurrent requests for the same settings share their preparation.
  /// The displayed pixels stay mounted until their replacement is ready.
  package func load(rawDevelopment: RAWDevelopment? = nil) async {
    await load(Request(rawDevelopment: rawDevelopment))
  }

  func load(_ request: Request) async {
    guard !Task.isCancelled else { return }
    if requested != request {
      requested = request
      preparation?.cancel()
      let previous = decoding
      previous?.cancel()
      if displayed == request, previewSource != nil {
        preparation = nil
        return
      }
      if previewSource == nil { phase = .loading }
      let prepare = prepare
      let source = source
      // Core Image may already be rendering. Serialize replacements and skip
      // superseded requests before allocating another preview.
      let next = Task.detached(priority: Task.currentPriority) {
        if let previous { _ = await previous.value }
        guard !Task.isCancelled else { return nil as PreviewSource? }
        let result = await prepare(source, request)
        return Task.isCancelled ? nil : result
      }
      decoding = next
      preparation = Task { [weak self] in
        let preview = await next.value
        guard !Task.isCancelled, let self else { return }
        self.decoding = nil
        self.displayed = preview == nil ? nil : request
        self.phase = preview.map(Phase.loaded) ?? .failed
      }
    }
    await preparation?.value
  }

  deinit {
    EngineLog.debug("[PreviewSourceLoader] deinit")
  }
}

extension PreviewSource {

  /// The editing source is downsampled so that its SHORT side is at most this
  /// value; the long side scales with the aspect ratio and is larger for
  /// anything but a square (a 4032×3024 photo loads at 3413×2560). A source
  /// whose short side is already below it — a wide panorama, say — is not
  /// downsampled at all. See
  /// `ImageDecoding.makeResizedCGImage(from:shortSideLength:)`.
  ///
  /// The canvas preview bake cap
  /// `EditingCanvasImageProcessing.contentBakeMaxPixelSize` (BrightroomUI)
  /// carries the same number but caps the LONGEST side, so the two resolutions
  /// coincide only for square content; otherwise the bake resamples somewhat
  /// below the editing source. Keep the numbers together anyway: they express
  /// one intent, and neither module can enforce the relation at compile time.
  static let previewShortSideLength: CGFloat = 2560

  /// The largest short side of `thumbnail`; a smaller source is not
  /// upscaled.
  static let thumbnailShortSideLength: CGFloat = 180

  @concurrent
  static func make(
    from source: SourceImage, request: PreviewSourceLoader.Request = .init()
  ) async -> PreviewSource? {
    guard let preprocessor = try? Preprocessor(source: source, development: request.rawDevelopment),
      let image = preprocessor.makePreviewImage(shortSideLength: request.previewShortSideLength, gpuResident: true),
      !Task.isCancelled,
      let thumbnail = preprocessor.makePreviewImage(shortSideLength: request.thumbnailShortSideLength, gpuResident: false)
    else { return nil }
    return PreviewSource(source: source, thumbnail: thumbnail, image: image)
  }
}
