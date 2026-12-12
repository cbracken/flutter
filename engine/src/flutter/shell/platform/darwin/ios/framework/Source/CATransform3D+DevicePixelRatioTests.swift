// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import QuartzCore
import Testing

@testable import InternalFlutterSwift

/// Returns `point` transformed by the affine part of `transform`.
private func apply(_ transform: CATransform3D, to point: CGPoint) -> CGPoint {
  point.applying(CATransform3DGetAffineTransform(transform))
}

struct CATransform3DDevicePixelRatioTests {
  @Test func pixelsToPointsDividesByTheDevicePixelRatio() {
    let transform = CATransform3D.pixelsToPoints(devicePixelRatio: 2)

    #expect(apply(transform, to: CGPoint(x: 20, y: 30)) == CGPoint(x: 10, y: 15))
  }

  @Test func pointsToPixelsMultipliesByTheDevicePixelRatio() {
    let transform = CATransform3D.pointsToPixels(devicePixelRatio: 2)

    #expect(apply(transform, to: CGPoint(x: 10, y: 15)) == CGPoint(x: 20, y: 30))
  }

  @Test func pixelsToPointsUndoesPointsToPixels() {
    let transform = CATransform3DConcat(
      .pointsToPixels(devicePixelRatio: 4), .pixelsToPoints(devicePixelRatio: 4))

    #expect(CATransform3DIsIdentity(transform))
  }
}
