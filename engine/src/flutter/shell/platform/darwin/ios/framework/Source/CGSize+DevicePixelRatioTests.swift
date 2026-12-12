// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import CoreGraphics
import Testing

@testable import InternalFlutterSwift

struct CGSizeDevicePixelRatioTests {
  @Test func inPointsDividesByTheDevicePixelRatio() {
    #expect(
      CGSize(width: 80, height: 60).inPoints(devicePixelRatio: 2) == CGSize(width: 40, height: 30))
  }

  @Test func inPixelsMultipliesByTheDevicePixelRatio() {
    #expect(
      CGSize(width: 40, height: 30).inPixels(devicePixelRatio: 2) == CGSize(width: 80, height: 60))
  }

  @Test func inPointsUndoesInPixels() {
    let size = CGSize(width: 7, height: 11)

    #expect(size.inPixels(devicePixelRatio: 3).inPoints(devicePixelRatio: 3) == size)
  }
}
