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

/// The pixels an editor shows for one source image: a small thumbnail and a
/// downsampled editing copy, prepared for one RAW development.
///
/// Only a `PreviewSourceLoader` creates one. Pass it to the views that read
/// the pixels the canvas shows, such as a histogram, filter swatches or a
/// gray point; a feature they evaluate over it is authored over `source`.
/// For a RAW source the pixels are developed with the development the loader
/// was asked for, so they are the input the document's root feature
/// receives: another development gives a new value, with new images and the
/// same `source`. A view that caches work done over these pixels keys it by
/// the value or its images, not by `source` alone.
///
/// The editing copy is GPU-resident when a Metal device is available, and
/// lives as long as the loader or any copy of this value. A document never
/// holds one: it keeps only its `SourceImage`.
public struct PreviewSource: Equatable, Sendable {

  /// The source image these pixels were prepared from. Its `pixelSize` is the
  /// domain documents of this image are authored in.
  public let source: SourceImage

  /// A small oriented thumbnail (short side at most 180 pixels), used for
  /// previews such as filter swatches.
  public let thumbnail: CIImage

  /// The oriented, downsampled editing copy (zero origin) that the canvas
  /// shows: its short side is at most 2560 pixels. It is GPU-resident when a
  /// Metal device is available.
  public let image: CIImage
}

/// Prepares the preview pixels of one source image: the `PreviewSource` an
/// editor's views share.
///
/// Prepare one loader for each open image and share it with every view that
/// shows the image, so the image is decoded once for each development: pass
/// it to `ImageEditorCanvas(document:previewSourceLoader:)`, and pass its
/// `previewSource` to the views that read the canvas's pixels. In SwiftUI,
/// `PreviewSourceReader` (BrightroomUI) creates the loader and keeps it while
/// it shows that source image:
///
/// ```swift
/// PreviewSourceReader(source: document.source) { loader in
///   ImageEditorCanvas(document: $document, previewSourceLoader: loader)
///   if let previewSource = loader.previewSource {
///     // A histogram, filter swatches or a gray point: pass previewSource.
///   }
/// }
/// ```
///
/// A loader prepares one development of a RAW source at a time: the one it
/// was asked for last (`load(rawDevelopment:)`). The canvas asks for its
/// document's `rawDevelopment` when it appears and whenever it changes, so
/// the views that share the loader receive the developed pixels too. A view
/// that shows the pixels without a canvas asks for the document's
/// development itself. Views that show two developments of one image at
/// once, such as a before and after, need a loader each.
///
/// The loader holds no edit and no history: `EditingDocument` does, and it
/// keeps only the lightweight `SourceImage`. The prepared pixels, the
/// GPU-resident editing copy included, live as long as the loader or any
/// copy of its `PreviewSource`, so release the loader when the image closes.
/// An editor that renders without a loader takes the developed input from
/// `EditingDocument.makeInputImage()`.
@MainActor
public final class PreviewSourceLoader {

  // MARK: - Nested Types

  /// Where the loader is in preparing its `PreviewSource`.
  public enum Phase: Equatable, Sendable {
    /// Nothing has been asked of the loader yet.
    case idle
    /// No preview source is shown yet: the first one is being prepared, or,
    /// after a failure, the one of another development. The image is
    /// decoded, or the RAW developed, and its editing copy uploaded.
    case loading
    /// The preview source is ready. While another development is prepared,
    /// the phase keeps this one, so the views keep showing it.
    case loaded(PreviewSource)
    /// Preparation failed, for example because the image's pixels cannot be
    /// decoded although its header was readable, or because the file behind
    /// the image changed. The loader does not retry the same development;
    /// asking for another development prepares again. Show the failure and
    /// keep a way out, as the canvas does.
    case failed
  }

  // MARK: - State Properties

  /// `.idle`, then `.loading` once a load is first asked for, then `.loaded`
  /// or `.failed`. A later development keeps `.loaded` with the previous
  /// preview source until its own is ready. It changes on the main actor,
  /// and a SwiftUI view that reads it updates when it changes.
  public var phase: Phase {
    currentPhase
  }

  /// The prepared preview source; nil until `phase` is `.loaded`.
  public var previewSource: PreviewSource? {
    guard case .loaded(let previewSource) = phase else {
      return nil
    }
    return previewSource
  }

  /// The storage of `phase`. Private, because `@GraphStored` gives its
  /// storage node the property's access level, and a public node would let
  /// any caller set the phase.
  @GraphStored private var currentPhase: Phase = .idle

  // MARK: - Stored Properties

  /// The source image this loader prepares.
  public let source: SourceImage

  /// What one preparation makes: the development, and the sizes of the
  /// editing copy and the thumbnail.
  struct Request: Equatable, Sendable {
    var rawDevelopment: RAWDevelopment?
    var thumbnailShortSideLength = PreviewSource.thumbnailShortSideLength
    var previewShortSideLength = PreviewSource.previewShortSideLength
  }

  private let prepare: @Sendable (SourceImage, Request) async -> PreviewSource?

  /// The request asked for last; nil until the first load.
  private var requested: Request?

  /// The request `phase` shows the preview source of; nil until one is
  /// loaded, and after a failure.
  private var displayed: Request?

  /// The preparation running off the main actor, which the next one waits
  /// for.
  private var decoding: Task<PreviewSource?, Never>?

  /// Publishes the latest request's result on the main actor; every load of
  /// that request awaits it.
  private var preparation: Task<Void, Never>?

  // MARK: - Initializers

