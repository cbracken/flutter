// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit

@testable import InternalFlutterSwift

/// The device pixel ratio that the tests composite platform views with.
private let devicePixelRatio: CGFloat = 2

/// The scale by the device pixel ratio that the layer tree always pushes first.
private let screenScale = PlatformViewMutation.screenScale(devicePixelRatio: devicePixelRatio)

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

/// A platform views controller with platform views to composite, and the Flutter view they're in.
@MainActor
private struct CompositingFixture {
  let controller: PlatformViewsController
  let flutterView: UIView

  /// Creates platform views with `viewIds` in a Flutter view of `flutterViewSize` points.
  init(flutterViewSize: CGSize, viewIds: [Int64] = [2]) {
    controller = PlatformViewsController()
    controller.register(
      FakePlatformViewFactory(), withId: "fake",
      gestureRecognizersBlockingPolicy: FlutterPlatformViewGestureRecognizersBlockingPolicyEager)
    flutterView = UIView(frame: CGRect(origin: .zero, size: flutterViewSize))
    controller.flutterView = flutterView
    for viewId in viewIds {
      create(viewId: viewId)
    }
  }

  /// Creates a platform view with `viewId`.
  func create(viewId: Int64) {
    controller.handle(
      FlutterMethodCall(
        methodName: "create",
        arguments: ["id": viewId, "viewType": "fake", "gestureBlockingPolicy": "eager"])
    ) { _ in }
  }

  /// Composites platform view `viewId`, which is `size` points, with `mutations` in physical
  /// pixels.
  ///
  /// `boundingRect` is the platform view's bounding rect in points, which defaults to `size` at
  /// the origin.
  func composite(
    viewId: Int64 = 2, size: CGSize, mutations: [PlatformViewMutation],
    boundingRect: CGRect? = nil
  ) {
    let boundingRect = boundingRect ?? CGRect(origin: .zero, size: size)
    controller.compositeLayer(
      PlatformViewLayer(
        viewId: viewId,
        boundingRect: boundingRect.inPixels(devicePixelRatio: devicePixelRatio),
        size: size.inPixels(devicePixelRatio: devicePixelRatio),
        mutations: mutations),
      devicePixelRatio: devicePixelRatio)
  }

  func platformView(_ viewId: Int64 = 2) -> UIView? {
    controller.platformView(forId: viewId)
  }

  func clippingView(_ viewId: Int64 = 2) -> ChildClippingView? {
    controller.flutterTouchInterceptingView(forId: viewId)?.superview as? ChildClippingView
  }

  /// Adds platform view `viewId`, filled with red, to the Flutter view, and lays it out.
  func display(_ viewId: Int64 = 2) throws {
    try #require(platformView(viewId)).backgroundColor = .red
    flutterView.addSubview(try #require(clippingView(viewId)))
    flutterView.setNeedsLayout()
    flutterView.layoutIfNeeded()
  }

  /// Returns the alpha, from 0 to 255, of the Flutter view's pixel at `point`.
  func alpha(at point: CGPoint) -> UInt8 {
    var pixel: [UInt8] = [0, 0, 0, 0]
    pixel.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else {
        return
      }
      context.translateBy(x: -point.x, y: -point.y)
      flutterView.layer.render(in: context)
    }
    return pixel[3]
  }

  /// Checks the alpha of each pixel in the 10×10 point square at the Flutter view's origin against
  /// what `expectedAlpha` returns for it.
  func expectAlpha(
    sourceLocation: SourceLocation = #_sourceLocation,
    _ expectedAlpha: (_ x: Int, _ y: Int) -> ExpectedAlpha
  ) {
    for x in 0..<10 {
      for y in 0..<10 {
        let alpha = alpha(at: CGPoint(x: x, y: y))
        let isExpected =
          switch expectedAlpha(x, y) {
          case .opaque: alpha == 255
          case .transparent: alpha == 0
          case .partial: alpha > 0 && alpha < 255
          case .mostlyOpaque: alpha > 127
          case .mostlyTransparent: alpha < 127
          }
        #expect(
          isExpected, "alpha \(alpha) at (\(x), \(y)) isn't \(expectedAlpha(x, y))",
          sourceLocation: sourceLocation)
      }
    }
  }
}

