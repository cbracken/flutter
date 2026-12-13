// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit
import WebKit

@testable import InternalFlutterSwift

/// Whether `blockGesture()` removes and re-adds the delaying recognizer for web views. It does from
/// iOS 18.2, until iOS 26, which has a different workaround.
private let isDelayingRecognizerReAddedForWebViews: Bool = {
  if #available(iOS 26.0, *) {
    return false
  } else if #available(iOS 18.2, *) {
    return true
  }
  return false
}()

/// Whether `blockGesture()` resets the touch events recognizers of web views. It does on iOS 26,
/// until WebKit fixed the bug in iOS 26.4.
private let isWebViewTouchEventsRecognizerResetNeeded: Bool = {
  if #available(iOS 26.4, *) {
    return false
  } else if #available(iOS 26.0, *) {
    return true
  }
  return false
}()

/// A gesture recognizer that records changes to `isEnabled`.
@objc(FakeGestureRecognizer)
private class FakeGestureRecognizer: UIGestureRecognizer {
  /// The values `isEnabled` has been set to, in order.
  var isEnabledChanges: [Bool] = []

  override var isEnabled: Bool {
    didSet {
      isEnabledChanges.append(isEnabled)
    }
  }
}

/// A gesture recognizer whose class name has the suffix of WebKit's touch events recognizer, and
/// that records changes to `isEnabled`.
@objc(FakeTouchEventsGestureRecognizer)
private final class FakeTouchEventsGestureRecognizer: FakeGestureRecognizer {}

/// Builds a view hierarchy where each view has a gesture recognizer that records changes to
/// `isEnabled`.
@MainActor
private struct RecognizerHierarchy {
  /// The recognizers whose class name doesn't have the touch events recognizer suffix.
  private(set) var otherRecognizers: [FakeGestureRecognizer] = []

  /// The recognizers whose class name has the touch events recognizer suffix.
  private(set) var touchEventsRecognizers: [FakeTouchEventsGestureRecognizer] = []

  /// Adds a recognizer to `view`, and a touch events recognizer if `hasTouchEventsRecognizer`, then
  /// adds `view` to `parent`. Returns `view`.
  @discardableResult
  mutating func add(
    _ view: UIView = UIView(), to parent: UIView? = nil, hasTouchEventsRecognizer: Bool = false
  ) -> UIView {
    let recognizer = FakeGestureRecognizer()
    view.addGestureRecognizer(recognizer)
    otherRecognizers.append(recognizer)
    if hasTouchEventsRecognizer {
      let touchEventsRecognizer = FakeTouchEventsGestureRecognizer()
      view.addGestureRecognizer(touchEventsRecognizer)
      touchEventsRecognizers.append(touchEventsRecognizer)
    }
    parent?.addSubview(view)
    return view
  }
}

/// Returns a web view without its own subviews or gesture recognizers.
@MainActor
private func makeEmptyWebView() -> WKWebView {
  let webView = WKWebView()
  webView.gestureRecognizers = nil
  for subview in webView.subviews {
    subview.removeFromSuperview()
  }
  return webView
}

/// The ways that plugins provide a web view as a platform view.
enum WebViewEmbedding: CaseIterable {
  /// The web view itself, as in the first-party web view plugin.
  case webView
  /// A view that wraps the web view.
  case wrapper
  /// A view that wraps a view that wraps the web view.
  case nestedWrapper

  /// Returns a platform view that embeds a web view this way.
  @MainActor
  func makeView() -> UIView {
    switch self {
    case .webView:
      return WKWebView()
    case .wrapper:
      let wrapper = UIView()
      wrapper.addSubview(WKWebView())
      return wrapper
    case .nestedWrapper:
      let wrapper = UIView()
      let child = UIView()
      wrapper.addSubview(child)
      child.addSubview(WKWebView())
      return wrapper
    }
  }
}

