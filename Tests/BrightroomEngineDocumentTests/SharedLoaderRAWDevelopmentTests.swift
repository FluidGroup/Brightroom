import BrightroomParametric
import CoreGraphics
import CoreImage
import Foundation
import Metal
import SwiftUI
import Testing

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@testable import BrightroomEngine
@testable import BrightroomUI

/// A RAW document's development reaches a `PreviewSourceLoader` the host
/// shares with the canvas: the canvas asks the loader for the document's
/// development, a host view that waits for the pixels with `load()` does not
/// replace it, and a new development is drawn by the same canvas, so its
/// viewport stays. A host that shows its own loading and failure views, as
/// `ImageEditorCanvas` documents, develops the RAW once for the document's
/// development and asks again after a failure.
@MainActor
@Suite(.serialized)
struct SharedLoaderRAWDevelopmentTests {

  private static let url = Bundle.module.url(forResource: "Bayer", withExtension: "dng")!

  /// The canvas over the host's loader, beside a view that waits for the
  /// loader's pixels, as a host's histogram does.
  private struct SharingHost: View {
    let document: ImageEditorDocument
    let loader: PreviewSourceLoader

    var body: some View {
      ZStack {
        ImageEditorCanvas(
          document: .constant(document),
          previewSourceLoader: loader,
          areAnimationsEnabled: false
        )
        .editingTarget(nil)
        Color.clear
          .task(id: ObjectIdentifier(loader)) { await loader.load() }
      }
    }
  }

  /// Shows the canvas only once the loader has loaded, with views of its own
  /// meanwhile and on failure, and starts the loader for the document's
  /// development outside them, as `ImageEditorCanvas` documents.
  private struct OwnPhaseViewsHost: View {
    let document: ImageEditorDocument
    let loader: PreviewSourceLoader

    var body: some View {
      ZStack {
        switch loader.phase {
        case .loaded:
          ImageEditorCanvas(
            document: .constant(document),
            previewSourceLoader: loader,
            areAnimationsEnabled: false
          )
          .editingTarget(nil)
        case .failed:
          Text(verbatim: "Failed")
        case .idle, .loading:
          ProgressView()
        }
      }
      .task(id: document.rawDevelopment) {
        await loader.load(rawDevelopment: document.rawDevelopment)
      }
    }
  }

  @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
  func `The canvas asks a shared loader for the document's development, and a new one keeps the canvas`() async throws {
    let source = try SourceImage(contentsOf: Self.url)
    let document = ImageEditorDocument(source: source)
    try #require(document.rawDevelopment == RAWDevelopment())
    let requests = Recorder()
    let loader = PreviewSourceLoader(source: source) { source, request in
      await requests.append(request.rawDevelopment)
      return await PreviewSource.make(from: source, request: request)
    }
    let mount = Mount(SharingHost(document: document, loader: loader))
    defer { mount.close() }

    let canvas = try await mount.canvas(drawing: loader)
    let asShot = try #require(loader.previewSource)
    #expect(
      await requests.values == [RAWDevelopment()],
      "The host's load() and the canvas's request share one development."
    )
    #if os(macOS)
    canvas.zoomIn()
    let position = canvas.navigation.position
    #expect(position.scale > canvas.navigation.fitScale)
    #endif

    var developed = document
    try developed.setRAWDevelopment(RAWDevelopment(exposureEV: 1))
    mount.show(SharingHost(document: developed, loader: loader))
    let redrawn = try await mount.canvas(drawing: loader, other: asShot)
    #expect(redrawn === canvas, "A new development keeps the canvas and its viewport.")
    #expect(await requests.values == [RAWDevelopment(), RAWDevelopment(exposureEV: 1)])
    #if os(macOS)
    #expect(canvas.navigation.position == position)
    #endif

