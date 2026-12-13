// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit
import UIKit.UIGestureRecognizerSubclass

@testable import InternalFlutterSwift

/// The view type that `makeController(view:)` registers a factory for.
private let fakeViewType = "fake"

/// A platform view whose `view` is the view it was created with.
private final class FakePlatformView: NSObject, FlutterPlatformView {
  private let embeddedView: UIView

  init(view: UIView) {
    embeddedView = view
  }

  func view() -> UIView {
    embeddedView
  }
}

/// A factory that creates platform views whose `view` is the view it was created with.
private final class FakePlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  private let view: UIView

  init(view: UIView) {
    self.view = view
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    FakePlatformView(view: view)
  }
}

/// A factory that decodes creation params with the standard message codec, and records them.
private final class FakeCodecPlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  /// The arguments that the factory last created a platform view with.
  private(set) var lastCreationArguments: Any?

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    lastCreationArguments = args
    return FakePlatformView(view: UIView())
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// Returns a controller with `factory` registered for `fakeViewType` with `blockingPolicy`.
@MainActor
private func makeController(
  factory: FlutterPlatformViewFactory,
  blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicy =
    FlutterPlatformViewGestureRecognizersBlockingPolicyEager
) -> PlatformViewsController {
  let controller = PlatformViewsController()
  controller.register(
    factory, withId: fakeViewType, gestureRecognizersBlockingPolicy: blockingPolicy)
  return controller
}

/// Returns a controller with a factory registered for `fakeViewType` that creates platform views
/// whose `view` is `view`, or a new view if `view` is nil.
@MainActor
private func makeController(view: UIView? = nil) -> PlatformViewsController {
  makeController(factory: FakePlatformViewFactory(view: view ?? UIView()))
}

/// Sends the `flutter/platform_views` method call `method` to `controller`, and returns the result.
///
/// Records an issue at `sourceLocation` if `controller` doesn't call the result callback.
@MainActor
private func send(
  _ method: String, _ arguments: Any?, to controller: PlatformViewsController,
  sourceLocation: SourceLocation = #_sourceLocation
) -> Any? {
  var result: Any?
  var resultCalled = false
  controller.handle(FlutterMethodCall(methodName: method, arguments: arguments)) {
    result = $0
    resultCalled = true
  }
  #expect(
    resultCalled, "The controller didn't call the result callback.",
    sourceLocation: sourceLocation)
  return result
}

/// Returns the arguments of a `create` method call.
private func createArguments(
  id: Int, viewType: String = fakeViewType, gestureBlockingPolicy: String = "eager"
) -> [String: Any] {
  ["id": id, "viewType": viewType, "gestureBlockingPolicy": gestureBlockingPolicy]
}

/// A `viewType` argument of a create call that isn't a string.
enum InvalidViewTypeArgument: CaseIterable {
  /// The argument is omitted.
  case omitted
  /// The argument is an explicit Dart null.
  case null
  /// The argument is a number.
  case number

  /// Returns the arguments of a create call for `id` with this view type.
  func createArguments(id: Int) -> [String: Any] {
    var arguments: [String: Any] = ["id": id, "gestureBlockingPolicy": "eager"]
    switch self {
    case .omitted:
      break
    case .null:
      arguments["viewType"] = NSNull()
    case .number:
      arguments["viewType"] = 7
    }
    return arguments
  }
}

/// Tests the `flutter/platform_views` method call handling of `PlatformViewsController`.
@MainActor
struct PlatformViewsControllerTests {

  /// Verifies that a create call whose view type isn't a string reports an error rather than
  /// crashing. An omitted argument and an explicit Dart null can't be converted to the view type
  /// the factory lookup needs either.
  @Test(arguments: InvalidViewTypeArgument.allCases)
  func createWithAnInvalidViewTypeReportsAnError(viewType: InvalidViewTypeArgument) {
    let controller = makeController()

    let result = send("create", viewType.createArguments(id: 2), to: controller)

    #expect((result as? FlutterError)?.code == "unknown_view")
  }

  /// Verifies that a create call without a numeric view ID reports an error rather than creating
  /// a platform view with ID 0.
  @Test func createWithAnInvalidIdReportsAnError() {
    let controller = makeController()
    let invalidIds: [Any?] = [nil, NSNull(), "2"]

    for id in invalidIds {
      var arguments = createArguments(id: 0)
      arguments["id"] = id

      let result = send("create", arguments, to: controller)

      #expect((result as? FlutterError)?.code == "unknown_view", "id: \(String(describing: id))")
      #expect(controller.platformView(forId: 0) == nil, "id: \(String(describing: id))")
    }
  }

