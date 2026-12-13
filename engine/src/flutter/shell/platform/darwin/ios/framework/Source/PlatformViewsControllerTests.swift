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

  init(view: UIView = UIView()) {
    embeddedView = view
  }

  func view() -> UIView {
    embeddedView
  }
}

/// A factory that creates platform views whose `view` is the view it was created with, or a new
/// view for each platform view if it was created without one.
private final class FakePlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  private let view: UIView?

  init(view: UIView? = nil) {
    self.view = view
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    FakePlatformView(view: view ?? UIView())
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
/// whose `view` is `view`, or a new view for each platform view if `view` is nil.
@MainActor
private func makeController(view: UIView? = nil) -> PlatformViewsController {
  makeController(factory: FakePlatformViewFactory(view: view))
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

/// The device pixel ratio of the frames that the tests present.
private let testDevicePixelRatio: CGFloat = 2

/// Returns a layer for platform view `viewId` that is 100×100 points, `offset` points from the
/// Flutter view's origin on both axes.
///
/// The layer is in physical pixels at `testDevicePixelRatio`, and starts with the scale by the
/// device pixel ratio that the layer tree always pushes.
private func makeLayer(viewId: Int64, offset: CGFloat = 0) -> PlatformViewLayer {
  let boundingRect = CGRect(x: offset, y: offset, width: 100, height: 100).inPixels(
    devicePixelRatio: testDevicePixelRatio)
  return PlatformViewLayer(
    viewId: viewId, boundingRect: boundingRect, size: boundingRect.size,
    mutations: [
      .transform(.pointsToPixels(devicePixelRatio: testDevicePixelRatio)),
      .transform(CATransform3DMakeTranslation(offset, offset, 0)),
    ])
}

/// Presents a frame with `layers` and no overlays to `controller`.
@MainActor
private func present(_ layers: [PlatformViewLayer], to controller: PlatformViewsController) {
  controller.present(
    PlatformViewFrame(
      layers: layers, overlays: [:], unusedOverlayLayers: [],
      devicePixelRatio: testDevicePixelRatio, present: {}))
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

  /// Verifies that a create call reports an error, and creates no platform view, when the factory
  /// returns nil, as some plugins do. A frame that includes the view adds nothing to the Flutter
  /// view.
  @Test func createWhenTheFactoryReturnsNilReportsAnError() {
    let controller = makeController(factory: NilPlatformViewFactory())

    let result = send("create", createArguments(id: 2), to: controller)

    #expect((result as? FlutterError)?.code == "invalid_platform_view")
    #expect(controller.flutterTouchInterceptingView(forId: 2) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 2, offset: 100)], to: controller)
    #expect(flutterView.subviews.isEmpty)
  }

  /// Verifies that a create call reports an error, and creates no platform view, when the platform
  /// view's `view` returns nil, as some plugins do.
  @Test func createWhenThePlatformViewReturnsANilViewReportsAnError() {
    let controller = makeController(factory: NilViewPlatformViewFactory())

    let result = send("create", createArguments(id: 2), to: controller)

    #expect((result as? FlutterError)?.code == "invalid_platform_view")
    #expect(controller.flutterTouchInterceptingView(forId: 2) == nil)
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

  // MARK: - Frames

  /// Verifies that a platform view is composited in its first frame, isn't recomposited when its
  /// layer is unchanged, and is recomposited when its layer changes.
  @Test func presentRecompositesOnlyViewsWhoseLayersChanged() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView

    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    let touchInterceptor = try #require(controller.flutterTouchInterceptingView(forId: 0))
    #expect(touchInterceptor.alpha == 1)
    // Compositing resets the interceptor's alpha to 1, so a different alpha shows whether the view
    // was recomposited.
    touchInterceptor.alpha = 0.5

    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    #expect(touchInterceptor.alpha == 0.5)

    present([makeLayer(viewId: 0, offset: 20)], to: controller)
    #expect(touchInterceptor.alpha == 1)
    let view = try #require(controller.platformView(forId: 0))
    #expect(
      view.convert(view.bounds, to: flutterView) == CGRect(x: 20, y: 20, width: 100, height: 100))
  }

  /// Verifies that a platform view recreated with the ID of a disposed one is composited, even when
  /// its layer is the same as the disposed view's.
  @Test func presentCompositesARecreatedViewWithTheSameId() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    let firstRootView = try #require(controller.flutterTouchInterceptingView(forId: 0)?.superview)

    // Dispose the view, present a frame without it, then recreate it with the same ID.
    #expect(send("dispose", 0, to: controller) == nil)
    present([], to: controller)
    #expect(firstRootView.superview == nil)
    #expect(send("create", createArguments(id: 0), to: controller) == nil)

    present([makeLayer(viewId: 0, offset: 10)], to: controller)

    let view = try #require(controller.platformView(forId: 0))
    #expect(
      view.convert(view.bounds, to: flutterView) == CGRect(x: 10, y: 10, width: 100, height: 100))
  }

  /// Verifies that a platform view missing from a frame is removed from the Flutter view without
  /// being recomposited, and is recomposited in the next frame that includes it, even when its layer
  /// is unchanged.
  @Test func presentRecompositesAViewAbsentFromThePreviousFrame() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    let touchInterceptor = try #require(controller.flutterTouchInterceptingView(forId: 0))
    touchInterceptor.alpha = 0.5

    present([], to: controller)
    #expect(touchInterceptor.superview?.superview == nil)
    #expect(touchInterceptor.alpha == 0.5)

    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    #expect(touchInterceptor.alpha == 1)
  }

  /// Verifies that platform views are recomposited after the Flutter view changes, even when their
  /// layers are unchanged.
  @Test func presentRecompositesViewsWhenTheFlutterViewChanges() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 0, offset: 10)], to: controller)
    let touchInterceptor = try #require(controller.flutterTouchInterceptingView(forId: 0))
    touchInterceptor.alpha = 0.5

    let otherFlutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = otherFlutterView
    present([makeLayer(viewId: 0, offset: 10)], to: controller)

    #expect(touchInterceptor.alpha == 1)
  }

  /// Verifies that platform views are ordered in the Flutter view by the composition order, which
  /// can change between frames.
  @Test func presentOrdersPlatformViewsByTheCompositionOrder() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    #expect(send("create", createArguments(id: 1), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    let rootView0 = try #require(controller.flutterTouchInterceptingView(forId: 0)?.superview)
    let rootView1 = try #require(controller.flutterTouchInterceptingView(forId: 1)?.superview)

    present([makeLayer(viewId: 0), makeLayer(viewId: 1)], to: controller)
    #expect(flutterView.subviews == [rootView0, rootView1])

    // The same order again leaves the views in place.
    present([makeLayer(viewId: 0), makeLayer(viewId: 1)], to: controller)
    #expect(flutterView.subviews == [rootView0, rootView1])

    present([makeLayer(viewId: 1), makeLayer(viewId: 0)], to: controller)
    #expect(flutterView.subviews == [rootView1, rootView0])
  }

  /// Verifies that a platform view disposed of while it's still in the composition order is only
  /// disposed of once a frame leaves it out.
  @Test func disposeOfAViewInTheCompositionOrderWaitsUntilAFrameLeavesItOut() {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    #expect(send("create", createArguments(id: 1), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView

    #expect(send("dispose", 0, to: controller) == nil)
    present([makeLayer(viewId: 0), makeLayer(viewId: 1)], to: controller)
    #expect(controller.previousCompositionOrder == [0, 1])
    #expect(controller.platformView(forId: 0) != nil)
    #expect(controller.platformView(forId: 1) != nil)

    present([makeLayer(viewId: 1)], to: controller)
    #expect(controller.previousCompositionOrder == [1])
    #expect(controller.platformView(forId: 0) == nil)
    #expect(controller.platformView(forId: 1) != nil)
  }

  // MARK: - Reset

  /// Verifies that reset removes the platform views from the Flutter view, and leaves its other
  /// subviews.
  @Test func resetRemovesOnlyPlatformViews() throws {
    let controller = makeController()
    #expect(send("create", createArguments(id: 2), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 2, offset: 100)], to: controller)
    let rootView = try #require(controller.flutterTouchInterceptingView(forId: 2)?.superview)
    try #require(rootView.superview === flutterView)
    let otherView = UIView()
    flutterView.addSubview(otherView)

    controller.reset()

    #expect(rootView.superview == nil)
    #expect(flutterView.subviews == [otherView])
  }

  /// Verifies that reset releases the platform views, including ones that were never presented.
  @Test func resetReleasesThePlatformViews() {
    let controller = makeController()
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    weak var weakView: UIView?

    autoreleasepool {
      #expect(send("create", createArguments(id: 2), to: controller) == nil)
      weakView = controller.platformView(forId: 2)
      #expect(weakView != nil)
      controller.reset()
    }

    #expect(weakView == nil)
  }

  /// Verifies that reset clears the previous composition order.
  @Test func resetClearsThePreviousCompositionOrder() {
    let controller = makeController()
    #expect(send("create", createArguments(id: 2), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 2, offset: 100)], to: controller)
    #expect(controller.previousCompositionOrder == [2])

    controller.reset()

    #expect(controller.previousCompositionOrder.isEmpty)
  }

  /// Verifies that reset discards pending disposals, so that the next frame doesn't dispose of a
  /// view created with the same ID after the reset.
  @Test func resetDiscardsPendingDisposals() {
    let controller = makeController()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
    controller.flutterView = flutterView
    present([makeLayer(viewId: 0, offset: 10)], to: controller)

    #expect(send("dispose", 0, to: controller) == nil)
    controller.reset()
    #expect(send("create", createArguments(id: 0), to: controller) == nil)
    present([], to: controller)

    #expect(controller.platformView(forId: 0) != nil)
  }
}
