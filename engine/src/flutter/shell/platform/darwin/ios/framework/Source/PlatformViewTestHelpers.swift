// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import QuartzCore

@testable import InternalFlutterSwift

extension FlutterPlatformViewCornerRadii {
  /// Returns corner radii that are `radius` wide and high at every corner.
  static func uniform(_ radius: CGFloat) -> FlutterPlatformViewCornerRadii {
    let size = CGSize(width: radius, height: radius)
    return FlutterPlatformViewCornerRadii(
      topLeft: size, topRight: size, bottomRight: size, bottomLeft: size)
  }
}

extension PlatformViewMutation {
  /// Returns the scale by `devicePixelRatio` that the layer tree pushes first for every platform
  /// view.
  static func screenScale(devicePixelRatio: CGFloat) -> PlatformViewMutation {
    .transform(.pointsToPixels(devicePixelRatio: devicePixelRatio))
  }
}
