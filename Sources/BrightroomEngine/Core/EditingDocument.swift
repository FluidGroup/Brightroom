//
// Copyright (c) 2026 Muukii <muukii.app@gmail.com>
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
import QuartzCore

import BrightroomParametric

/// A value containing the fixed source, its current edit and its commit-style history.
/// The root feature is authored in the oriented pixel coordinates of `source.pixelSize`.
/// Copies are independent. Only `commit()` records an edit in the undo history.
public struct EditingDocument<Content: Feature & Equatable>: Equatable, Sendable {

  /// The original this document edits, fixed for its lifetime.
  public let source: SourceImage

  /// The feature and RAW settings to evaluate together.
  public private(set) var snapshot: Snapshot

  /// The current root feature, applied to the developed input.
  public var feature: Content {
    get { snapshot.feature }
    set { snapshot.feature = newValue }
  }

  /// The current development for a RAW source, or nil for a bitmap.
  public var rawDevelopment: RAWDevelopment? { snapshot.rawDevelopment }

  /// Changes the current development after validating both settings. Commit
  /// when this change should become an undo step.
  public mutating func setRAWDevelopment(_ development: RAWDevelopment) throws {
    guard rawDevelopment != nil else { throw RAWDevelopment.ValidationError.requiresRAWSource }
    try development.validate()
    snapshot.rawDevelopment = development
  }

  /// Replacing a legacy, feature-only history on a RAW uses as-shot development.
  public var history: History {
    get { storedHistory }
    set { storedHistory = newValue.adapted(to: source) }
  }

  private var storedHistory: History
  private var committed: Snapshot

  /// Starts with the supplied feature and the shooting settings as its committed state.
  public init(source: SourceImage, feature: Content, history: History = History()) {
    self.source = source
    self.snapshot = Snapshot(feature: feature).adapted(to: source)
    self.committed = snapshot
    self.storedHistory = history.adapted(to: source)
  }

  /// Restores a complete edit as the committed state, including its development.
  public init(source: SourceImage, snapshot: Snapshot, history: History = History()) throws {
    if case .bitmap = source.kind,
      snapshot.rawDevelopment != nil || history.undoSnapshots.contains(where: { $0.rawDevelopment != nil })
        || history.redoSnapshots.contains(where: { $0.rawDevelopment != nil })
    {
      throw RAWDevelopment.ValidationError.requiresRAWSource
    }
    self.source = source
    self.snapshot = snapshot.adapted(to: source)
    self.committed = self.snapshot
    self.storedHistory = history.adapted(to: source)
  }

  /// Whether either the feature or its input development changed since the last commit.
  public var hasUncommittedChanges: Bool { snapshot != committed }

  public var canUndo: Bool { hasUncommittedChanges || !storedHistory.undoSnapshots.isEmpty }

  public var canRedo: Bool { !hasUncommittedChanges && !storedHistory.redoSnapshots.isEmpty }

  /// Records a changed edit and clears any redo branch.
  public mutating func commit() {
    guard hasUncommittedChanges else { return }
    storedHistory.undoSnapshots.append(committed)
    storedHistory.trimToLimit()
    storedHistory.redoSnapshots.removeAll()
    committed = snapshot
  }

  /// Restores the last commit if there are uncommitted changes, otherwise the
  /// preceding undo step. Redo can restore either edit, including at a limit of zero.
  public mutating func undo() {
    if hasUncommittedChanges {
      storedHistory.redoSnapshots = [snapshot]
      snapshot = committed
      return
    }
    guard let previous = storedHistory.undoSnapshots.popLast() else { return }
    storedHistory.redoSnapshots.append(committed)
    committed = previous
    snapshot = previous
  }

  /// Reapplies the most recently undone edit while the current edit is committed.
  public mutating func redo() {
    guard canRedo, let next = storedHistory.redoSnapshots.popLast() else { return }
    storedHistory.undoSnapshots.append(committed)
    storedHistory.trimToLimit()
    committed = next
    snapshot = next
  }

  /// Restores the committed feature and development without changing the history.
  public mutating func discardUncommittedChanges() {
    snapshot = committed
  }
}

extension EditingDocument {

  /// One edit in the source's coordinates. Hosts can reconstruct these values
  /// from their own storage format.
  public struct Snapshot: Equatable, Sendable {
    public var feature: Content
    public fileprivate(set) var rawDevelopment: RAWDevelopment?

