//
// Copyright (c) 2021 Hiroshi Kimura(Muukii) <muukii.app@gmail.com>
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

import CoreGraphics

import BrightroomParametric

extension CGContext {

  @discardableResult
  consuming func perform(_ drawing: (borrowing CGContext) -> Void) -> CGContext {
    drawing(self)
    return self
  }

  static func makeContext(for image: CGImage, size: CGSize? = nil) throws -> CGContext {
    let pixelDimensions = size.map { PixelDimensions($0) } ?? .init(width: image.width, height: image.height)

    return try makeContext(for: image, pixelDimensions: pixelDimensions)
  }

  private static func makeContext(for image: CGImage, pixelDimensions: PixelDimensions) throws -> CGContext {

    var bitmapInfo = image.bitmapInfo

    /**
     Modifies alpha info in order to solve following issues:

     [For creating CGContext]
     - A screenshot image taken on iPhone might be DisplayP3 16bpc. This is not supported in CoreGraphics.
     https://stackoverflow.com/a/42684334/2753383

     [For MTLTexture]
     - An image loaded from ImageIO seems to contains something different bitmap-info compared with UIImage(named:)
     That causes creating broken MTLTexture, technically texture contains alpha and wrong color format.
     I don't know why it happens.
     */
    bitmapInfo.remove(.alphaInfoMask)
    bitmapInfo.formUnion(.init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
    /**
     The image from PHImageManager uses `.byteOrder32Little`.
     This is not compatible with MTLTexture.
     */
    bitmapInfo.remove(.byteOrder32Little)

    /**

     Ref: https://github.com/guoyingtao/Mantis/issues/12
     */
    let outputColorSpace: CGColorSpace

    if let colorSpace = image.colorSpace, colorSpace.supportsOutput {
      outputColorSpace = colorSpace
    } else {
      EngineLog.error(.default, "CGImage's color-space does not support output. \(image.colorSpace as Any)")
      outputColorSpace = CGColorSpaceCreateDeviceRGB()
    }

    let width = pixelDimensions.width
    let height = pixelDimensions.height

    if let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: image.bitsPerComponent,
      bytesPerRow: 0,
      space: outputColorSpace,
      bitmapInfo: bitmapInfo.rawValue
    ) {
      return context
    }
    return
      try CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 8 * 4 * image.width,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      ).unwrap()
  }
}

extension CGImage {

  var size: CGSize {
    return .init(width: width, height: height)
  }
}
