// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit
import UIKit.UIGestureRecognizerSubclass

@testable import InternalFlutterSwift

/// Whether the forwarding recognizer resets itself at the end of a touch sequence. Apple fixed the
/// bug that needs it in iOS 26.
private let isForwardingRecognizerResetNeeded: Bool = {
  if #available(iOS 26.0, *) {
    return false
  }
  return true
}()

/// The ways a touch sequence ends.
enum TouchSequenceEnd: CaseIterable {
  case ended
  case cancelled

  /// Ends the touch sequence of `touches` on `recognizer`.
  @MainActor
  func end(
    _ touches: Set<UITouch>, with event: UIEvent, on recognizer: ForwardingGestureRecognizer
  ) {
    switch self {
    case .ended:
      recognizer.touchesEnded(touches, with: event)
    case .cancelled:
      recognizer.touchesCancelled(touches, with: event)
    }
  }

  /// The call that the forwarding recognizer makes to the view controller when the touch sequence
  /// of `touches` ends this way.
  func forwardedCall(_ touches: Set<UITouch>) -> FakeFlutterViewController.TouchCall {
    switch self {
    case .ended:
      .ended(touches)
    case .cancelled:
      .forceCancelled(touches)
    }
  }
}

/// Returns a touch sequence's set of touches.
private func makeTouches() -> Set<UITouch> {
  [UITouch()]
}

/// Waits for the blocks already dispatched to the main queue to run.
@MainActor
private func waitForMainQueue() async {
  await withCheckedContinuation { continuation in
    DispatchQueue.main.async {
      continuation.resume()
    }
  }
}

/// Tests that `ForwardingGestureRecognizer` forwards each touch sequence to one view controller.
@MainActor
struct ForwardingGestureRecognizerTests {

  /// Verifies that a touch sequence that starts before the view controller is removed still goes
  /// to it until it ends, and that the next touch sequence isn't forwarded.
  @Test(arguments: TouchSequenceEnd.allCases)
  func touchSequenceFinishesAfterTheViewControllerIsRemoved(end: TouchSequenceEnd) {
    let viewController = FakeFlutterViewController()
    var currentViewController: FakeFlutterViewController? = viewController
    let recognizer = ForwardingGestureRecognizer(flutterViewControllerProvider: {
      currentViewController
    })
    let event = UIEvent()
    let touches = makeTouches()
    let nextTouches = makeTouches()

    recognizer.touchesBegan(touches, with: event)
    currentViewController = nil
    recognizer.touchesMoved(touches, with: event)
    end.end(touches, with: event, on: recognizer)
    recognizer.touchesBegan(nextTouches, with: event)
    recognizer.touchesEnded(nextTouches, with: event)

    #expect(
      viewController.touchCalls == [.began(touches), .moved(touches), end.forwardedCall(touches)])
  }

  /// Verifies that a touch sequence that starts before the view controller changes goes to the
  /// old view controller until it ends, and that the next touch sequence goes to the new one.
  @Test func nextTouchSequenceGoesToANewViewController() {
    let oldViewController = FakeFlutterViewController()
    let newViewController = FakeFlutterViewController()
    var currentViewController = oldViewController
    let recognizer = ForwardingGestureRecognizer(flutterViewControllerProvider: {
      currentViewController
    })
    let event = UIEvent()
    let firstTouches = makeTouches()
    let secondTouches = makeTouches()
    let nextTouches = makeTouches()

    recognizer.touchesBegan(firstTouches, with: event)
    currentViewController = newViewController
    recognizer.touchesBegan(secondTouches, with: event)
    recognizer.touchesMoved(secondTouches, with: event)
    recognizer.touchesEnded(firstTouches, with: event)
    recognizer.touchesEnded(secondTouches, with: event)
    recognizer.touchesBegan(nextTouches, with: event)
    recognizer.touchesMoved(nextTouches, with: event)
    recognizer.touchesEnded(nextTouches, with: event)

    #expect(
      oldViewController.touchCalls == [
        .began(firstTouches), .began(secondTouches), .moved(secondTouches), .ended(firstTouches),
        .ended(secondTouches),
      ])
    #expect(
      newViewController.touchCalls == [
        .began(nextTouches), .moved(nextTouches), .ended(nextTouches),
      ])
  }

  /// Verifies that cancelled touches are forwarded as cancelled, whatever their phase.
  @Test func touchesCancelledForcesTheTouchesToBeCancelled() {
    let viewController = FakeFlutterViewController()
    let recognizer = ForwardingGestureRecognizer(flutterViewControllerProvider: { viewController })
    let event = UIEvent()
    let touches = makeTouches()

    recognizer.touchesBegan(touches, with: event)
    recognizer.touchesCancelled(touches, with: event)

    #expect(viewController.touchCalls == [.began(touches), .forceCancelled(touches)])
  }

  /// Verifies a workaround for a UIKit bug where the forwarding recognizer gets stuck in the
  /// failed state. See: https://github.com/flutter/flutter/issues/136244
  @Test(
    .enabled(if: isForwardingRecognizerResetNeeded, "Apple fixed the bug in iOS 26."),
    arguments: TouchSequenceEnd.allCases)
  func endingATouchSequenceResetsTheRecognizer(end: TouchSequenceEnd) async throws {
    let viewController = FakeFlutterViewController()
    let view = TouchInterceptingView(
      embeddedView: UIView(), flutterViewControllerProvider: { viewController },
      gestureRecognizersBlockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyEager)
    let recognizer = try #require(
      view.gestureRecognizers?.compactMap { $0 as? ForwardingGestureRecognizer }.first)
    let event = UIEvent()
    let touches = makeTouches()
    try #require(recognizer.state == .possible)

    recognizer.touchesBegan(touches, with: event)
    end.end(touches, with: event, on: recognizer)
    #expect(recognizer.state == .failed)
    await waitForMainQueue()

    // The reset replaces the recognizer with one that forwards the next touch sequence.
    let newRecognizer = try #require(
      view.gestureRecognizers?.compactMap { $0 as? ForwardingGestureRecognizer }.first)
    #expect(newRecognizer !== recognizer)
    #expect(newRecognizer.state == .possible)
    let nextTouches = makeTouches()
    newRecognizer.touchesBegan(nextTouches, with: event)
    #expect(viewController.touchCalls.last == .began(nextTouches))
  }
}
