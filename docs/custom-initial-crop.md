# Custom initial crops

Use `InitialCrop` to choose a new document's starting composition. Your app
decides what to frame. Brightroom prepares an oriented preview, aligns the
returned selection to pixels, and grows small crops to the editor's minimum
size where the image allows. The result is the initial committed edit, so
Undo does not take the user back to the full image.

For a centered crop without analysis, use `.aspectRatio(.square)`. Use
`.fullImage` to keep the entire image. To keep a ratio locked during editing,
set `ImageEditor.Options.aspectRatioPolicy` separately.

## Frame the first face automatically

The [SwiftUIDemo Vision example](../Dev/Sources/SwiftUIDemo/FaceFraming.swift)
defines `FaceFraming` in the app. Copy that file into your app to run the
examples below. It performs the synchronous Vision request on a dedicated
queue and returns normalized rectangles. The demo picks the first result,
adds padding on each side, clips the padded rectangle to the image, and fits
the requested ratio inside it. If detection fails or finds no face, it
centers the crop.

```swift
import BrightroomEngine
import BrightroomParametric
import BrightroomUI

func automaticPortrait(source: SourceImage) async -> ImageEditorDocument {
  let ratio = AspectRatio(width: 4, height: 5)
  let policy = InitialCrop(framingAspectRatio: ratio) { input in
    let boxes = await FaceFraming.detectFaces(in: input.image)
    return FaceFraming.crop(for: boxes.first, in: input.imageSize, aspectRatio: ratio)
  }
  return await ImageEditorDocument(source: source, initialCrop: policy)
}
```

The closure runs once off the main actor. Its `input.image` is a downsampled
preview scaled to the oriented source's pixel dimensions with a zero origin.
Return a continuous crop in `input.imageSize` coordinates. Vision and
`CropFeature.rect` both use a bottom-left origin, so there is no vertical
flip. A picker drawn in top-left view coordinates needs a separate display
conversion.

Fit the selection to the desired output ratio before returning it. Passing
`framingAspectRatio` preserves that ratio during rounding and minimum-size
adjustment. For example, a 4:5 framing of a 1001 × 667 photo becomes
532 × 665 pixels. Ratios whose reduced terms are both at most 32 get exact
whole-pixel multiples when they fit. Omit the ratio to use the crop's own
proportions.

## Let the user choose a face

For a group photo, keep the choice in the app. Detect once, display the
rectangles over the same oriented preview, and retain the normalized box
for each candidate. Create the document only after the user chooses a
person. Passing `nil` below starts with a centered crop.

```swift
import BrightroomEngine
import BrightroomParametric
import BrightroomUI
import CoreGraphics

@concurrent
func faceCandidates(for source: SourceImage) async -> [CGRect] {
  await FaceFraming.detectFaces(in: source.makeCIImage(maxPixelSize: 1600))
}

func portrait(source: SourceImage, selectedFace: CGRect?) async -> ImageEditorDocument {
  let ratio = AspectRatio(width: 4, height: 5)
  let policy = InitialCrop(framingAspectRatio: ratio) { input in
    FaceFraming.crop(for: selectedFace, in: input.imageSize, aspectRatio: ratio)
  }
  return await ImageEditorDocument(source: source, initialCrop: policy)
}
```

The [host example](../Dev/Sources/SwiftUIDemo/DocumentHostUsageExample.swift)
compiles both steps. If the user is editing an existing document, change
its crop through the current edit session instead of creating a new document
and losing the other edits.

## Migrate from built-in face detection

`InitialCrop.faceDetection(paddingBias:aspectRatio:)` remains available
but deprecated in 6.x. Removal is planned for the next major release.
For the previous square framing, replace `.faceDetection(aspectRatio: .square)`
with `FaceFraming.automatic(aspectRatio: .square)` from the demo. The example
uses the previous padding of 1.3 times the face dimensions on each side.
Customize that margin and the choice of face in your app. If you previously
omitted the aspect ratio, fit the padded rectangle to `AspectRatio(input.imageSize)`
and use `InitialCrop { input in ... }` without an explicit framing ratio.