    public init(feature: Content) {
      self.feature = feature
    }

    public init(feature: Content, rawDevelopment: RAWDevelopment) throws {
      try rawDevelopment.validate()
      self.feature = feature
      self.rawDevelopment = rawDevelopment
    }

    fileprivate func adapted(to source: SourceImage) -> Self {
      var result = self
      switch source.kind {
      case .bitmap: result.rawDevelopment = nil
      case .raw: result.rawDevelopment = rawDevelopment ?? RAWDevelopment()
      }
      return result
    }
  }

  public struct History: Equatable, Sendable {

    /// The maximum number of undo steps. Nil keeps every step.
    public var limit: Int? {
      didSet {
        Self.requireValidLimit(limit)
        trimToLimit()
      }
    }

    /// Previous commits, oldest first, and undone commits, next redo last.
    public fileprivate(set) var undoSnapshots: [Snapshot]
    public fileprivate(set) var redoSnapshots: [Snapshot]

    /// Feature-only views for hosts that store just the root feature.
    public var undoStack: [Content] { undoSnapshots.map(\.feature) }
    public var redoStack: [Content] { redoSnapshots.map(\.feature) }

    public init(limit: Int? = 100) {
      self.init(undoSnapshots: [], redoSnapshots: [], limit: limit)
    }

    public init(undoStack: [Content], redoStack: [Content], limit: Int? = 100) {
      self.init(
        undoSnapshots: undoStack.map(Snapshot.init(feature:)),
        redoSnapshots: redoStack.map(Snapshot.init(feature:)),
        limit: limit
      )
    }

    public init(undoSnapshots: [Snapshot], redoSnapshots: [Snapshot], limit: Int? = 100) {
      Self.requireValidLimit(limit)
      self.undoSnapshots = undoSnapshots
      self.redoSnapshots = redoSnapshots
      self.limit = limit
      trimToLimit()
    }

    public mutating func removeAll() {
      undoSnapshots.removeAll()
      redoSnapshots.removeAll()
    }

    fileprivate func adapted(to source: SourceImage) -> Self {
      Self(
        undoSnapshots: undoSnapshots.map { $0.adapted(to: source) },
        redoSnapshots: redoSnapshots.map { $0.adapted(to: source) },
        limit: limit
      )
    }

    private static func requireValidLimit(_ limit: Int?) {
      precondition(limit.map { $0 >= 0 } ?? true, "A history limit must not be negative.")
    }

    fileprivate mutating func trimToLimit() {
      guard let limit, undoSnapshots.count > limit else { return }
      undoSnapshots.removeFirst(undoSnapshots.count - limit)
    }
  }
}

// MARK: - Rendering

extension EditingDocument {

  /// The full-resolution input to the root feature with the current RAW settings.
  public func makeInputImage() throws -> CIImage {
    try Preprocessor(source: source, development: rawDevelopment).makeImage()
  }

  /// Renders the feature over the full-resolution source image.
  ///
  /// The Core Image work runs off the calling actor. See
  /// `ExportRenderer.render(from:feature:options:)` for the output options.
  @concurrent
  public func render(
    options: ExportRenderer.Options = .init(),
    adjustmentRendering: AdjustmentRendering = .standard
  ) async throws -> RenderedImage {
    try render(options: options, device: .automatic, adjustmentRendering: adjustmentRendering)
  }

  /// The synchronous render core, internal so tests can compare devices and
  /// benchmarks can skip the executor hop.
  func render(
    options: ExportRenderer.Options,
    device: ExportRenderer.Device,
    adjustmentRendering: AdjustmentRendering = .standard
  ) throws -> RenderedImage {
    let startTime = CACurrentMediaTime()
    var options = options
    if rawDevelopment != nil, options.outputColorSpace == nil {
      options.outputColorSpace = Preprocessor.rawColorSpace
    }
    let rendered = try ExportRenderer(adjustmentRendering: adjustmentRendering).render(
      from: makeInputImage(),
      feature: feature,
      options: options,
      device: device
    )
    EngineLog.debug(.renderer, "Rendering has completed - took \((CACurrentMediaTime() - startTime) * 1000)ms")
    return rendered
  }
}
