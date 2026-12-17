#if os(iOS)

import Testing

@testable import BrightroomUI

@Suite struct ImageEditorLocalizedStringsTests {

  // MARK: - Default values

  @Test func defaultToolbarStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.done == "Done")
    #expect(strings.cancel == "Cancel")
    #expect(strings.reset == "Reset")
  }

  @Test func defaultModeStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.cropMode == "Crop")
    #expect(strings.blurMode == "Blur")
    #expect(strings.filtersMode == "Filters")
    #expect(strings.adjustMode == "Adjust")
    #expect(strings.blurMasking == "Blur Masking")
    #expect(strings.adjustmentsMode == "Adjustments")
  }

  @Test func defaultCropStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.rotate == "Rotate")
    #expect(strings.aspectRatioButton == "Aspect Ratio")
    #expect(strings.rotation == "Rotation")
    #expect(strings.originalAspectRatio == "ORIGINAL")
    #expect(strings.freeformAspectRatio == "FREEFORM")
    #expect(strings.squareAspectRatio == "SQUARE")
    #expect(strings.verticalOrientation == "Vertical")
    #expect(strings.horizontalOrientation == "Horizontal")
  }

  @Test func defaultFilterStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.originalFilter == "ORIGINAL")
  }

  @Test func defaultAdjustmentStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.exposure == "Exposure")
    #expect(strings.brightness == "Brightness")
    #expect(strings.contrast == "Contrast")
    #expect(strings.saturation == "Saturation")
    #expect(strings.vibrance == "Vibrance")
    #expect(strings.colorGrading == "Color Grading")
    #expect(strings.warmth == "Warmth")
    #expect(strings.highlights == "Highlights")
    #expect(strings.shadows == "Shadows")
    #expect(strings.blurAdjustment == "Blur")
    #expect(strings.vignette == "Vignette")
    #expect(strings.grain == "Grain")
  }

  @Test func defaultColorGradingStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.tonalRange == "Tonal range")
    #expect(strings.hue == "Hue")
    #expect(strings.gradingSaturation == "Saturation")
    #expect(strings.luminance == "Luminance")
    #expect(strings.blending == "Blending")
    #expect(strings.balance == "Balance")
    #expect(strings.resetRange == "Reset range")
    #expect(strings.resetGrading == "Reset grading")
  }

  @Test func defaultGrainStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.grainAmount == "Amount")
    #expect(strings.grainSize == "Size")
    #expect(strings.grainRoughness == "Roughness")
    #expect(strings.resetGrain == "Reset grain")
  }

  @Test func defaultBlurMaskingStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.brushSize == "Brush Size")
    #expect(strings.clearBlurMask == "Clear Blur Mask")
  }

  @Test func defaultCanvasStrings() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.imageCouldNotBeLoaded == "The image could not be loaded")
  }

  // MARK: - Mode lookup

  @Test func modeTitleLookupCoversAllCases() {
    let strings = ImageEditor.LocalizedStrings()
    for mode in ImageEditor.Mode.allCases {
      let title = strings.title(for: mode)
      #expect(!title.isEmpty, "Mode \(mode) has an empty title")
    }
  }

  @Test func modeTitleLookupReturnsCustomValues() {
    var strings = ImageEditor.LocalizedStrings()
    strings.cropMode = "Zuschneiden"
    strings.blurMode = "Weichzeichnen"
    strings.filtersMode = "Filter"
    strings.adjustMode = "Anpassen"

    #expect(strings.title(for: .crop) == "Zuschneiden")
    #expect(strings.title(for: .localBlur) == "Weichzeichnen")
    #expect(strings.title(for: .filters) == "Filter")
    #expect(strings.title(for: .adjust) == "Anpassen")
  }

  @Test func modeAccessibilityLabelLookupCoversAllCases() {
    let strings = ImageEditor.LocalizedStrings()
    for mode in ImageEditor.Mode.allCases {
      let label = strings.accessibilityLabel(for: mode)
      #expect(!label.isEmpty, "Mode \(mode) has an empty accessibility label")
    }
  }

  @Test func modeAccessibilityLabelDistinguishesBlurAndAdjust() {
    let strings = ImageEditor.LocalizedStrings()
    #expect(strings.accessibilityLabel(for: .localBlur) == "Blur Masking")
    #expect(strings.accessibilityLabel(for: .adjust) == "Adjustments")
    #expect(strings.accessibilityLabel(for: .crop) == strings.cropMode)
    #expect(strings.accessibilityLabel(for: .filters) == strings.filtersMode)
  }

  // MARK: - Adjustment lookup

  @Test func adjustmentTitleLookupCoversAllCases() {
    let strings = ImageEditor.LocalizedStrings()
    for adjustment in ImageEditor.Adjustment.allCases {
      let title = strings.title(for: adjustment)
      #expect(!title.isEmpty, "Adjustment \(adjustment) has an empty title")
    }
  }

  @Test func adjustmentTitleLookupReturnsCustomValues() {
    var strings = ImageEditor.LocalizedStrings()
    strings.exposure = "Belichtung"
    strings.brightness = "Helligkeit"
    strings.blurAdjustment = "Weichzeichnung"

    #expect(strings.title(for: .exposure) == "Belichtung")
    #expect(strings.title(for: .brightness) == "Helligkeit")
    #expect(strings.title(for: .gaussianBlur) == "Weichzeichnung")
  }

  // MARK: - Custom overrides

  @Test func allPropertiesAreMutable() {
    var strings = ImageEditor.LocalizedStrings()
    strings.done = "Fertig"
    strings.cancel = "Abbrechen"
    strings.reset = "Zurücksetzen"
    strings.cropMode = "Zuschneiden"
    strings.blurMode = "Weichzeichnen"
    strings.filtersMode = "Filter"
    strings.adjustMode = "Anpassen"
    strings.blurMasking = "Weichzeichnen-Maske"
    strings.adjustmentsMode = "Anpassungen"
    strings.rotate = "Drehen"
    strings.aspectRatioButton = "Seitenverhältnis"
    strings.rotation = "Drehung"
    strings.originalAspectRatio = "ORIGINAL"
    strings.freeformAspectRatio = "FREIFORM"
    strings.squareAspectRatio = "QUADRAT"
    strings.verticalOrientation = "Hochformat"
    strings.horizontalOrientation = "Querformat"
    strings.originalFilter = "ORIGINAL"
    strings.exposure = "Belichtung"
    strings.brightness = "Helligkeit"
    strings.contrast = "Kontrast"
    strings.saturation = "Sättigung"
    strings.vibrance = "Lebendigkeit"
    strings.colorGrading = "Farbkorrektur"
    strings.warmth = "Wärme"
    strings.highlights = "Lichter"
    strings.shadows = "Schatten"
    strings.blurAdjustment = "Weichzeichnung"
    strings.vignette = "Vignette"
    strings.grain = "Filmkorn"
    strings.tonalRange = "Tonwertbereich"
    strings.hue = "Farbton"
    strings.gradingSaturation = "Sättigung"
    strings.luminance = "Luminanz"
    strings.blending = "Überblendung"
    strings.balance = "Balance"
    strings.resetRange = "Bereich zurücksetzen"
    strings.resetGrading = "Korrektur zurücksetzen"
    strings.grainAmount = "Stärke"
    strings.grainSize = "Größe"
    strings.grainRoughness = "Rauheit"
    strings.resetGrain = "Filmkorn zurücksetzen"
    strings.brushSize = "Pinselgröße"
    strings.clearBlurMask = "Maske löschen"
    strings.imageCouldNotBeLoaded = "Bild konnte nicht geladen werden"

    #expect(strings.done == "Fertig")
    #expect(strings.imageCouldNotBeLoaded == "Bild konnte nicht geladen werden")
  }
}

#endif