/// The alpha a test expects a pixel to have.
private enum ExpectedAlpha {
  case opaque
  case transparent
  /// Neither opaque nor transparent, as on an antialiased curve.
  case partial
  /// More than half opaque, as on an antialiased edge inside a clip.
  case mostlyOpaque
  /// Less than half opaque, as on an antialiased edge outside a clip.
  case mostlyTransparent
}

/// Tests how `PlatformViewsController` composites a platform view's layer: its position, clips,
/// opacity and backdrop filters.
@MainActor
struct PlatformViewCompositingTests {

  /// Verifies that a translated platform view is positioned in the Flutter view, in points.
  @Test func compositesAtTheLayerPosition() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 500, height: 500))

    fixture.composite(
      size: CGSize(width: 300, height: 300),
      mutations: [
        screenScale, .transform(CATransform3DMakeTranslation(100, 100, 0)),
      ],
      boundingRect: CGRect(x: 100, y: 100, width: 300, height: 300))

    let platformView = try #require(fixture.platformView())
    #expect(
      platformView.convert(platformView.bounds, to: fixture.flutterView)
        == CGRect(x: 100, y: 100, width: 300, height: 300))
  }

  /// Verifies that the clipping view of a rotated platform view is its bounding rect.
  @Test func clippingViewIsTheBoundingRectOfARotatedPlatformView() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 500, height: 500))
    let size = CGSize(width: 300, height: 300)
    let angle = 10 * CGFloat.pi / 180

    fixture.composite(
      size: size,
      mutations: [
        screenScale, .transform(CATransform3DMakeRotation(angle, 0, 0, 1)),
      ],
      boundingRect: CGRect(origin: .zero, size: size).applying(
        CGAffineTransform(rotationAngle: angle)))

    let platformView = try #require(fixture.platformView())
    let clippingView = try #require(fixture.clippingView())
    let rectInFlutterView = platformView.convert(platformView.bounds, to: fixture.flutterView)
    // The clipping view's frame comes from the layer, and the platform view's from Core Animation,
    // so allow for floating point error.
    #expect(abs(rectInFlutterView.minX - clippingView.frame.minX) < 0.001)
    #expect(abs(rectInFlutterView.minY - clippingView.frame.minY) < 0.001)
    #expect(abs(rectInFlutterView.width - clippingView.frame.width) < 0.001)
    #expect(abs(rectInFlutterView.height - clippingView.frame.height) < 0.001)
  }

  /// Verifies that a clip rect clips the platform view to the rect.
  @Test func clipRect() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [screenScale, .clipRect(CGRect(x: 2, y: 2, width: 3, height: 3))])

    try fixture.display()

    let clip = CGRect(x: 2, y: 2, width: 3, height: 3)
    fixture.expectAlpha { x, y in
      clip.contains(CGPoint(x: x, y: y)) ? .opaque : .transparent
    }
  }

  /// Verifies that two clip rects clip the platform view to their intersection.
  @Test func multipleClipRects() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [
        screenScale,
        .clipRect(CGRect(x: 2, y: 2, width: 3, height: 3)),
        .clipRect(CGRect(x: 3, y: 3, width: 3, height: 3)),
      ])

    try fixture.display()

    let intersection = CGRect(x: 3, y: 3, width: 2, height: 2)
    fixture.expectAlpha { x, y in
      intersection.contains(CGPoint(x: x, y: y)) ? .opaque : .transparent
    }
  }

  /// Verifies that a rounded rect clip has antialiased corners.
  @Test func clipRoundedRect() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [
        screenScale,
        .clipRoundedRect(CGRect(x: 2, y: 2, width: 6, height: 6), radii: .uniform(1)),
      ])

    try fixture.display()

    fixture.expectAlpha(Self.expectedAlphaOfRoundedSquare)
  }

  /// Verifies that a path clip clips the platform view to the path.
  @Test func clipPath() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let path = CGPath(
      roundedRect: CGRect(x: 2, y: 2, width: 6, height: 6), cornerWidth: 1, cornerHeight: 1,
      transform: nil)
    fixture.composite(
      size: CGSize(width: 10, height: 10), mutations: [screenScale, .clipPath(path)])

    try fixture.display()

    fixture.expectAlpha(Self.expectedAlphaOfRoundedSquare)
  }

  /// The expected alpha of a platform view clipped to the rounded square at (2, 2), 6 points wide
  /// with a corner radius of 1.
  private static func expectedAlphaOfRoundedSquare(x: Int, y: Int) -> ExpectedAlpha {
    let point = CGPoint(x: x, y: y)
    if CGRect(x: 3, y: 2, width: 4, height: 6).contains(point)
      || CGRect(x: 2, y: 3, width: 6, height: 4).contains(point)
    {
      return .opaque
    }
    // The corner pixels are antialiased.
    if CGRect(x: 2, y: 2, width: 6, height: 6).contains(point) {
      return .partial
    }
    return .transparent
  }

  /// Verifies that a rounded rect clip and a clip rect clip the platform view to their
  /// intersection, which is drawn in software.
  @Test func clipRoundedRectAndClipRect() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [
        screenScale,
        .clipRoundedRect(CGRect(x: 2, y: 2, width: 6, height: 6), radii: .uniform(1)),
        .clipRect(CGRect(x: 4, y: 2, width: 6, height: 6)),
      ])

    try fixture.display()

    fixture.expectAlpha(Self.expectedAlphaOfClippedRoundedSquare)
  }

  /// Verifies that a path clip and a clip rect clip the platform view to their intersection, which
  /// is drawn in software.
  @Test func clipPathAndClipRect() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let path = CGPath(
      roundedRect: CGRect(x: 2, y: 2, width: 6, height: 6), cornerWidth: 1, cornerHeight: 1,
      transform: nil)
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [
        screenScale, .clipPath(path),
        .clipRect(CGRect(x: 4, y: 2, width: 6, height: 6)),
      ])

    try fixture.display()

    fixture.expectAlpha(Self.expectedAlphaOfClippedRoundedSquare)
  }

  /// The expected alpha of a platform view clipped to the rounded square at (2, 2), 6 points wide
  /// with a corner radius of 1, and to the rect at (4, 2) that is 6 points wide. Software rendering
  /// antialiases the edges.
  private static func expectedAlphaOfClippedRoundedSquare(x: Int, y: Int) -> ExpectedAlpha {
    if x == 7 && (y == 2 || y == 7) {
      // The rounded corners.
      return .partial
    }
    if (x == 4 || x == 7) && (2...7).contains(y) || (y == 2 || y == 7) && (4...7).contains(x) {
      // The edges inside the clip.
      return .mostlyOpaque
    }
    if (x == 3 || x == 8) && (1...8).contains(y) || (y == 1 || y == 8) && (3...8).contains(x) {
      // The edges outside the clip.
      return .mostlyTransparent
    }
    if CGRect(x: 4, y: 2, width: 4, height: 6).contains(CGPoint(x: x, y: y)) {
      return .opaque
    }
    return .transparent
  }

  /// Verifies that each corner of a rounded rect clip uses its own radii.
  @Test func clipRoundedRectWithPerCornerRadii() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 20, height: 20))
    let radii = FlutterPlatformViewCornerRadii(
      topLeft: CGSize(width: 8, height: 8), topRight: .zero,
      bottomRight: CGSize(width: 4, height: 4), bottomLeft: .zero)
    fixture.composite(
      size: CGSize(width: 20, height: 20),
      mutations: [
        screenScale,
        .clipRoundedRect(CGRect(x: 2, y: 2, width: 16, height: 16), radii: radii),
      ])

    try fixture.display()

    // The large top left radius clips out more of its corner than the small bottom right one.
    #expect(fixture.alpha(at: CGPoint(x: 2, y: 2)) == 0)
    #expect(fixture.alpha(at: CGPoint(x: 3, y: 3)) == 0)
    #expect(fixture.alpha(at: CGPoint(x: 17, y: 17)) != 255)
    #expect(fixture.alpha(at: CGPoint(x: 16, y: 16)) > 0)
    // The other two corners are square.
    #expect(fixture.alpha(at: CGPoint(x: 17, y: 2)) == 255)
    #expect(fixture.alpha(at: CGPoint(x: 2, y: 17)) == 255)
    #expect(fixture.alpha(at: CGPoint(x: 10, y: 10)) == 255)
    #expect(fixture.alpha(at: CGPoint(x: 1, y: 1)) == 0)
  }

  /// Verifies that a rounded rect clip with elliptical corners uses both radii of each corner.
  @Test func clipRoundedRectWithEllipticalRadii() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 20, height: 20))
    let corner = CGSize(width: 8, height: 2)
    let radii = FlutterPlatformViewCornerRadii(
      topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
    fixture.composite(
      size: CGSize(width: 20, height: 20),
      mutations: [
        screenScale,
        .clipRoundedRect(CGRect(x: 2, y: 2, width: 16, height: 16), radii: radii),
      ])

    try fixture.display()

    // The corners are wider than they are high.
    #expect(fixture.alpha(at: CGPoint(x: 3, y: 2)) < fixture.alpha(at: CGPoint(x: 2, y: 3)))
    #expect(fixture.alpha(at: CGPoint(x: 10, y: 10)) == 255)
    #expect(fixture.alpha(at: CGPoint(x: 1, y: 1)) == 0)
  }

  /// Verifies that a rounded superellipse clip clips out its corners.
  @Test func clipRoundedSuperellipse() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let rect = CGRect(x: 3, y: 3, width: 5, height: 5)
    fixture.composite(
      size: CGSize(width: 10, height: 10),
      mutations: [
        screenScale, .clipRoundedSuperellipse(rect, radii: .uniform(2.5)),
      ])

    try fixture.display()

    for corner in [
      CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
      CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
    ] {
      #expect(fixture.alpha(at: corner) != 255, "corner: \(corner)")
    }
    #expect(fixture.alpha(at: CGPoint(x: rect.midX, y: rect.midY)) == 255)
  }

  // MARK: - Mask views

  /// Verifies that a mask view released by one platform view is reused by another.
  @Test func maskViewIsReused() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10), viewIds: [1])
    let size = CGSize(width: 10, height: 10)
    let clip = PlatformViewMutation.clipRect(CGRect(x: 2, y: 2, width: 3, height: 3))
    fixture.composite(viewId: 1, size: size, mutations: [screenScale, clip])
    let maskView = try #require(fixture.clippingView(1)?.mask)

    // Composite platform view 1 without a clip, which releases its mask view.
    fixture.composite(viewId: 1, size: size, mutations: [screenScale])
    fixture.create(viewId: 2)
    fixture.composite(viewId: 2, size: size, mutations: [screenScale, clip])

    #expect(fixture.clippingView(2)?.mask === maskView)
    #expect(fixture.clippingView(1)?.mask == nil)
  }

  /// Verifies that platform views with clips at the same time each have their own mask view.
  @Test func eachPlatformViewHasItsOwnMaskView() throws {
    let fixture = CompositingFixture(
      flutterViewSize: CGSize(width: 10, height: 10), viewIds: [1, 2])
    let size = CGSize(width: 10, height: 10)
    let clip = PlatformViewMutation.clipRect(CGRect(x: 2, y: 2, width: 3, height: 3))

    fixture.composite(viewId: 1, size: size, mutations: [screenScale, clip])
    fixture.composite(viewId: 2, size: size, mutations: [clip])

    let maskView1 = try #require(fixture.clippingView(1)?.mask)
    let maskView2 = try #require(fixture.clippingView(2)?.mask)
    #expect(maskView1 !== maskView2)
  }

  /// Verifies that the mask view is backed by a shape layer, which draws clips in hardware.
  @Test func maskViewIsBackedByAShapeLayer() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10), viewIds: [1])

    fixture.composite(
      viewId: 1, size: CGSize(width: 10, height: 10),
      mutations: [screenScale, .clipRect(CGRect(x: 2, y: 2, width: 3, height: 3))])

    let maskView = try #require(fixture.clippingView(1)?.mask)
    #expect(maskView.layer is CAShapeLayer)
  }

  // MARK: - Backdrop filters

  /// Returns a blur backdrop filter mutation over the 10×10 point square at the origin, with
  /// `blurSigma`.
  private func backdropFilter(blurSigma: Double = 5) -> PlatformViewMutation {
    .backdropFilter(
      rect: CGRect(x: 0, y: 0, width: 10, height: 10).inPixels(
        devicePixelRatio: devicePixelRatio),
      blurSigmaX: blurSigma, blurSigmaY: 2)
  }

  /// Returns the visual effect views that display the backdrop filters of platform view 2.
  private func visualEffectViews(in fixture: CompositingFixture) -> [UIVisualEffectView] {
    fixture.clippingView()?.subviews.compactMap { $0 as? UIVisualEffectView } ?? []
  }

  /// Checks that `visualEffectView` has `frame`, doesn't take touches, and blurs with
  /// `blurRadius`.
  private func expectVisualEffectView(
    _ visualEffectView: UIVisualEffectView, frame: CGRect, blurRadius: Double,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(visualEffectView.frame == frame, sourceLocation: sourceLocation)
    #expect(!visualEffectView.isUserInteractionEnabled, sourceLocation: sourceLocation)
    let backdropView = visualEffectView.subviews.first {
      NSStringFromClass(type(of: $0)).hasSuffix("BackdropView")
    }
    let filters = backdropView?.layer.filters?.compactMap { $0 as? NSObject } ?? []
    #expect(filters.count == 1, sourceLocation: sourceLocation)
    #expect(
      filters.first?.value(forKey: "name") as? String == "gaussianBlur",
      sourceLocation: sourceLocation)
    let radius = (filters.first?.value(forKey: "inputRadius") as? NSNumber)?.doubleValue
    #expect(
      radius.map { abs($0 - blurRadius) < 0.01 } == true,
      "blur radius \(String(describing: radius))",
      sourceLocation: sourceLocation)
  }

  /// Verifies that a backdrop filter's visual effect view doesn't take touches meant for the
  /// platform view. See https://github.com/flutter/flutter/issues/191203.
  @Test func backdropFilterViewDoesNotTakeTouches() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    fixture.composite(
      size: CGSize(width: 10, height: 10), mutations: [screenScale, backdropFilter()])
    try fixture.display()
    try #require(visualEffectViews(in: fixture).count == 1)
    let clippingView = try #require(fixture.clippingView())
    let flutterViewController = FakeFlutterViewController()
    fixture.controller.flutterViewController = flutterViewController

    // The controller holds the view controller weakly.
    withExtendedLifetime(flutterViewController) {
      flutterViewController.acceptsPlatformViewTouches = false
      #expect(clippingView.hitTest(CGPoint(x: 5, y: 5), with: nil) == nil)
      flutterViewController.acceptsPlatformViewTouches = true
      #expect(clippingView.hitTest(CGPoint(x: 5, y: 5), with: nil) === fixture.platformView())
    }
  }

  /// Verifies that a backdrop filter's visual effect view only covers the part of the filter rect
  /// inside the platform view.
  @Test func backdropFilterCoversThePartOfItsRectInsideThePlatformView() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let filter = PlatformViewMutation.backdropFilter(
      rect: CGRect(x: 0, y: 0, width: 8, height: 8).inPixels(
        devicePixelRatio: devicePixelRatio),
      blurSigmaX: 5, blurSigmaY: 2)
    fixture.composite(size: CGSize(width: 5, height: 10), mutations: [screenScale, filter])
    try fixture.display()

    let views = visualEffectViews(in: fixture)
    try #require(views.count == 1)
    expectVisualEffectView(views[0], frame: CGRect(x: 0, y: 0, width: 5, height: 8), blurRadius: 5)
  }

  /// Verifies that each backdrop filter adds its own visual effect view, in order.
  @Test func eachBackdropFilterAddsAVisualEffectView() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let filters = (0..<50).map { backdropFilter(blurSigma: Double($0)) }
    fixture.composite(size: CGSize(width: 20, height: 20), mutations: [screenScale] + filters)
    try fixture.display()

    let views = visualEffectViews(in: fixture)
    try #require(views.count == 50)
    for (index, view) in views.enumerated() {
      expectVisualEffectView(
        view, frame: CGRect(x: 0, y: 0, width: 10, height: 10), blurRadius: Double(index))
    }
  }

  /// Verifies that adding a backdrop filter keeps the existing visual effect views and adds a new
  /// one.
  @Test func addingABackdropFilterKeepsTheExistingVisualEffectViews() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let size = CGSize(width: 10, height: 10)
    fixture.composite(size: size, mutations: [screenScale, backdropFilter()])
    try fixture.display()
    let originalViews = visualEffectViews(in: fixture)
    try #require(originalViews.count == 1)

    fixture.composite(size: size, mutations: [screenScale, backdropFilter(), backdropFilter()])

    let views = visualEffectViews(in: fixture)
    try #require(views.count == 2)
    #expect(views[0] === originalViews[0])
    for view in views {
      expectVisualEffectView(view, frame: CGRect(x: 0, y: 0, width: 10, height: 10), blurRadius: 5)
    }
  }

  /// Verifies that removing backdrop filters removes visual effect views from the end, and keeps
  /// the others.
  @Test func removingBackdropFiltersRemovesVisualEffectViews() throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let size = CGSize(width: 10, height: 10)
    fixture.composite(
      size: size, mutations: [screenScale] + Array(repeating: backdropFilter(), count: 5))
    try fixture.display()
    let originalViews = visualEffectViews(in: fixture)
    try #require(originalViews.count == 5)

    fixture.composite(
      size: size, mutations: [screenScale] + Array(repeating: backdropFilter(), count: 4))

    let views = visualEffectViews(in: fixture)
    try #require(views.count == 4)
    for (view, originalView) in zip(views, originalViews) {
      #expect(view === originalView)
      expectVisualEffectView(view, frame: CGRect(x: 0, y: 0, width: 10, height: 10), blurRadius: 5)
    }

    fixture.composite(size: size, mutations: [screenScale])

    #expect(visualEffectViews(in: fixture).isEmpty)
  }

  /// Verifies that changing backdrop filters updates the existing visual effect views in place,
  /// wherever the changed filters are, from the original blur radii of 5 to `blurRadii`.
  @Test(
    arguments: [
      [5, 5, 2, 5, 5],
      [2, 5, 5, 5, 5],
      [5, 5, 5, 5, 2],
      [0, 1, 2, 3, 4],
    ] as [[Double]])
  func changingBackdropFiltersUpdatesTheVisualEffectViews(blurRadii: [Double]) throws {
    let fixture = CompositingFixture(flutterViewSize: CGSize(width: 10, height: 10))
    let size = CGSize(width: 10, height: 10)
    fixture.composite(
      size: size, mutations: [screenScale] + Array(repeating: backdropFilter(), count: 5))
    try fixture.display()
    let originalViews = visualEffectViews(in: fixture)
    try #require(originalViews.count == 5)

    fixture.composite(
      size: size, mutations: [screenScale] + blurRadii.map { backdropFilter(blurSigma: $0) })

    let views = visualEffectViews(in: fixture)
    try #require(views.count == 5)
    for (index, view) in views.enumerated() {
      #expect(view === originalViews[index])
      expectVisualEffectView(
        view, frame: CGRect(x: 0, y: 0, width: 10, height: 10), blurRadius: blurRadii[index])
    }
  }
}
