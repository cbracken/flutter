// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIKit

/// Applies the frames, transforms, clips, opacity, and backdrop filters described by
/// `FlutterPlatformViewLayer`s to the views of platform views.
///
/// `FlutterPlatformViewsController` uses this class to composite platform views in `presentFrame:`.
///
/// This class is main-actor isolated, since it updates views.
@MainActor
@objc(FlutterPlatformViewCompositor)
final class PlatformViewCompositor: NSObject {

  /// The number of clipping mask views kept for reuse.
  private static let maskViewPoolCapacity = 5

  /// A rounded rect backdrop clip, which applies to the next backdrop filter.
  private struct PendingRoundedRectClip {
    var topLeftRadius: CGFloat
    var topRightRadius: CGFloat
    var bottomRightRadius: CGFloat
    var bottomLeftRadius: CGFloat
    var isRoundedSuperellipse: Bool
  }

  private let maskViewPool: FlutterClippingMaskViewPool = FlutterClippingMaskViewPool(
    capacity: PlatformViewCompositor.maskViewPoolCapacity)

  /// Whether blurred backdrop filters can be applied.
  ///
  /// Defaults to true, but becomes false if blurred backdrop filters cannot be applied.
  private var canApplyBlurBackdrop = true

  /// Composites the platform view described by `layer`.
  ///
  /// This method sets the frames of `platformView`'s root view (a `ChildClippingView`) and touch
  /// intercepting view, then applies the layer's mutators. It doesn't apply the mutators if
  /// `flutterView` is nil.
  ///
  /// It divides by `devicePixelRatio` to convert the layer from physical pixels to points.
  @objc(compositeLayer:forPlatformView:flutterView:devicePixelRatio:)
  func composite(
    _ layer: FlutterPlatformViewLayer,
    for platformView: FlutterPlatformViewInfo,
    flutterView: UIView?,
    devicePixelRatio: CGFloat
  ) {
    // TODO(https://github.com/flutter/flutter/issues/109700)
    let frame = CGRect(
      x: 0, y: 0, width: layer.size.width / devicePixelRatio,
      height: layer.size.height / devicePixelRatio)
    let touchInterceptor: UIView = platformView.touchInterceptor
    touchInterceptor.layer.transform = CATransform3DIdentity
    touchInterceptor.frame = frame
    touchInterceptor.alpha = 1

    // The frame of the clipping view should be the final bounding rect.
    // Because the translate matrix in the Mutator Stack also includes the offset, when we apply the
    // transforms matrix in `applyMutators(_:to:flutterView:devicePixelRatio:)`, we need to remember
    // to do a reverse translate.
    let rect = layer.boundingRect
    platformView.rootView.frame = CGRect(
      x: rect.origin.x / devicePixelRatio, y: rect.origin.y / devicePixelRatio,
      width: rect.size.width / devicePixelRatio, height: rect.size.height / devicePixelRatio)

    guard let flutterView else {
      return
    }
    applyMutators(
      layer.mutators, to: touchInterceptor, flutterView: flutterView,
      devicePixelRatio: devicePixelRatio)
  }

  /// Sets a clipping mask view from the pool on `clipView`, if it doesn't already have one.
  private func setMaskView(
    on clipView: UIView, flutterView: UIView, devicePixelRatio: CGFloat
  ) {
    assert(Thread.isMainThread)
    if clipView.mask != nil {
      return
    }
    let frame = CGRect(
      x: -clipView.frame.origin.x, y: -clipView.frame.origin.y,
      width: flutterView.bounds.width, height: flutterView.bounds.height)
    clipView.mask = maskViewPool.getMaskView(withFrame: frame, devicePixelRatio: devicePixelRatio)
  }

