//
//  Mocks.swift
//  Demo
//
//  Created by Muukii on 2021/02/27.
//  Copyright © 2021 muukii. All rights reserved.
//

import UIKit
import BrightroomUI
import BrightroomEngine

enum Mocks {
  
  static func imageHorizontal() -> UIImage {
    UIImage(named: "horizontal-rect")!
  }

  static func imageOrientationLeft() -> UIImage {
    UIImage(named: "orientation_left.HEIC")!
  }

  static func makeSourceImage(image: UIImage) -> SourceImage {
    SourceImage(image: image)
  }

  static func makeSourceImage(contentsOf fileURL: URL) -> SourceImage {
    try! SourceImage(contentsOf: fileURL)
  }
  
}