    // A view that waits for the pixels afterwards keeps the development.
    let shown = try #require(loader.previewSource)
    await loader.load()
    #expect(loader.previewSource == shown)
    #expect(await requests.values.count == 2)
  }

  @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
  func `A host showing its own loading views develops the document's development once, and asks again after a failure`() async throws {
    let source = try SourceImage(contentsOf: Self.url)
    var document = ImageEditorDocument(source: source)
    try document.setRAWDevelopment(RAWDevelopment(exposureEV: 1))
    let failing = RAWDevelopment(exposureEV: 2)
    let requests = Recorder()
    let loader = PreviewSourceLoader(source: source) { source, request in
      await requests.append(request.rawDevelopment)
      guard request.rawDevelopment != failing else {
        return nil
      }
      return await PreviewSource.make(from: source, request: request)
    }
    let mount = Mount(OwnPhaseViewsHost(document: document, loader: loader))
    defer { mount.close() }

    _ = try await mount.canvas(drawing: loader)
    #expect(
      await requests.values == [RAWDevelopment(exposureEV: 1)],
      "The canvas mounts on the document's development, and its request shares the host's."
    )

    // The host's failure view replaces the canvas, and with it the canvas's
    // request; the host's own asks again when the development changes back.
    var failed = document
    try failed.setRAWDevelopment(failing)
    mount.show(OwnPhaseViewsHost(document: failed, loader: loader))
    try await mount.layOut(until: { loader.phase == .failed })
    mount.show(OwnPhaseViewsHost(document: document, loader: loader))
    _ = try await mount.canvas(drawing: loader)
    #expect(await requests.values == [RAWDevelopment(exposureEV: 1), failing, RAWDevelopment(exposureEV: 1)])
  }
}

/// Records the development of each preparation, in order.
private actor Recorder {

  private(set) var values: [RAWDevelopment?] = []

  func append(_ value: RAWDevelopment?) {
    values.append(value)
  }
}

/// A window showing a test's view; on macOS it is never ordered in, so it
/// never shows on a screen.
@MainActor
private final class Mount<Content: View> {

  #if os(iOS)
  private let window: UIWindow
  private let controller: UIHostingController<Content>
  #elseif os(macOS)
  private let window: NSWindow
  private let hostingView: NSHostingView<Content>
  #endif

  init(_ rootView: Content) {
    #if os(iOS)
    controller = UIHostingController(rootView: rootView)
    window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.makeKeyAndVisible()
    #elseif os(macOS)
    _ = NSApplication.shared
    hostingView = NSHostingView(rootView: rootView)
    window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 300, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hostingView
    #endif
  }

  func show(_ rootView: Content) {
    #if os(iOS)
    controller.rootView = rootView
    #elseif os(macOS)
    hostingView.rootView = rootView
    #endif
  }

  func close() {
    #if os(iOS)
    window.isHidden = true
    #elseif os(macOS)
    window.orderOut(nil)
    window.contentView = nil
    window.close()
    #endif
  }

  /// Lays the window out until `condition` holds, for five seconds at most.
  func layOut(
    until condition: () -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws {
    for _ in 0..<250 {
      #if os(iOS)
      controller.view.layoutIfNeeded()
      #elseif os(macOS)
      hostingView.layoutSubtreeIfNeeded()
      #endif
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("The condition did not hold", sourceLocation: sourceLocation)
    throw CancellationError()
  }

  /// Lays the window out until its canvas has drawn the loader's preview
  /// source, one other than `previous` when given, for five seconds at most.
  func canvas(
    drawing loader: PreviewSourceLoader,
    other previous: PreviewSource? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async throws -> EditingCanvasView {
    for _ in 0..<250 {
      #if os(iOS)
      controller.view.layoutIfNeeded()
      let found = Self.findCanvas(in: controller.view)
      #elseif os(macOS)
      hostingView.layoutSubtreeIfNeeded()
      let found = Self.findCanvas(in: hostingView)
      #endif
      if let previewSource = loader.previewSource, previewSource != previous,
        let canvas = found, Self.canvas(canvas, draws: previewSource.image)
      {
        return canvas
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("No canvas drew the loader's preview source", sourceLocation: sourceLocation)
    throw CancellationError()
  }

  #if os(iOS)
  /// Whether the viewer surface of `canvas` has built its render images over
  /// `image`.
  private static func canvas(_ canvas: EditingCanvasView, draws image: CIImage) -> Bool {
    canvas.toolSurface.currentCanvasRenderInputKey?.sourceImage == ObjectIdentifier(image)
  }

  private static func findCanvas(in view: UIView) -> EditingCanvasView? {
    if let canvas = view as? EditingCanvasView {
      return canvas
    }
    return view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
  }
  #elseif os(macOS)
  /// Whether the viewer of `canvas` has built its render images over `image`
  /// and drawn a frame.
  private static func canvas(_ canvas: EditingCanvasView, draws image: CIImage) -> Bool {
    canvas.source.editingSourceImage === image
      && canvas.surface.canvasView?.hasRenderImages == true
      && canvas.surface.displayedViewport != nil
  }

  private static func findCanvas(in view: NSView) -> EditingCanvasView? {
    if let canvas = view as? EditingCanvasView {
      return canvas
    }
    return view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
  }
  #endif
}