/// Tests `TouchInterceptingView`'s gesture handling, and its workarounds for UIKit and WebKit
/// bugs.
@MainActor
struct TouchInterceptingViewTests {
  private func makeTouchInterceptingView(
    embeddedView: UIView = UIView(),
    flutterViewController: FakeFlutterViewController? = nil,
    blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicy =
      FlutterPlatformViewGestureRecognizersBlockingPolicyEager,
    resetsWebViewGestureRecognizers: Bool = true
  ) -> TouchInterceptingView {
    TouchInterceptingView(
      embeddedView: embeddedView, flutterViewControllerProvider: { flutterViewController },
      gestureRecognizersBlockingPolicy: blockingPolicy,
      resetsWebViewGestureRecognizers: resetsWebViewGestureRecognizers)
  }

  /// Verifies that the view's accessibility container is `flutterAccessibilityContainer`.
  @Test func accessibilityContainerIsFlutterAccessibilityContainer() {
    let view = makeTouchInterceptingView()
    let container = NSObject()

    view.flutterAccessibilityContainer = container

    #expect((view.accessibilityContainer() as AnyObject?) === container)
  }

  /// Verifies that `hitTest(_:with:)` asks for the view controller on every call rather than
  /// keeping the first one, and passes the touch behind the platform view while there's none.
  @Test func hitTestAsksForTheViewControllerOnEveryCall() {
    var providerCallCount = 0
    let view = TouchInterceptingView(
      embeddedView: UIView(),
      flutterViewControllerProvider: {
        providerCallCount += 1
        return nil
      },
      gestureRecognizersBlockingPolicy:
        FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

    #expect(view.hitTest(CGPoint(x: 1, y: 1), with: UIEvent()) == nil)
    #expect(view.hitTest(CGPoint(x: 1, y: 1), with: UIEvent()) == nil)
    #expect(providerCallCount == 2)
  }

  /// Verifies that the eager policy delays touches from reaching the embedded view.
  @Test func eagerPolicyAddsTheDelayingAndForwardingRecognizers() {
    let view = makeTouchInterceptingView(
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyEager)

    let recognizers = view.gestureRecognizers ?? []
    #expect(recognizers.count == 2)
    #expect(recognizers.first is DelayingGestureRecognizer)
    #expect(recognizers.last is ForwardingGestureRecognizer)
  }

  /// Verifies that the do not block gesture policy doesn't delay touches from reaching the
  /// embedded view.
  @Test func doNotBlockGesturePolicyAddsOnlyTheForwardingRecognizer() {
    let view = makeTouchInterceptingView(
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)

    let recognizers = view.gestureRecognizers ?? []
    #expect(recognizers.count == 1)
    #expect(recognizers.first is ForwardingGestureRecognizer)
  }

  /// Verifies that a touch the framework accepts goes to the embedded view.
  @Test func hitTestReturnsTheEmbeddedViewWhenTheFrameworkAcceptsTheTouch() {
    let flutterViewController = FakeFlutterViewController()
    flutterViewController.acceptsPlatformViewTouches = true
    let embeddedView = UIView()
    let view = makeTouchInterceptingView(
      embeddedView: embeddedView, flutterViewController: flutterViewController,
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

    #expect(view.hitTest(CGPoint(x: 1, y: 1), with: UIEvent()) === embeddedView)
  }

  /// Verifies that the framework is asked about a touch at its location in the Flutter view.
  @Test func hitTestAsksAboutTheTouchInFlutterViewCoordinates() {
    let flutterViewController = FakeFlutterViewController()
    let view = makeTouchInterceptingView(
      flutterViewController: flutterViewController,
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    view.frame = CGRect(x: 10, y: 20, width: 100, height: 100)
    flutterViewController.view.addSubview(view)

    _ = view.hitTest(CGPoint(x: 1, y: 1), with: UIEvent())

    #expect(flutterViewController.touchBeganLocations == [CGPoint(x: 11, y: 21)])
  }

  /// Verifies that a touch the framework rejects goes to whatever is behind the platform view, as
  /// if the platform view weren't there.
  @Test func hitTestPassesTheTouchBehindWhenTheFrameworkRejectsTheTouch() {
    let flutterViewController = FakeFlutterViewController()
    flutterViewController.acceptsPlatformViewTouches = false
    let view = makeTouchInterceptingView(
      flutterViewController: flutterViewController,
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    let viewBehindPlatformView = UIView(frame: flutterView.bounds)
    flutterView.addSubview(viewBehindPlatformView)
    view.frame = flutterView.bounds
    flutterView.addSubview(view)
    let point = CGPoint(x: 1, y: 1)

    #expect(flutterView.hitTest(point, with: UIEvent()) === viewBehindPlatformView)

    viewBehindPlatformView.removeFromSuperview()
    #expect(flutterView.hitTest(point, with: UIEvent()) === flutterView)
  }

  /// Verifies that resetting the forwarding recognizer replaces it on the view and in the delaying
  /// recognizer, so that the delaying recognizer never requires the new one to fail.
  @Test func forceResetReplacesTheForwardingRecognizer() throws {
    let view = makeTouchInterceptingView()
    let delayingRecognizer = try #require(
      view.gestureRecognizers?.compactMap { $0 as? DelayingGestureRecognizer }.first)
    let oldForwardingRecognizer = try #require(
      view.gestureRecognizers?.compactMap { $0 as? ForwardingGestureRecognizer }.first)

    view.forceResetForwardingGestureRecognizerState()

    let forwardingRecognizers =
      view.gestureRecognizers?.compactMap { $0 as? ForwardingGestureRecognizer } ?? []
    #expect(forwardingRecognizers.count == 1)
    let newForwardingRecognizer = try #require(forwardingRecognizers.first)
    #expect(newForwardingRecognizer !== oldForwardingRecognizer)
    #expect(delayingRecognizer.forwardingRecognizer === newForwardingRecognizer)
  }

  /// Verifies a workaround for web view links that aren't tappable on iOS 18.2. See:
  /// https://github.com/flutter/flutter/issues/158961
  @Test(arguments: WebViewEmbedding.allCases)
  func blockGestureUnderEagerPolicyReAddsTheDelayingRecognizerForWebViews(
    embedding: WebViewEmbedding
  ) throws {
    let view = makeTouchInterceptingView(embeddedView: embedding.makeView())
    let recognizers = view.gestureRecognizers ?? []
    try #require(recognizers.count == 2)
    let delayingRecognizer = try #require(recognizers.first as? DelayingGestureRecognizer)
    let forwardingRecognizer = try #require(recognizers.last as? ForwardingGestureRecognizer)

    view.blockGesture()

    // Removing and adding back the delaying recognizer moves it to the end.
    let expectedRecognizers: [UIGestureRecognizer] =
      isDelayingRecognizerReAddedForWebViews
      ? [forwardingRecognizer, delayingRecognizer] : [delayingRecognizer, forwardingRecognizer]
    #expect(view.gestureRecognizers == expectedRecognizers)
  }

  /// Verifies that the iOS 18.2 web view workaround doesn't apply to other views.
  @Test func blockGestureUnderEagerPolicyDoesNotReAddTheDelayingRecognizerForNonWebViews() throws {
    let view = makeTouchInterceptingView(embeddedView: UIView())
    let recognizers = view.gestureRecognizers ?? []
    try #require(recognizers.count == 2)

    view.blockGesture()

    #expect(view.gestureRecognizers == recognizers)
  }

  /// Verifies that the iOS 26 web view workaround resets the touch events recognizer of a web view
  /// that is the platform view.
  ///
  /// The hierarchy, where [*] marks the views with a touch events recognizer:
  ///
  ///     Root (web view) [*]
  ///       ├── Child 1
  ///       └── Child 2
  ///             ├── Child 2.1
  ///             └── Child 2.2 [*]
  @Test(.enabled(if: isWebViewTouchEventsRecognizerResetNeeded, "Only iOS 26.0 to 26.3 need it."))
  func blockGestureUnderEagerPolicyResetsTouchEventsRecognizersForASimpleWebView() {
    var hierarchy = RecognizerHierarchy()
    let root = hierarchy.add(makeEmptyWebView(), hasTouchEventsRecognizer: true)
    hierarchy.add(to: root)
    let child2 = hierarchy.add(to: root)
    hierarchy.add(to: child2)
    hierarchy.add(to: child2, hasTouchEventsRecognizer: true)
    let view = makeTouchInterceptingView(embeddedView: root)

    view.blockGesture()

    for recognizer in hierarchy.otherRecognizers {
      #expect(recognizer.isEnabledChanges.isEmpty)
    }
    for recognizer in hierarchy.touchEventsRecognizers {
      #expect(recognizer.isEnabledChanges == [false, true])
    }
  }

  /// Verifies that the iOS 26 web view workaround resets the touch events recognizers of web views
  /// in different branches of the platform view.
  ///
  /// The hierarchy, where [*] marks the views with a touch events recognizer:
  ///
  ///     Root (platform view)
  ///       ├── Child 1
  ///       ├── Child 2 (web view)
  ///       |     ├── Child 2.1
  ///       |     └── Child 2.2 [*]
  ///       └── Child 3
  ///             └── Child 3.1 (web view)
  ///                   ├── Child 3.1.1
  ///                   └── Child 3.1.2 [*]
  @Test(.enabled(if: isWebViewTouchEventsRecognizerResetNeeded, "Only iOS 26.0 to 26.3 need it."))
  func blockGestureUnderEagerPolicyResetsTouchEventsRecognizersForWebViewsInDifferentBranches() {
    var hierarchy = RecognizerHierarchy()
    let root = hierarchy.add()
    hierarchy.add(to: root)
    let child2 = hierarchy.add(makeEmptyWebView(), to: root)
    hierarchy.add(to: child2)
    hierarchy.add(to: child2, hasTouchEventsRecognizer: true)
    let child3 = hierarchy.add(to: root)
    let child3_1 = hierarchy.add(makeEmptyWebView(), to: child3)
    hierarchy.add(to: child3_1)
    hierarchy.add(to: child3_1, hasTouchEventsRecognizer: true)
    let view = makeTouchInterceptingView(embeddedView: root)

    view.blockGesture()

    for recognizer in hierarchy.otherRecognizers {
      #expect(recognizer.isEnabledChanges.isEmpty)
    }
    for recognizer in hierarchy.touchEventsRecognizers {
      #expect(recognizer.isEnabledChanges == [false, true])
    }
  }

  /// Verifies that the iOS 26 web view workaround resets each touch events recognizer in nested
  /// web views once.
  ///
  /// The hierarchy, where [*] marks the views with a touch events recognizer:
  ///
  ///     Root (web view)
  ///       ├── Child 1
  ///       ├── Child 2
  ///       |     ├── Child 2.1
  ///       |     └── Child 2.2 [*]
  ///       └── Child 3
  ///             └── Child 3.1 (web view)
  ///                   ├── Child 3.1.1
  ///                   └── Child 3.1.2
  ///                         ├── Child 3.1.2.1
  ///                         └── Child 3.1.2.2 [*]
  @Test(.enabled(if: isWebViewTouchEventsRecognizerResetNeeded, "Only iOS 26.0 to 26.3 need it."))
  func blockGestureUnderEagerPolicyResetsTouchEventsRecognizersForNestedWebViews() {
    var hierarchy = RecognizerHierarchy()
    let root = hierarchy.add(makeEmptyWebView())
    hierarchy.add(to: root)
    let child2 = hierarchy.add(to: root)
    hierarchy.add(to: child2)
    hierarchy.add(to: child2, hasTouchEventsRecognizer: true)
    let child3 = hierarchy.add(to: root)
    let child3_1 = hierarchy.add(makeEmptyWebView(), to: child3)
    hierarchy.add(to: child3_1)
    let child3_1_2 = hierarchy.add(to: child3_1)
    hierarchy.add(to: child3_1_2)
    hierarchy.add(to: child3_1_2, hasTouchEventsRecognizer: true)
    let view = makeTouchInterceptingView(embeddedView: root)

    view.blockGesture()

    for recognizer in hierarchy.otherRecognizers {
      #expect(recognizer.isEnabledChanges.isEmpty)
    }
    for recognizer in hierarchy.touchEventsRecognizers {
      #expect(recognizer.isEnabledChanges == [false, true])
    }
  }

  /// Verifies that the iOS 26 web view workaround can be turned off, as the
  /// `FLTDisableWebViewGestureReset` Info.plist key does.
  @Test(.enabled(if: isWebViewTouchEventsRecognizerResetNeeded, "Only iOS 26.0 to 26.3 need it."))
  func blockGestureDoesNotResetTouchEventsRecognizersWhenTheWorkaroundIsOff() {
    var hierarchy = RecognizerHierarchy()
    let root = hierarchy.add(makeEmptyWebView(), hasTouchEventsRecognizer: true)
    hierarchy.add(to: root, hasTouchEventsRecognizer: true)
    let view = makeTouchInterceptingView(
      embeddedView: root, resetsWebViewGestureRecognizers: false)

    view.blockGesture()

    for recognizer in hierarchy.touchEventsRecognizers {
      #expect(recognizer.isEnabledChanges.isEmpty)
    }
  }

  /// Verifies that a web view is found however deeply it's nested, as in the AdMob banner, which
  /// has a web view at depth 7.
  @Test func containsWebViewFindsANestedWebView() {
    let view = makeTouchInterceptingView()
    let root = UIView()
    var parent = root
    for _ in 0..<6 {
      let child = UIView()
      parent.addSubview(child)
      parent = child
    }
    parent.addSubview(WKWebView())

    #expect(view.containsWebView(root))
  }

  /// Verifies that a hierarchy without a web view isn't reported as containing one.
  @Test func containsWebViewIgnoresHierarchiesWithoutAWebView() {
    let view = makeTouchInterceptingView()
    let root = UIView()
    root.addSubview(UIView())

    #expect(!view.containsWebView(root))
  }

  /// Verifies that the enabled touch events recognizers inside a web view are disabled and
  /// re-enabled, and that disabled ones and ones outside a web view are left alone.
  @Test func searchAndFixWebViewResetsEnabledTouchEventsRecognizersInWebViews() {
    let view = makeTouchInterceptingView()
    let root = UIView()
    let container = UIView()
    let webView = WKWebView()
    let webViewSubview = UIView()
    root.addSubview(container)
    container.addSubview(webView)
    webView.addSubview(webViewSubview)

    let enabledRecognizer = FakeTouchEventsGestureRecognizer()
    webViewSubview.addGestureRecognizer(enabledRecognizer)
    let disabledRecognizer = FakeTouchEventsGestureRecognizer()
    disabledRecognizer.isEnabled = false
    disabledRecognizer.isEnabledChanges = []
    webViewSubview.addGestureRecognizer(disabledRecognizer)
    let recognizerOutsideWebView = FakeTouchEventsGestureRecognizer()
    container.addGestureRecognizer(recognizerOutsideWebView)

    view.searchAndFixWebView(root)

    #expect(enabledRecognizer.isEnabledChanges == [false, true])
    #expect(disabledRecognizer.isEnabledChanges.isEmpty)
    #expect(recognizerOutsideWebView.isEnabledChanges.isEmpty)
  }
}
