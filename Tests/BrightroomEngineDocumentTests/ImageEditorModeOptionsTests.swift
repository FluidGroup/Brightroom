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

#if os(iOS)

import Testing
@testable import BrightroomUI

@Suite("ImageEditor Mode Options")
struct ImageEditorModeOptionsTests {

  typealias Mode = ImageEditor.Mode
  typealias Options = ImageEditor.Options

  @Test("Default options offer every mode in upstream order")
  func defaultOptionsOfferEveryModeInUpstreamOrder() {
    let options = Options()
    let resolved = Options.resolvedModes(from: options.modes)
    #expect(resolved == Mode.allCases)
  }

  @Test("Options without filters never offer filters")
  func optionsWithoutFiltersNeverOfferFilters() {
    let modes: [Mode] = [.crop, .localBlur, .adjust]
    let resolved = Options.resolvedModes(from: modes)
    #expect(!resolved.contains(.filters))
    #expect(resolved.first != .filters)
  }

  @Test("Single mode hides the mode switcher")
  func singleModeHidesTheModeSwitcher() {
    let resolved = Options.resolvedModes(from: [.crop])
    #expect(!Options.shouldShowModeToolbar(resolvedModes: resolved))
  }

  @Test("Multiple modes show the mode switcher")
  func multipleModesShowTheModeSwitcher() {
    let resolved = Options.resolvedModes(from: [.crop, .adjust])
    #expect(Options.shouldShowModeToolbar(resolvedModes: resolved))
  }

  @Test("Empty list falls back to all modes")
  func emptyListFallsBackToAllModes() {
    let resolved = Options.resolvedModes(from: [])
    #expect(resolved == Mode.allCases)
  }

  @Test("Duplicates are removed, order preserved")
  func duplicatesRemovedOrderPreserved() {
    let resolved = Options.resolvedModes(from: [.adjust, .crop, .adjust, .crop])
    #expect(resolved == [.adjust, .crop])
  }

  @Test("Custom order is preserved")
  func customOrderIsPreserved() {
    let modes: [Mode] = [.adjust, .filters, .crop]
    let resolved = Options.resolvedModes(from: modes)
    #expect(resolved == [.adjust, .filters, .crop])
  }

  @Test("Initial mode is first resolved mode")
  func initialModeIsFirstResolved() {
    let modes: [Mode] = [.adjust, .localBlur]
    let resolved = Options.resolvedModes(from: modes)
    #expect(resolved.first == .adjust)
  }
}

#endif