  /// Applies `mutators` to `embeddedView` and its superview, a `ChildClippingView`.
  ///
  /// Clips are applied to the `ChildClippingView` using a `FlutterClippingMaskView`. Transforms are
  /// applied to `embeddedView`.
  ///
  /// This method divides by `devicePixelRatio` to convert the transforms and the backdrop filter
  /// rect from physical pixels to points.
  private func applyMutators(
    _ mutators: [FlutterPlatformViewMutator],
    to embeddedView: UIView,
    flutterView: UIView,
    devicePixelRatio: CGFloat
  ) {
    resetAnchor(embeddedView.layer)
    guard let clipView = embeddedView.superview as? ChildClippingView else {
      assertionFailure("Platform views must be embedded in a ChildClippingView.")
      return
    }

    var transformMatrix = CATransform3DIdentity
    var blurFilters: [PlatformViewFilter] = []
    var pendingClipRRects: [PendingRoundedRectClip] = []

    assert(clipView.mask == nil || clipView.mask is FlutterClippingMaskView)
    if let mask = clipView.mask {
      if let maskView = mask as? FlutterClippingMaskView {
        maskViewPool.insertView(toPoolIfNeeded: maskView)
      }
      clipView.mask = nil
    }
    for mutator in mutators {
      switch mutator.type {
      case .transform:
        transformMatrix = CATransform3DConcat(mutator.transform, transformMatrix)
      case .clipRect:
        setMaskView(on: clipView, flutterView: flutterView, devicePixelRatio: devicePixelRatio)
        (clipView.mask as? FlutterClippingMaskView)?.clipRect(mutator.rect, matrix: transformMatrix)
      case .clipRoundedRect, .clipRoundedSuperellipse:
        setMaskView(on: clipView, flutterView: flutterView, devicePixelRatio: devicePixelRatio)
        (clipView.mask as? FlutterClippingMaskView)?.clipRRect(
          mutator.rect, radii: mutator.cornerRadii, matrix: transformMatrix)
      case .clipPath:
        setMaskView(on: clipView, flutterView: flutterView, devicePixelRatio: devicePixelRatio)
        (clipView.mask as? FlutterClippingMaskView)?.clipPath(
          mutator.path, matrix: transformMatrix)
      case .opacity:
        embeddedView.alpha = mutator.opacity * embeddedView.alpha
      case .backdropFilter:
        if !canApplyBlurBackdrop {
          break
        }
        // `filterRect` is in global coordinates. We need to convert to local space.
        let filterRect = mutator.rect.applying(
          CGAffineTransform(scaleX: 1 / devicePixelRatio, y: 1 / devicePixelRatio))
        // `filterRect` represents the rect that should be filtered inside the `flutterView`.
        // The `PlatformViewFilter` needs the frame inside the `clipView` that needs to be
        // filtered.
        let intersection = filterRect.intersection(clipView.frame)
        if intersection.isNull {
          break
        }
        let frameInClipView = flutterView.convert(intersection, to: clipView)
        // sigma_x is arbitrarily chosen as the radius value because Quartz sets
        // sigma_x and sigma_y equal to each other. DlBlurImageFilter's Tile Mode
        // is not supported in Quartz's gaussianBlur CAFilter, so it is not used
        // to blur the PlatformView.
        let blurRadius = mutator.blurSigmaX
        let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))
        // The visual effect shouldn't swallow touches.
        // See: https://github.com/flutter/flutter/issues/191203
        visualEffectView.isUserInteractionEnabled = false

        // TODO(https://github.com/flutter/flutter/issues/179126)
        var cornerRadius: CGFloat = 0.0
        var isRoundedSuperellipse = false
        // If there's multiple clips, this uses the innermost to decide if its
        // rse or not. The assumption being the innermost will be the tightest
        if let innermostClip = pendingClipRRects.last {
          cornerRadius = innermostClip.topLeftRadius
          isRoundedSuperellipse = innermostClip.isRoundedSuperellipse
          pendingClipRRects.removeAll()
        }
        visualEffectView.layer.cornerRadius = cornerRadius
        visualEffectView.layer.cornerCurve = isRoundedSuperellipse ? .continuous : .circular
        visualEffectView.clipsToBounds = true

        let filter: PlatformViewFilter? = PlatformViewFilter(
          frame: frameInClipView,
          blurRadius: blurRadius,
          cornerRadius: cornerRadius,
          isRoundedSuperellipse: isRoundedSuperellipse,
          visualEffectView: visualEffectView)
        if let filter {
          blurFilters.append(filter)
        } else {
          canApplyBlurBackdrop = false
        }
      case .backdropClipRect:
        // The frame already handles cropping into the rect so this can
        // no-op
        break
      case .backdropClipRoundedRect, .backdropClipRoundedSuperellipse:
        let radii = mutator.cornerRadii
        pendingClipRRects.append(
          PendingRoundedRectClip(
            topLeftRadius: radii.topLeft.width,
            topRightRadius: radii.topRight.width,
            bottomRightRadius: radii.bottomRight.width,
            bottomLeftRadius: radii.bottomLeft.width,
            isRoundedSuperellipse: mutator.type == .backdropClipRoundedSuperellipse))
      case .backdropClipPath:
        // TODO(https://github.com/flutter/flutter/issues/179127)
        break
      @unknown default:
        break
      }
    }

    if canApplyBlurBackdrop {
      clipView.applyBlurBackdropFilters(blurFilters)
    }

    // The UIKit frame is set based on the logical resolution (points) instead of physical.
    // (https://developer.apple.com/library/archive/documentation/DeviceInformation/Reference/iOSDeviceCompatibility/Displays/Displays.html).
    // However, flow is based on the physical resolution. For example, 1000 pixels in flow equals
    // 500 points in UIKit for devices that has screenScale of 2. We need to scale the
    // transformMatrix down to the logical resolution before applying it to the layer of
    // PlatformView.
    let pointScale = 1.0 / devicePixelRatio
    transformMatrix = CATransform3DConcat(
      transformMatrix, CATransform3DMakeScale(pointScale, pointScale, 1))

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

  /// Resets the anchor of `layer` to match the transform operation from flow.
  ///
  /// The position of `layer` is unchanged after resetting the anchor.
  private func resetAnchor(_ layer: CALayer) {
    // Flow uses (0, 0) to apply transform matrix so we need to match that in Quartz.
    layer.anchorPoint = .zero
    layer.position = .zero
  }
}
