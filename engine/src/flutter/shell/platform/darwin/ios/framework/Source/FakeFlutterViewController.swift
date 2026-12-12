// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIKit

@testable import InternalFlutterSwift

/// A view controller that records the touches that platform views forward to it.
final class FakeFlutterViewController: UIViewController, FlutterViewResponder {
  /// A call to one of the `FlutterViewResponder` touch methods.
  enum TouchCall: Equatable {
    case began(Set<UITouch>)
    case moved(Set<UITouch>)
    case ended(Set<UITouch>)
    case cancelled(Set<UITouch>)
    case forceCancelled(Set<UITouch>)
    case estimatedPropertiesUpdated(Set<UITouch>)
  }

  /// The touch method calls this view controller has received, in order.
  private(set) var touchCalls: [TouchCall] = []

  /// What `platformViewShouldAcceptTouch(atTouchBeganLocation:)` returns.
  var acceptsPlatformViewTouches = true

  /// The locations `platformViewShouldAcceptTouch(atTouchBeganLocation:)` has been asked about, in
  /// order.
  private(set) var touchBeganLocations: [CGPoint] = []

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    touchCalls.append(.began(touches))
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    touchCalls.append(.moved(touches))
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    touchCalls.append(.ended(touches))
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    touchCalls.append(.cancelled(touches))
  }

  override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
    touchCalls.append(.estimatedPropertiesUpdated(touches))
  }

  func forceTouchesCancelled(_ touches: Set<UITouch>) {
    touchCalls.append(.forceCancelled(touches))
  }

  func platformViewShouldAcceptTouch(atTouchBeganLocation location: CGPoint) -> Bool {
    touchBeganLocations.append(location)
    return acceptsPlatformViewTouches
  }
}
