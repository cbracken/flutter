// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import QuartzCore

// The engine lays out platform views in physical pixels, and UIKit uses points. The device pixel
// ratio is the number of physical pixels per point. See
// https://developer.apple.com/documentation/uikit/uiscreen/1617836-scale for information about
// screen scale, which is the device pixel ratio of a screen.

extension CATransform3D {
  /// Returns a scale transform that converts physical pixels to points.
  static func pixelsToPoints(devicePixelRatio: CGFloat) -> CATransform3D {
    CATransform3DMakeScale(1 / devicePixelRatio, 1 / devicePixelRatio, 1)
  }

  /// Returns a scale transform that converts points to physical pixels.
  ///
  /// The layer tree starts the mutations of each platform view with this transform.
  static func pointsToPixels(devicePixelRatio: CGFloat) -> CATransform3D {
    CATransform3DMakeScale(devicePixelRatio, devicePixelRatio, 1)
  }
}
