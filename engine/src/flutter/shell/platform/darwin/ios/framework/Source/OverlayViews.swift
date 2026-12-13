// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIKit

/// The views that display the overlay layers of platform view frames, keyed by layer.
///
/// An overlay layer displays the Flutter content painted above a platform view. `update(_:viewId:
/// overlayId:flutterView:devicePixelRatio:)` creates the views for a layer the first time a frame
/// includes it, and `remove(_:)` removes them when the layer is no longer used.
@MainActor
final class OverlayViews {

  /// The views that display one overlay layer.
  ///
  /// `view` hosts the layer as a sublayer, and is the size of the Flutter view. `clippingView` is
  /// the superview of `view`, and clips it to the overlay's rect. Resizing the clipping view instead
  /// of `view` keeps the size of the layer's surface unchanged between frames. Otherwise, an overlay
  /// whose size changes every frame, as in an animation, would reallocate its textures every frame.
  @MainActor
  private struct LayerViews {
    let view: UIView
    let clippingView: UIView

    init(layer: CALayer) {
      view = UIView(frame: .zero)
      view.isUserInteractionEnabled = false
      view.layer.addSublayer(layer)

      clippingView = UIView(frame: .zero)
      clippingView.isUserInteractionEnabled = false
      clippingView.clipsToBounds = true
      clippingView.addSubview(view)
    }
  }

  /// The views of each overlay layer.
  private var viewsByLayer: [CALayer: LayerViews] = [:]

  /// Sets the frames and accessibility identifiers of the views that display `overlay`, creating
  /// them if this is the first frame that includes `overlay.layer`.
  ///
  /// `viewId` is the ID of the platform view above which the overlay is painted, and `overlayId` is
  /// the index of the overlay within the overlays in the frame. The overlay view is lined up with
  /// `flutterView`, and has no size if there is no Flutter view.
  ///
  /// This method divides by `devicePixelRatio` to convert the overlay's rect from physical pixels to
  /// points.
  func update(
    _ overlay: PlatformViewOverlay, viewId: Int64, overlayId: Int64, flutterView: UIView?,
    devicePixelRatio: CGFloat
  ) {
    let views: LayerViews
    if let existingViews = viewsByLayer[overlay.layer] {
      views = existingViews
    } else {
      views = LayerViews(layer: overlay.layer)
      viewsByLayer[overlay.layer] = views
    }

    // Set the size of the clipping view, which clips the overlay view to `overlay.rect`.
    views.clippingView.frame = overlay.rect.inPoints(devicePixelRatio: devicePixelRatio)

    // Set a unique view identifier.
    // This allows the clipping view to be identified in XCUITests.
    views.clippingView.accessibilityIdentifier = "platform_view[\(viewId)].overlay[\(overlayId)]"

    // Make the overlay view the size of the Flutter view, and line it up with the Flutter view.
    if let flutterView {
      views.view.frame = flutterView.convert(flutterView.bounds, to: views.clippingView)
    } else {
      views.view.frame = .zero
    }

    // Set a unique view identifier.
    // This allows the overlay view to be identified in XCUITests.
    views.view.accessibilityIdentifier = "platform_view[\(viewId)].overlay_view[\(overlayId)]"

    // Make the overlay layer fill the overlay view, at the frame's scale. `IOSExternalViewEmbedder`
    // reuses overlay layers across frames, so the device pixel ratio may have changed since the
    // layer was created.
    //
    // The layer isn't the backing layer of a view, so Core Animation animates changes to it unless
    // actions are disabled.
    let layer = overlay.layer
    let bounds = views.view.bounds
    if layer.frame != bounds || layer.contentsScale != devicePixelRatio {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer.frame = bounds
      layer.contentsScale = devicePixelRatio
      layer.rasterizationScale = devicePixelRatio
      CATransaction.commit()
    }
  }

  /// Returns the view to add to the Flutter view to display `layer`, or nil if `layer` has no
  /// views.
  ///
  /// This view clips the overlay view to the overlay's rect.
  func clippingView(for layer: CALayer) -> UIView? {
    viewsByLayer[layer]?.clippingView
  }

  /// Removes the views of `layers` from the view hierarchy and discards them, and removes each layer
  /// from its superlayer.
  func remove(_ layers: [CALayer]) {
    for layer in layers {
      viewsByLayer.removeValue(forKey: layer)?.clippingView.removeFromSuperview()
      layer.removeFromSuperlayer()
    }
  }
}