  @Test func createWithoutAFlutterViewCreatesThePlatformView() {
    let controller = makeController()

    let result = send("create", createArguments(id: 2), to: controller)

    #expect(result == nil)
    #expect(controller.platformView(forId: 2) != nil)
  }

  @Test func createDecodesCreationParams() throws {
    let factory = FakeCodecPlatformViewFactory()
    let controller = makeController(factory: factory)
    let encodedParams = try #require(
      FlutterStandardMessageCodec.sharedInstance().encode(["key": 42]))
    var arguments = createArguments(id: 2)
    arguments["params"] = FlutterStandardTypedData(bytes: encodedParams)

    let result = send("create", arguments, to: controller)

    #expect(result == nil)
    #expect(factory.lastCreationArguments as? [String: Int] == ["key": 42])
    #expect(controller.flutterTouchInterceptingView(forId: 2) != nil)
  }

  @Test func createWithCreationParamsThatAreNotTypedDataReportsAnError() {
    let controller = makeController(factory: FakeCodecPlatformViewFactory())
    // An explicit Dart null arrives as NSNull. Neither it nor a string can be decoded by the codec.
    let invalidParams: [Any] = [NSNull(), "not typed data"]

    for (index, params) in invalidParams.enumerated() {
      let viewId = 2 + index
      var arguments = createArguments(id: viewId)
      arguments["params"] = params

      let result = send("create", arguments, to: controller)

      #expect((result as? FlutterError)?.code == "invalid_creation_params", "params: \(params)")
      #expect(controller.flutterTouchInterceptingView(forId: Int64(viewId)) == nil)
    }
  }

  @Test func createWithAnExistingIdReportsRecreatingView() {
    let controller = makeController()
    #expect(send("create", createArguments(id: 42), to: controller) == nil)

    let result = send("create", createArguments(id: 42), to: controller)

    #expect((result as? FlutterError)?.code == "recreating_view")
  }

  @Test func createWithAnUnregisteredViewTypeReportsUnregisteredViewType() {
    let controller = makeController()

    let result = send("create", createArguments(id: 42, viewType: "unregistered"), to: controller)

    #expect((result as? FlutterError)?.code == "unregistered_view_type")
    #expect(controller.platformView(forId: 42) == nil)
  }

  /// Verifies that the gesture blocking policy from the framework overrides the one the factory
  /// was registered with, unless it's `fallbackToPluginDefault`.
  @Test(arguments: [
    ("eager", FlutterPlatformViewGestureRecognizersBlockingPolicyEager),
    (
      "waitUntilTouchesEnded",
      FlutterPlatformViewGestureRecognizersBlockingPolicyWaitUntilTouchesEnded
    ),
    ("doNotBlockGesture", FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture),
    (
      "fallbackToPluginDefault",
      FlutterPlatformViewGestureRecognizersBlockingPolicyWaitUntilTouchesEnded
    ),
  ])
  func createUsesTheGestureBlockingPolicyFromTheFramework(
    policyName: String, expectedPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicy
  ) {
    let controller = makeController(
      factory: FakePlatformViewFactory(view: UIView()),
      blockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyWaitUntilTouchesEnded)

    let result = send(
      "create", createArguments(id: 2, gestureBlockingPolicy: policyName), to: controller)

    #expect(result == nil)
    #expect(controller.flutterTouchInterceptingView(forId: 2)?.blockingPolicy == expectedPolicy)
  }

  @Test func createWithAnUnknownGestureBlockingPolicyReportsAnError() throws {
    let controller = makeController()

    let result = send(
      "create", createArguments(id: 6, gestureBlockingPolicy: "unknownPolicy"), to: controller)

    let error = try #require(result as? FlutterError)
    #expect(error.code == "unknown_gesture_blocking_policy")
    #expect(
      error.message == "Trying to create a platform view with an unknown gesture blocking policy")
    #expect(error.details as? String == "view id: '6'")
    #expect(controller.flutterTouchInterceptingView(forId: 6) == nil)
  }

  /// Verifies that a platform view created before the controller has a view controller forwards
  /// touches to the view controller once it's set.
  @Test func touchesAreForwardedToAViewControllerSetAfterCreate() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 2), to: controller) == nil)
    let touchInterceptingView = try #require(controller.flutterTouchInterceptingView(forId: 2))
    let recognizer = try #require(
      touchInterceptingView.gestureRecognizers?.compactMap { $0 as? ForwardingGestureRecognizer }
        .first)
    let event = UIEvent()
    let touchesBeforeViewController: Set = [UITouch()]
    recognizer.touchesBegan(touchesBeforeViewController, with: event)
    recognizer.touchesEnded(touchesBeforeViewController, with: event)
    let flutterViewController = FakeFlutterViewController()
    let touches: Set = [UITouch()]

    controller.flutterViewController = flutterViewController
    recognizer.touchesBegan(touches, with: event)

    #expect(flutterViewController.touchCalls == [.began(touches)])
  }

  @Test func disposeOfAnUnknownViewReportsUnknownView() {
    let controller = makeController()

    let result = send("dispose", 42, to: controller)

    #expect((result as? FlutterError)?.code == "unknown_view")
  }

  /// Verifies that a dispose call without a numeric view ID reports an error rather than disposing
  /// of the platform view with ID 0.
  @Test func disposeWithAnInvalidIdReportsUnknownView() {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)

    let result = send("dispose", "0", to: controller)

    let error = (result as? FlutterError)
    #expect(error?.code == "unknown_view")
    #expect(error?.details as? String == "view id: '0'")
  }

  /// Verifies that a gesture call without a numeric view ID reports an error rather than changing
  /// the gesture state of the platform view with ID 0.
  @Test(arguments: ["acceptGesture", "rejectGesture"])
  func gestureCallWithAnInvalidIdReportsUnknownView(method: String) {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)

    let result = send(method, ["id": NSNull()], to: controller)

    #expect((result as? FlutterError)?.code == "unknown_view")
  }

  @Test(arguments: ["acceptGesture", "rejectGesture"])
  func gestureCallForAnUnknownViewReportsUnknownView(method: String) {
    let controller = makeController()

    let result = send(method, ["id": 42], to: controller)

    #expect((result as? FlutterError)?.code == "unknown_view")
  }

  @Test(arguments: ["acceptGesture", "rejectGesture"])
  func gestureCallForAKnownViewSucceeds(method: String) {
    let controller = makeController()
    #expect(send("create", createArguments(id: 42), to: controller) == nil)

    let result = send(method, ["id": 42], to: controller)

    #expect(result == nil)
  }

  @Test func firstResponderPlatformViewIdIsTheViewContainingTheFirstResponder() throws {
    let textField = UITextField()
    let controller = makeController(view: textField)
    #expect(send("create", createArguments(id: 42), to: controller) == nil)
    #expect(controller.firstResponderPlatformViewId == nil)
    #expect(controller.firstResponderPlatformViewIdForObjC() == -1)

    // A view must be in a window to become the first responder, so add the platform view's root
    // view to one.
    var rootView: UIView = textField
    while let superview = rootView.superview {
      rootView = superview
    }
    let window = UIWindow()
    window.addSubview(rootView)
    textField.becomeFirstResponder()
    defer { textField.resignFirstResponder() }
    try #require(textField.isFirstResponder)

    #expect(controller.firstResponderPlatformViewId == 42)
    #expect(controller.firstResponderPlatformViewIdForObjC() == 42)
  }

  /// Verifies that a frame's overlay is added to the Flutter view above its platform view, and that
  /// its views are removed once a frame reports its layer as unused.
  @Test func presentOrdersOverlaysAbovePlatformViewsAndRemovesUnusedOnes() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    let platformViewRoot = try #require(
      controller.flutterTouchInterceptingView(forId: 0)?.superview)
    let layer = PlatformViewLayer(
      viewId: 0, boundingRect: CGRect(x: 20, y: 20, width: 200, height: 200),
      size: CGSize(width: 200, height: 200), mutations: [])
    let overlayLayer = CALayer()
    let overlay = PlatformViewOverlay(
      layer: overlayLayer, rect: CGRect(x: 40, y: 40, width: 60, height: 60))
    var presentCount = 0

    controller.present(
      PlatformViewFrame(
        layers: [layer], overlays: [0: overlay], unusedOverlayLayers: [], devicePixelRatio: 2,
        present: { presentCount += 1 }))

    #expect(presentCount == 1)
    let overlayClippingView = try #require(flutterView.subviews.last)
    #expect(flutterView.subviews == [platformViewRoot, overlayClippingView])
    #expect(overlayClippingView.accessibilityIdentifier == "platform_view[0].overlay[0]")

    controller.present(
      PlatformViewFrame(
        layers: [layer], overlays: [:], unusedOverlayLayers: [overlayLayer], devicePixelRatio: 2,
        present: {}))

    #expect(flutterView.subviews == [platformViewRoot])
    #expect(overlayLayer.superlayer == nil)
  }
}
