// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit

@testable import InternalFlutterSwift

/// Returns the overlay view that displays `layer`, which is the only subview of its clipping view.
@MainActor
private func overlayView(for layer: CALayer, in overlayViews: OverlayViews) -> UIView? {
  overlayViews.clippingView(for: layer)?.subviews.first
}

@MainActor
struct OverlayViewsTests {
  private let overlayViews = OverlayViews()
  private let flutterView = UIView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
  private let layer = CALayer()

  /// The rect of the overlays in these tests, in physical pixels at a device pixel ratio of 2.
  private let overlayRect = CGRect(x: 20, y: 20, width: 30, height: 30).inPixels(
    devicePixelRatio: 2)

  /// Updates the overlay views of `layer` for a frame where it's painted above platform view 0.
  ///
  /// If `hasFlutterView` is false, updates them as if there were no Flutter view.
  private func update(devicePixelRatio: CGFloat = 2, hasFlutterView: Bool = true) {
    overlayViews.update(
      PlatformViewOverlay(layer: layer, rect: overlayRect), viewId: 0, overlayId: 0,
      flutterView: hasFlutterView ? flutterView : nil, devicePixelRatio: devicePixelRatio)
  }

  /// Verifies that a layer's overlay view displays it, and is clipped to the overlay's rect in
  /// points.
  @Test func updateCreatesViewsThatDisplayTheLayer() throws {
    update()

    let clippingView = try #require(overlayViews.clippingView(for: layer))
    #expect(clippingView.frame == CGRect(x: 20, y: 20, width: 30, height: 30))
    #expect(clippingView.clipsToBounds)
    #expect(!clippingView.isUserInteractionEnabled)
    #expect(clippingView.accessibilityIdentifier == "platform_view[0].overlay[0]")
    let overlayView = try #require(clippingView.subviews.first)
    #expect(clippingView.subviews.count == 1)
    #expect(!overlayView.isUserInteractionEnabled)
    #expect(overlayView.accessibilityIdentifier == "platform_view[0].overlay_view[0]")
    #expect(layer.superlayer === overlayView.layer)
  }

  /// Verifies that the next frame displays a layer in the same views.
  @Test func updateReusesTheViewsOfALayer() throws {
    update()
    let clippingView = try #require(overlayViews.clippingView(for: layer))

    update()

    #expect(overlayViews.clippingView(for: layer) === clippingView)
    #expect(layer.superlayer === clippingView.subviews.first?.layer)
  }

  /// Verifies that the overlay layer is the size of the Flutter view, lined up with it, and that
  /// resizing it isn't animated.
  @Test func overlayLayerFillsTheFlutterViewWithoutAnimating() throws {
    update()
    let overlayView = try #require(overlayView(for: layer, in: overlayViews))
    #expect(overlayView.frame == CGRect(x: -20, y: -20, width: 500, height: 500))
    #expect(layer.frame == overlayView.bounds)
    #expect(layer.animationKeys() == nil)

    // Resize the Flutter view, as on rotation.
    flutterView.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
    update()

    #expect(overlayView.bounds == flutterView.bounds)
    #expect(layer.frame == overlayView.bounds)
    #expect(layer.animationKeys() == nil)
  }

  /// Verifies that without a Flutter view, the overlay view has no size.
  @Test func overlayViewHasNoSizeWithoutAFlutterView() throws {
    update(hasFlutterView: false)

    let overlayView = try #require(overlayView(for: layer, in: overlayViews))
    #expect(overlayView.frame == .zero)
  }

  /// Verifies that the overlay layer's scale is the frame's device pixel ratio, not the screen's.
  @Test func overlayLayerScaleIsTheDevicePixelRatio() {
    update(devicePixelRatio: 3)

    #expect(layer.contentsScale == 3)
    #expect(layer.rasterizationScale == 3)
  }

  /// Verifies that when the device pixel ratio changes, the layer is displayed at the new scale,
  /// without animating.
  @Test func overlayLayerScaleFollowsTheDevicePixelRatio() {
    update(devicePixelRatio: 2)
    #expect(layer.contentsScale == 2)

    update(devicePixelRatio: 3)

    #expect(layer.contentsScale == 3)
    #expect(layer.rasterizationScale == 3)
    #expect(layer.animationKeys() == nil)
  }

  /// Verifies that removing a layer removes its views from the view hierarchy and the layer from its
  /// view, and that the layer is displayed in new views if a later frame uses it again.
  @Test func removeDiscardsTheViewsOfALayer() throws {
    update()
    let clippingView = try #require(overlayViews.clippingView(for: layer))
    flutterView.addSubview(clippingView)

    overlayViews.remove([layer])

    #expect(clippingView.superview == nil)
    #expect(layer.superlayer == nil)
    #expect(overlayViews.clippingView(for: layer) == nil)

    update()

    let newClippingView = try #require(overlayViews.clippingView(for: layer))
    #expect(newClippingView !== clippingView)
    #expect(layer.superlayer === newClippingView.subviews.first?.layer)
  }
}
