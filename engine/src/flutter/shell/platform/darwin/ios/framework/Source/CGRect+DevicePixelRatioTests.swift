// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import CoreGraphics
import Testing

@testable import InternalFlutterSwift

struct CGRectDevicePixelRatioTests {
  @Test func inPointsDividesTheOriginAndSizeByTheDevicePixelRatio() {
    let rect = CGRect(x: 20, y: 30, width: 80, height: 60)

    #expect(rect.inPoints(devicePixelRatio: 2) == CGRect(x: 10, y: 15, width: 40, height: 30))
  }

  @Test func inPixelsMultipliesTheOriginAndSizeByTheDevicePixelRatio() {
    let rect = CGRect(x: 10, y: 15, width: 40, height: 30)

    #expect(rect.inPixels(devicePixelRatio: 2) == CGRect(x: 20, y: 30, width: 80, height: 60))
  }

  @Test func inPointsUndoesInPixels() {
    let rect = CGRect(x: 1, y: 2, width: 7, height: 11)

    #expect(rect.inPixels(devicePixelRatio: 3).inPoints(devicePixelRatio: 3) == rect)
  }
}
