// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import InternalFlutterSwiftCommon
import UIKit

/// Applies the frames, transforms, clips, opacity, and backdrop filters described by
/// `PlatformViewLayer`s to the views of platform views.
///
/// `PlatformViewsController` uses this class to apply layers to platform views in `present(_:)`.
///
/// This class is main-actor isolated, since it updates views.
@MainActor
final class PlatformViewMutator {

  /// The number of clipping mask views kept for reuse.
  private static let maskViewPoolCapacity = 5

  /// A rounded rect backdrop clip, which applies to the next backdrop filter.
  private struct PendingRoundedRectClip {
    /// The corner radius to give the backdrop filter.
    ///
    /// Backdrop filters only support one corner radius, so this is the top left corner's.
    let cornerRadius: CGFloat
    let isRoundedSuperellipse: Bool

    init(radii: FlutterPlatformViewCornerRadii, isRoundedSuperellipse: Bool) {
      cornerRadius = radii.topLeft.width
      self.isRoundedSuperellipse = isRoundedSuperellipse
    }
  }

  /// Whether blurred backdrop filters can be applied.
  private enum BlurSupport {
    /// No blurred backdrop filter has been applied yet, so the mutator hasn't looked for what blur
    /// filters modify in a `UIVisualEffectView`.
    case unknown
    /// Blur filters modify these parts of each `UIVisualEffectView`.
    case supported(VisualEffectViewInternals)
    /// The implementation of `UIVisualEffectView` has changed so that blur filters can't be
    /// applied.
    case unsupported
  }

  private let maskViewPool = ClippingMaskViewPool(
    capacity: PlatformViewMutator.maskViewPoolCapacity)

  /// Finds what blur filters modify in a `UIVisualEffectView`, or returns nil if it can't.
  private let findVisualEffectViewInternals:
    @MainActor (UIVisualEffectView) -> VisualEffectViewInternals?

  /// Whether blurred backdrop filters can be applied, which the mutator finds out when it first
  /// applies one.
  private var blurSupport = BlurSupport.unknown

  /// Creates a mutator that uses `findVisualEffectViewInternals` to find what blur filters modify
  /// in a `UIVisualEffectView`.
  init(
    findVisualEffectViewInternals:
      @escaping @MainActor (UIVisualEffectView) -> VisualEffectViewInternals? =
      VisualEffectViewInternals.init(of:)
  ) {
    self.findVisualEffectViewInternals = findVisualEffectViewInternals
  }

  /// Applies `layer` to `platformView`.
  ///
  /// This method sets the frames of `platformView`'s root view (a `ChildClippingView`) and touch
  /// intercepting view, then applies the layer's mutations. It doesn't apply the mutations if
  /// `flutterView` is nil.
  ///
  /// It divides by `devicePixelRatio` to convert the layer from physical pixels to points.
  func apply(
    _ layer: PlatformViewLayer,
    to platformView: PlatformViewInfo,
    flutterView: UIView?,
    devicePixelRatio: CGFloat
  ) {
    // TODO(https://github.com/flutter/flutter/issues/109700)
    let frame = CGRect(origin: .zero, size: layer.size.inPoints(devicePixelRatio: devicePixelRatio))
    let touchInterceptor = platformView.touchInterceptor
    touchInterceptor.layer.transform = CATransform3DIdentity
    touchInterceptor.frame = frame
    touchInterceptor.alpha = 1

    // The frame of the clipping view should be the final bounding rect.
    // Because the translate matrix in the Mutator Stack also includes the offset, when we apply the
    // transforms matrix in `applyMutations(_:to:flutterView:devicePixelRatio:)`, we need to
    // remember to do a reverse translate.
    platformView.rootView.frame = layer.boundingRect.inPoints(devicePixelRatio: devicePixelRatio)

    guard let flutterView else {
      return
    }
    applyMutations(
      layer.mutations, to: touchInterceptor, flutterView: flutterView,
      devicePixelRatio: devicePixelRatio)
  }

