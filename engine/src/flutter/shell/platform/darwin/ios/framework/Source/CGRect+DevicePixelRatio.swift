// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import CoreGraphics

// The engine lays out platform views in physical pixels, and UIKit uses points. The device pixel
// ratio is the number of physical pixels per point. See
// https://developer.apple.com/documentation/uikit/uiscreen/1617836-scale for information about
// screen scale, which is the device pixel ratio of a screen.

extension CGRect {
  /// Converts this rect from physical pixels to points.
  func inPoints(devicePixelRatio: CGFloat) -> CGRect {
    CGRect(
      origin: CGPoint(x: origin.x / devicePixelRatio, y: origin.y / devicePixelRatio),
      size: size.inPoints(devicePixelRatio: devicePixelRatio))
  }

  /// Converts this rect from points to physical pixels.
  func inPixels(devicePixelRatio: CGFloat) -> CGRect {
    CGRect(
      origin: CGPoint(x: origin.x * devicePixelRatio, y: origin.y * devicePixelRatio),
      size: size.inPixels(devicePixelRatio: devicePixelRatio))
  }
}