  /// Creates a loader that prepares `source` once a load is asked for. It
  /// costs nothing until then.
  public convenience init(source: SourceImage) {
    self.init(source: source, prepare: { await PreviewSource.make(from: $0, request: $1) })
  }

  /// Creates a loader that prepares `source` with `prepare`, which returns nil
  /// on failure. Tests use it to count, delay, or fail the preparation.
  init(
    source: SourceImage,
    prepare: @escaping @Sendable (SourceImage, Request) async -> PreviewSource?
  ) {
    self.source = source
    self.prepare = prepare
  }

  // MARK: - Loading

  /// Prepares the preview source of the development asked for last, and
  /// returns once `phase` is `.loaded` or `.failed` for the development
  /// asked for last by then.
  ///
  /// Once a development has been asked for, it asks for nothing new: it
  /// waits for those pixels, and for those of a development asked for while
  /// it waits, such as the one a canvas asks for. Before any request it asks
  /// for the shooting settings, as `load(rawDevelopment: nil)` does. Beside a
  /// canvas, which can ask after it, that costs a RAW one more development
  /// whose pixels can show first, so a view beside a canvas calls
  /// `load(rawDevelopment: document.rawDevelopment)` instead, which shares
  /// the canvas's preparation whichever of the two asks first. See
  /// `load(rawDevelopment:)` for how a preparation runs.
  public func load() async {
    var request = (requested ?? Request()).adapted(to: source)
    while true {
      await load(request)
      // A later request replaced the one awaited: wait for its pixels too.
      guard !Task.isCancelled, let latest = requested, latest != request else { return }
      request = latest
    }
  }

  /// Prepares the preview source of `rawDevelopment`, and returns once
  /// `phase` is `.loaded` or `.failed` for it, or, when a later request
  /// replaces it, once its own preparation has ended. Core Image work already
  /// running for it is not interrupted, so a replaced request can take as
  /// long as a whole development to return.
  ///
  /// Pass the document's `rawDevelopment`: nil for a bitmap. For a RAW source
  /// nil means the shooting settings, as `RAWDevelopment()` does, and both
  /// share one preparation. A development for a bitmap fails the
  /// preparation.
  ///
  /// The first request starts a preparation off the main actor at once,
  /// without waiting for the main actor to be free, and every request for
  /// the same development, concurrent or later, awaits that preparation, so
  /// the image is decoded once for it. The preparation is not tied to any
  /// caller's task: cancelling a caller (a SwiftUI `.task` whose view
  /// disappeared) neither cancels it for the others nor leaves `phase` at
  /// `.loading`. A request for another development cancels the preparation
  /// it replaces, waits for Core Image work already running, and keeps the
  /// loaded preview source in `phase` until its own is ready; a request for
  /// the development already shown prepares nothing.
  ///
  /// The canvas calls it with its document's development when it appears and
  /// whenever the development changes. A view that shows the pixels without
  /// a canvas calls it the same way, in a `.task` whose id changes with the
  /// loader and with `document.rawDevelopment`, and so does a host that shows
  /// the canvas only once `phase` is `.loaded`: its request comes first, and
  /// the canvas's shares it.
  public func load(rawDevelopment: RAWDevelopment?) async {
    await load(Request(rawDevelopment: rawDevelopment))
  }

  func load(_ request: Request) async {
    guard !Task.isCancelled else { return }
    let request = request.adapted(to: source)
    if requested != request {
      requested = request
      preparation?.cancel()
      let previous = decoding
      previous?.cancel()
      if displayed == request, previewSource != nil {
        preparation = nil
        return
      }
      if previewSource == nil { currentPhase = .loading }
      let prepare = prepare
      let source = source
      // Detached, so the preparation starts now rather than when the main
      // actor next runs a task (an editor's presentation animation can hold
      // it for tens of milliseconds), and so no caller's cancellation reaches
      // it. Core Image may already be rendering: serialize replacements and
      // skip superseded requests before allocating another preview.
      let next = Task.detached(priority: Task.currentPriority) {
        if let previous { _ = await previous.value }
        guard !Task.isCancelled else { return nil as PreviewSource? }
        let result = await prepare(source, request)
        return Task.isCancelled ? nil : result
      }
      decoding = next
      // Publishes `phase` on the main actor once the preparation ends.
      preparation = Task { [weak self] in
        let preview = await next.value
        // A request that replaced this one publishes instead. `self` is
        // defensive only: every load caller keeps the loader alive until
        // this task ends.
        guard !Task.isCancelled, let self else { return }
        if preview == nil {
          // Past the guard nil is a failure: a replaced request was cancelled.
          EngineLog.error(.preview, "Failed to prepare the preview source.")
        }
        self.decoding = nil
        self.displayed = preview == nil ? nil : request
        self.currentPhase = preview.map(Phase.loaded) ?? .failed
      }
    }
    await preparation?.value
  }

  deinit {
    EngineLog.debug("[PreviewSourceLoader] deinit")
  }
}

extension PreviewSourceLoader.Request {

  /// The request with nil spelled as the shooting settings for a RAW source,
  /// which develops the two the same way, so they share one preparation.
  fileprivate func adapted(to source: SourceImage) -> Self {
    guard rawDevelopment == nil, case .raw = source.kind else {
      return self
    }
    var request = self
    request.rawDevelopment = RAWDevelopment()
    return request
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

  /// Prepares `source` for `request`: decodes a bitmap, or develops a RAW at
  /// full resolution, into the editing copy, uploaded to the GPU, and the
  /// thumbnail; nil when the pixels cannot be prepared or the calling task
  /// is cancelled between the two.
  ///
  /// Runs off the calling actor: decoding, developing and the upload's wait
  /// block.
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