  /// Sets a clipping mask view from the pool as the mask of `clipView`, unless it already has one,
  /// and returns the mask view.
  private func installMaskViewIfNeeded(
    on clipView: UIView, flutterView: UIView, devicePixelRatio: CGFloat
  ) -> ClippingMaskView {
    if let maskView = clipView.mask as? ClippingMaskView {
      return maskView
    }
    let frame = CGRect(
      x: -clipView.frame.origin.x, y: -clipView.frame.origin.y,
      width: flutterView.bounds.width, height: flutterView.bounds.height)
    let maskView = maskViewPool.dequeueMaskView(frame: frame, devicePixelRatio: devicePixelRatio)
    clipView.mask = maskView
    return maskView
  }

  /// Applies `mutations` to `embeddedView` and its superview, a `ChildClippingView`.
  ///
  /// Clips are applied to the `ChildClippingView` using a `ClippingMaskView`. Transforms are
  /// applied to `embeddedView`.
  ///
  /// This method is only called when `embeddedView` needs to be recomposited in the current frame.
  /// See `PlatformViewsController.present(_:)` for details.
  ///
  /// This method divides by `devicePixelRatio` to convert the transforms and the backdrop filter
  /// rect from physical pixels to points.
  private func applyMutations(
    _ mutations: [PlatformViewMutation],
    to embeddedView: UIView,
    flutterView: UIView,
    devicePixelRatio: CGFloat
  ) {
    Self.resetAnchor(embeddedView.layer)
    guard let clipView = embeddedView.superview as? ChildClippingView else {
      assertionFailure("Platform views must be embedded in a ChildClippingView.")
      return
    }

    // Returns the clip view's mask view, installing it for the first clip.
    func maskView() -> ClippingMaskView {
      installMaskViewIfNeeded(
        on: clipView, flutterView: flutterView, devicePixelRatio: devicePixelRatio)
    }

    var transformMatrix = CATransform3DIdentity
    var blurFilters: [PlatformViewFilter] = []
    var pendingClipRRects: [PendingRoundedRectClip] = []

    if let mask = clipView.mask {
      if let maskView = mask as? ClippingMaskView {
        maskViewPool.recycle(maskView)
      } else {
        assertionFailure("Platform view masks must be clipping mask views.")
      }
      clipView.mask = nil
    }
    for mutation in mutations {
      switch mutation {
      case .transform(let transform):
        transformMatrix = CATransform3DConcat(transform, transformMatrix)
      case .clipRect(let rect):
        maskView().clipRect(rect, matrix: transformMatrix)
      case .clipRoundedRect(let rect, let radii), .clipRoundedSuperellipse(let rect, let radii):
        maskView().clipRRect(rect, radii: radii, matrix: transformMatrix)
      case .clipPath(let path):
        maskView().clipPath(path, matrix: transformMatrix)
      case .opacity(let opacity):
        embeddedView.alpha = opacity * embeddedView.alpha
      case .backdropFilter(let rect, let blurSigmaX, _):
        if let filter = makeBlurFilter(
          rect: rect, blurSigmaX: blurSigmaX, clipView: clipView, flutterView: flutterView,
          devicePixelRatio: devicePixelRatio, pendingClipRRects: &pendingClipRRects)
        {
          blurFilters.append(filter)
        }
      case .backdropClipRect:
        // The frame already handles cropping into the rect so this can
        // no-op
        break
      case .backdropClipRoundedRect(_, let radii):
        pendingClipRRects.append(PendingRoundedRectClip(radii: radii, isRoundedSuperellipse: false))
      case .backdropClipRoundedSuperellipse(_, let radii):
        pendingClipRRects.append(PendingRoundedRectClip(radii: radii, isRoundedSuperellipse: true))
      case .backdropClipPath:
        // TODO(https://github.com/flutter/flutter/issues/179127)
        break
      }
    }

    clipView.applyBlurBackdropFilters(blurFilters)

    // The UIKit frame is set based on the logical resolution (points) instead of physical.
    // (https://developer.apple.com/library/archive/documentation/DeviceInformation/Reference/iOSDeviceCompatibility/Displays/Displays.html).
    // However, flow is based on the physical resolution. For example, 1000 pixels in flow equals
    // 500 points in UIKit for devices that has screenScale of 2. We need to scale the
    // transformMatrix down to the logical resolution before applying it to the layer of
    // PlatformView.
    transformMatrix = CATransform3DConcat(
      transformMatrix, .pixelsToPoints(devicePixelRatio: devicePixelRatio))

    // Reverse the offset of the clipView.
    // The clipView's frame includes the final translate of the final transform matrix.
    // Thus, this translate needs to be reversed so the platform view can layout at the correct
    // offset.
    //
    // Note that the transforms are not applied to the clipping paths because clipping paths happen
    // on the mask view, whose origin is always (0,0) to the `flutterView`.
    let origin = clipView.frame.origin
    transformMatrix = CATransform3DConcat(
      transformMatrix, CATransform3DMakeTranslation(-origin.x, -origin.y, 0))

    embeddedView.layer.transform = transformMatrix
  }

