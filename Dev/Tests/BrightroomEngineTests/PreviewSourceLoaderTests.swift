import CoreGraphics
import CoreImage
import Testing
import UIKit
import os

@testable import BrightroomEngine
@testable import BrightroomParametric

/// `PreviewSourceLoader` prepares one image's preview pixels for the editors;
/// it holds no edit and no history. Rendering belongs to the document.
@MainActor
struct PreviewSourceLoaderTests {

  private func makeImage(size: CGSize) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in
      UIColor.orange.setFill()
      UIRectFill(CGRect(origin: .zero, size: size))
    }
  }

  private func makeSourceImage() throws -> SourceImage {
    let cgImage = try #require(makeImage(size: CGSize(width: 8, height: 4)).cgImage)
    return SourceImage(cgImage: cgImage, orientation: .up)
  }

  @Test func `Loading publishes a preview without an edit`() async throws {
    let size = CGSize(width: 40, height: 20)
    let image = SourceImage(image: makeImage(size: size))
    let loader = PreviewSourceLoader(source: image)
    #expect(loader.phase == .idle)

    await loader.load()

    let previewSource = try #require(loader.previewSource)
    #expect(previewSource.source == image)
    #expect(previewSource.source.pixelSize == size)
    #expect(previewSource.thumbnail.extent.isEmpty == false)
    #expect(previewSource.image.extent.size == size)
  }

  @Test func `Phase moves from idle through loading to loaded`() async throws {
    let source = try makeSourceImage()
    let expected = PreviewSource(source: source, thumbnail: CIImage.empty(), image: CIImage.empty())
    let gate = Gate()
    let loader = PreviewSourceLoader(source: source) { _, _ in
      await gate.wait()
      return expected
    }
    #expect(loader.phase == .idle)

    let caller = Task { await loader.load() }
    while loader.phase == .idle {
      await Task.yield()
    }
    #expect(loader.phase == .loading)
    #expect(loader.previewSource == nil)

    await gate.open()
    await caller.value
    #expect(loader.phase == .loaded(expected))
    #expect(loader.previewSource == expected)
  }

  @Test func `The preparation starts while the main actor is busy`() async throws {
    let source = try makeSourceImage()
    let expected = PreviewSource(source: source, thumbnail: CIImage.empty(), image: CIImage.empty())
    let started = OSAllocatedUnfairLock(initialState: false)
    let loader = PreviewSourceLoader(source: source) { _, _ in
      started.withLock { $0 = true }
      return expected
    }

    // The editor's `.task` calls `load()`, and then the main actor is busy,
    // as it is during the editor's presentation animation. The decode must
    // not wait for it.
    let caller = Task { await loader.load() }
    let busyMainActor = Task { blockUntil(started, timeout: 2) }
    #expect(await busyMainActor.value)

    await caller.value
    #expect(loader.phase == .loaded(expected))
  }

  @Test func `Concurrent and later loads share one preparation`() async throws {
    let source = try makeSourceImage()
    let counter = Counter()
    let gate = Gate()
    let loader = PreviewSourceLoader(source: source) { source, _ in
      await counter.increment()
      await gate.wait()
      return await PreviewSource.make(from: source)
    }

    let first = Task { await loader.load() }
    let second = Task { await loader.load() }
    while loader.phase == .idle {
      await Task.yield()
    }
    await gate.open()
    await first.value
    await second.value
    let loaded = try #require(loader.previewSource)

    // A call after the preparation ended returns the same preview at once.
    await loader.load()
    #expect(loader.previewSource == loaded)
    #expect(await counter.value == 1)
  }

  @Test func `A failed preparation publishes failed and is not retried`() async throws {
    let counter = Counter()
    let loader = PreviewSourceLoader(source: try makeSourceImage()) { _, _ in
      await counter.increment()
      return nil
    }

    await loader.load()
    #expect(loader.phase == .failed)
    #expect(loader.previewSource == nil)

    await loader.load()
    #expect(loader.phase == .failed)
    #expect(await counter.value == 1)
  }

  @Test func `Cancelling a caller neither cancels the preparation nor leaves it loading`() async throws {
    let source = try makeSourceImage()
    let expected = PreviewSource(source: source, thumbnail: CIImage.empty(), image: CIImage.empty())
    let gate = Gate()
    let loader = PreviewSourceLoader(source: source) { _, _ in
      await gate.wait()
      // The preparation runs in its own task: a caller's cancellation does
      // not reach it.
      return Task.isCancelled ? nil : expected
    }

    // A SwiftUI `.task` whose view disappeared while loading.
    let cancelled = Task { await loader.load() }
    while loader.phase == .idle {
      await Task.yield()
    }
    cancelled.cancel()

    // The view reappears and loads again.
    let reappeared = Task { await loader.load() }
    await gate.open()
    await cancelled.value
    #expect(loader.phase == .loaded(expected))
    await reappeared.value
    #expect(loader.phase == .loaded(expected))
  }

  @Test func `Only the latest development is published and changing the size prepares new pixels`() async throws {
    let source = try SourceImage(contentsOf: _url(forResource: "AppleRAW_1", ofType: "DNG"))
    let original = PreviewSource(source: source, thumbnail: .empty(), image: .empty())
    let replacement = PreviewSource(source: source, thumbnail: .empty(), image: .empty())
    let staleStarted = Gate(), releaseStale = Gate()
    let latestStarted = Gate(), releaseLatest = Gate()
    let calls = Counter()
    let loader = PreviewSourceLoader(source: source) { _, request in
      await calls.increment()
      if request.rawDevelopment?.exposureEV == 1 {
        await staleStarted.open()
        await releaseStale.wait()
        return nil
      }
      if request.rawDevelopment?.exposureEV == 2 {
        await latestStarted.open()
        await releaseLatest.wait()
        return replacement
      }
      return original
    }
    await loader.load(rawDevelopment: .init())
    let stale = Task { await loader.load(rawDevelopment: .init(exposureEV: 1)) }
    await staleStarted.wait()
    #expect(loader.previewSource == original)
    let inspect = Task {
      await releaseStale.open()
      await latestStarted.wait()
      #expect(loader.phase == .loaded(original))
      await releaseLatest.open()
    }
    await loader.load(rawDevelopment: .init(exposureEV: 2))
    await inspect.value
    await stale.value
    #expect(loader.previewSource == replacement)
    await loader.load(rawDevelopment: .init(exposureEV: 2))
    #expect(await calls.value == 3)
    await loader.load(.init(rawDevelopment: .init(exposureEV: 2), previewShortSideLength: 320))
    #expect(await calls.value == 4)
  }

  /// A host's view and the canvas share the loader: the view's `load()` waits
  /// for the canvas's development instead of replacing it.
  @Test func `A load without a development keeps the one asked for last, and nil is as shot for a RAW`() async throws {
    let source = try SourceImage(contentsOf: _url(forResource: "AppleRAW_1", ofType: "DNG"))
    let requests = Recorder()
    let loader = PreviewSourceLoader(source: source) { source, request in
      await requests.append(request.rawDevelopment)
      // A new image per preparation, so the test can tell them apart.
      let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
      return PreviewSource(source: source, thumbnail: image, image: image)
    }

    // Before the canvas asks, a view's `load()` prepares the shooting
    // settings, which the canvas's request for `RAWDevelopment()` shares.
    await loader.load()
    let asShot = try #require(loader.previewSource)
    await loader.load(rawDevelopment: RAWDevelopment())
    #expect(loader.previewSource?.image === asShot.image)

    await loader.load(rawDevelopment: RAWDevelopment(exposureEV: 1))
    let developed = try #require(loader.previewSource)
    #expect(developed.image !== asShot.image)
    await loader.load()
    #expect(loader.previewSource?.image === developed.image)
    #expect(await requests.values == [RAWDevelopment(), RAWDevelopment(exposureEV: 1)])
  }

  /// SwiftUI starts sibling tasks in no set order, so a host view's `load()`
  /// can ask before the canvas does: it then waits for the canvas's pixels.
  @Test func `A load that the canvas's development replaces returns with the canvas's pixels`() async throws {
    let source = try SourceImage(contentsOf: _url(forResource: "AppleRAW_1", ofType: "DNG"))
    let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
    let developed = PreviewSource(source: source, thumbnail: image, image: image)
    let asShotStarted = Gate(), releaseAsShot = Gate()
    let developedStarted = Gate(), releaseDeveloped = Gate()
    let requests = Recorder()
    let loader = PreviewSourceLoader(source: source) { source, request in
      await requests.append(request.rawDevelopment)
      guard request.rawDevelopment == RAWDevelopment() else {
        await developedStarted.open()
        await releaseDeveloped.wait()
        return developed
      }
      await asShotStarted.open()
      await releaseAsShot.wait()
      return PreviewSource(source: source, thumbnail: .empty(), image: .empty())
    }

    // The host view asks first, for the shooting settings; the canvas then
    // asks for its document's development, which replaces that preparation.
    let hasReturned = OSAllocatedUnfairLock(initialState: false)
    let hostView = Task {
      await loader.load()
      hasReturned.withLock { $0 = true }
      return loader.phase
    }
    await asShotStarted.wait()
    let canvas = Task { await loader.load(rawDevelopment: RAWDevelopment(exposureEV: 1)) }
    await Task.yield()
    await releaseAsShot.open()

    // The replaced preparation has ended and the canvas's is held, so a load
    // that returned meanwhile would have returned while loading.
    await developedStarted.wait()
    try await Task.sleep(for: .milliseconds(50))
    #expect(hasReturned.withLock { $0 } == false, "load() returned before the pixels it waits for")
    await releaseDeveloped.open()
    #expect(await hostView.value == .loaded(developed))
    await canvas.value
    #expect(await requests.values == [RAWDevelopment(), RAWDevelopment(exposureEV: 1)])
  }

  @Test func `A document renders over its preview's source image`() async throws {
    let size = CGSize(width: 40, height: 20)
    let cgImage = try #require(makeImage(size: size).cgImage)
    let previewSource = PreviewSource.test(cgImage: cgImage)

    let crop = CropFeature.test(imageSize: size, topLeftRect: CGRect(x: 4, y: 2, width: 16, height: 12))
    let rendered = try await EditingDocument(source: previewSource.source, feature: crop).render()

    let image = try rendered.cgImage
    #expect(image.width == 16)
    #expect(image.height == 12)
  }
}

/// Blocks the calling thread until `flag` is set or `timeout` passes, and
/// returns whether it was set.
private func blockUntil(_ flag: OSAllocatedUnfairLock<Bool>, timeout: TimeInterval) -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if flag.withLock({ $0 }) {
      return true
    }
    usleep(1_000)
  }
  return flag.withLock { $0 }
}

/// Holds a preparation until the test opens it.
private actor Gate {

  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    guard isOpen == false else {
      return
    }
    await withCheckedContinuation { waiters.append($0) }
  }

  func open() {
    isOpen = true
    for waiter in waiters {
      waiter.resume()
    }
    waiters.removeAll()
  }
}

/// Counts preparations.
private actor Counter {

  private(set) var value = 0

  func increment() {
    value += 1
  }
}

/// Records the development of each preparation, in order.
private actor Recorder {

  private(set) var values: [RAWDevelopment?] = []

  func append(_ value: RAWDevelopment?) {
    values.append(value)
  }
}