  /// Returns the blur filter for a backdrop filter mutation with `rect` and `blurSigmaX`, or nil if
  /// blur filters can't be applied or `rect` doesn't overlap `clipView`.
  ///
  /// The innermost of `pendingClipRRects` sets the filter's corners. A filter that is created
  /// consumes them.
  private func makeBlurFilter(
    rect: CGRect, blurSigmaX: Double, clipView: ChildClippingView, flutterView: UIView,
    devicePixelRatio: CGFloat, pendingClipRRects: inout [PendingRoundedRectClip]
  ) -> PlatformViewFilter? {
    if case .unsupported = blurSupport {
      return nil
    }
    // `filterRect` is in global coordinates. We need to convert to local space.
    let filterRect = rect.inPoints(devicePixelRatio: devicePixelRatio)
    // `filterRect` represents the rect that should be filtered inside the `flutterView`.
    // The `PlatformViewFilter` needs the frame inside the `clipView` that needs to be
    // filtered.
    let intersection = filterRect.intersection(clipView.frame)
    guard !intersection.isNull else {
      return nil
    }
    let frameInClipView = flutterView.convert(intersection, to: clipView)
    // sigma_x is arbitrarily chosen as the radius value because Quartz sets
    // sigma_x and sigma_y equal to each other. DlBlurImageFilter's Tile Mode
    // is not supported in Quartz's gaussianBlur CAFilter, so it is not used
    // to blur the PlatformView.
    let blurRadius = blurSigmaX
    let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))
    // The visual effect shouldn't swallow touches.
    // See: https://github.com/flutter/flutter/issues/191203
    visualEffectView.isUserInteractionEnabled = false

    // TODO(https://github.com/flutter/flutter/issues/179126)
    // If there are multiple clips, this uses the innermost to decide whether it's a rounded
    // superellipse. The assumption is that the innermost is the tightest.
    let innermostClip = pendingClipRRects.last
    let cornerRadius = innermostClip?.cornerRadius ?? 0
    let isRoundedSuperellipse = innermostClip?.isRoundedSuperellipse ?? false
    pendingClipRRects.removeAll()
    visualEffectView.layer.cornerRadius = cornerRadius
    visualEffectView.layer.cornerCurve = isRoundedSuperellipse ? .continuous : .circular
    visualEffectView.clipsToBounds = true

    guard let internals = visualEffectViewInternals(for: visualEffectView) else {
      return nil
    }
    return PlatformViewFilter(
      frame: frameInClipView,
      blurRadius: blurRadius,
      cornerRadius: cornerRadius,
      isRoundedSuperellipse: isRoundedSuperellipse,
      visualEffectView: visualEffectView,
      internals: internals)
  }

  /// Returns what blur filters modify in visual effect views like `visualEffectView`, or nil if
  /// blur filters can't be applied.
  ///
  /// Looks in `visualEffectView` the first time it's called, and updates `blurSupport`.
  private func visualEffectViewInternals(
    for visualEffectView: UIVisualEffectView
  ) -> VisualEffectViewInternals? {
    switch blurSupport {
    case .supported(let internals):
      return internals
    case .unsupported:
      return nil
    case .unknown:
      guard let internals = findVisualEffectViewInternals(visualEffectView) else {
        Logger.logError(
          "Apple's API for UIVisualEffectView changed. Update the implementation to access the "
            + "gaussianBlur CAFilter.")
        blurSupport = .unsupported
        return nil
      }
      blurSupport = .supported(internals)
      return internals
    }
  }

  /// Resets the anchor of `layer` to match the transform operation from flow.
  ///
  /// The position of `layer` is unchanged after resetting the anchor.
  private static func resetAnchor(_ layer: CALayer) {
    // Flow uses (0, 0) to apply transform matrix so we need to match that in Quartz.
    layer.anchorPoint = .zero
    layer.position = .zero
  }
}
