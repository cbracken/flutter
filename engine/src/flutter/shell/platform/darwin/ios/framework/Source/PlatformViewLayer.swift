// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import QuartzCore

/// A mutation to apply to a platform view, such as a clip, a transform, or an opacity.
///
/// This enum holds the same information as `flutter::Mutator`, using Core Graphics and Core
/// Animation types in place of engine types. It is modelled on `FlutterPlatformViewMutation` in the
/// embedder API.
///
/// This also adds the mutations supported on iOS but not yet in the embedder API: clip path, clip
/// rounded superellipse, backdrop filter, and the backdrop clips.
///
/// Rects, paths, and transforms are in physical pixels.
enum PlatformViewMutation {
  /// Multiplies the opacity of the platform view by the given opacity.
  case opacity(Double)

  /// Clips the platform view to a rect.
  case clipRect(CGRect)

  /// Clips the platform view to a rounded rect with the given bounds and corner radii.
  case clipRoundedRect(CGRect, radii: FlutterPlatformViewCornerRadii)

  /// Clips the platform view to a rounded superellipse with the given bounds and corner radii.
  case clipRoundedSuperellipse(CGRect, radii: FlutterPlatformViewCornerRadii)

  /// Clips the platform view to a path.
  case clipPath(CGPath)

  /// Applies a transform to the platform view.
  case transform(CATransform3D)

  /// Blurs the area of the platform view within `rect` with a Gaussian blur.
  case backdropFilter(rect: CGRect, blurSigmaX: Double, blurSigmaY: Double)

  /// Clips the next backdrop filter to a rect.
  case backdropClipRect(CGRect)

  /// Clips the next backdrop filter to a rounded rect with the given bounds and corner radii.
  case backdropClipRoundedRect(CGRect, radii: FlutterPlatformViewCornerRadii)

  /// Clips the next backdrop filter to a rounded superellipse with the given bounds and corner
  /// radii.
  case backdropClipRoundedSuperellipse(CGRect, radii: FlutterPlatformViewCornerRadii)

  /// Clips the next backdrop filter to a path.
  case backdropClipPath(CGPath)
}

// `CGPath` isn't `Sendable`, but the paths in mutations are never mutated once they're created.
extension PlatformViewMutation: @unchecked Sendable {}

extension PlatformViewMutation: Equatable {
  static func == (lhs: Self, rhs: Self) -> Bool {
    switch (lhs, rhs) {
    case (.opacity(let lhs), .opacity(let rhs)):
      return lhs == rhs
    case (.clipRect(let lhs), .clipRect(let rhs)),
      (.backdropClipRect(let lhs), .backdropClipRect(let rhs)):
      return lhs == rhs
    case (.clipRoundedRect(let lhs, let lhsRadii), .clipRoundedRect(let rhs, let rhsRadii)),
      (
        .clipRoundedSuperellipse(let lhs, let lhsRadii),
        .clipRoundedSuperellipse(let rhs, let rhsRadii)
      ),
      (
        .backdropClipRoundedRect(let lhs, let lhsRadii),
        .backdropClipRoundedRect(let rhs, let rhsRadii)
      ),
      (
        .backdropClipRoundedSuperellipse(let lhs, let lhsRadii),
        .backdropClipRoundedSuperellipse(let rhs, let rhsRadii)
      ):
      return lhs == rhs && lhsRadii.isEqual(to: rhsRadii)
    case (.clipPath(let lhs), .clipPath(let rhs)),
      (.backdropClipPath(let lhs), .backdropClipPath(let rhs)):
      return lhs == rhs
    case (.transform(let lhs), .transform(let rhs)):
      return CATransform3DEqualToTransform(lhs, rhs)
    case (
      .backdropFilter(let lhsRect, let lhsSigmaX, let lhsSigmaY),
      .backdropFilter(let rhsRect, let rhsSigmaX, let rhsSigmaY)
    ):
      return lhsRect == rhsRect && lhsSigmaX == rhsSigmaX && lhsSigmaY == rhsSigmaY
    default:
      return false
    }
  }
}

/// An Objective-C wrapper for a `PlatformViewMutation`.
///
/// Swift enums with associated values aren't visible to Objective-C, so the Objective-C++ code that
/// converts a `flutter::MutatorsStack` creates mutations with this class's factory methods.
///
/// Instances are created on the raster thread and read on the platform thread. They're immutable.
@objc(FlutterPlatformViewMutationInfo)
final class PlatformViewMutationInfo: NSObject, Sendable {

  let mutation: PlatformViewMutation

  /// The path to clip to.
  ///
  /// This is only set for clip path and backdrop clip path mutations, and is nil for all others.
  @objc var path: CGPath? {
    switch mutation {
    case .clipPath(let path), .backdropClipPath(let path):
      return path
    default:
      return nil
    }
  }

  init(_ mutation: PlatformViewMutation) {
    self.mutation = mutation
  }

  override func isEqual(_ object: Any?) -> Bool {
    guard let other = object as? PlatformViewMutationInfo else {
      return false
    }
    return self === other || mutation == other.mutation
  }

  override var hash: Int {
    // Only the kind of mutation is hashed. Equal mutations are always the same kind, so they have
    // equal hashes.
    switch mutation {
    case .opacity: 0
    case .clipRect: 1
    case .clipRoundedRect: 2
    case .clipRoundedSuperellipse: 3
    case .clipPath: 4
    case .transform: 5
    case .backdropFilter: 6
    case .backdropClipRect: 7
    case .backdropClipRoundedRect: 8
    case .backdropClipRoundedSuperellipse: 9
    case .backdropClipPath: 10
    }
  }
}

// MARK: - Objective-C factory methods

extension PlatformViewMutationInfo {

  @objc(mutationWithOpacity:)
  static func mutation(withOpacity opacity: Double) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.opacity(opacity))
  }

  @objc(mutationWithClipRect:)
  static func mutation(withClipRect rect: CGRect) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.clipRect(rect))
  }

  @objc(mutationWithClipRoundedRect:radii:)
  static func mutation(
    withClipRoundedRect rect: CGRect, radii: FlutterPlatformViewCornerRadii
  ) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.clipRoundedRect(rect, radii: radii))
  }

  @objc(mutationWithClipRoundedSuperellipse:radii:)
  static func mutation(
    withClipRoundedSuperellipse rect: CGRect, radii: FlutterPlatformViewCornerRadii
  ) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.clipRoundedSuperellipse(rect, radii: radii))
  }

  @objc(mutationWithClipPath:)
  static func mutation(withClipPath path: CGPath) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.clipPath(path))
  }

  @objc(mutationWithTransform:)
  static func mutation(withTransform transform: CATransform3D) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.transform(transform))
  }

  @objc(mutationWithBackdropFilterRect:blurSigmaX:blurSigmaY:)
  static func mutation(
    withBackdropFilterRect rect: CGRect, blurSigmaX: Double, blurSigmaY: Double
  ) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(
      .backdropFilter(rect: rect, blurSigmaX: blurSigmaX, blurSigmaY: blurSigmaY))
  }

  @objc(mutationWithBackdropClipRect:)
  static func mutation(withBackdropClipRect rect: CGRect) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.backdropClipRect(rect))
  }

  @objc(mutationWithBackdropClipRoundedRect:radii:)
  static func mutation(
    withBackdropClipRoundedRect rect: CGRect, radii: FlutterPlatformViewCornerRadii
  ) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.backdropClipRoundedRect(rect, radii: radii))
  }

  @objc(mutationWithBackdropClipRoundedSuperellipse:radii:)
  static func mutation(
    withBackdropClipRoundedSuperellipse rect: CGRect, radii: FlutterPlatformViewCornerRadii
  ) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.backdropClipRoundedSuperellipse(rect, radii: radii))
  }

  @objc(mutationWithBackdropClipPath:)
  static func mutation(withBackdropClipPath path: CGPath) -> PlatformViewMutationInfo {
    PlatformViewMutationInfo(.backdropClipPath(path))
  }
}

/// The position, size, and mutations of a platform view in a frame.
///
/// This class holds the same information as `flutter::EmbeddedViewParams`, using Core Graphics
/// types in place of engine types. It is modelled on a `FlutterLayer` which in the embedder API,
/// contains a `FlutterPlatformView`.
///
/// Instances are created on the raster thread and read on the platform thread. They're immutable.
@objc(FlutterPlatformViewLayer)
final class PlatformViewLayer: NSObject, Sendable {

  /// The ID of the platform view.
  @objc let viewId: Int64

  /// The bounding rect of the platform view once its transforms have been applied, in physical
  /// pixels.
  @objc let boundingRect: CGRect

  /// The size of the platform view before its transforms are applied, scaled by the device pixel
  /// ratio.
  @objc let size: CGSize

  /// The mutations to apply to the platform view.
  ///
  /// These are ordered outermost first. The outermost mutation is the one furthest from the
  /// platform view in the layer tree.
  let mutations: [PlatformViewMutation]

  /// `mutations`, wrapped for Objective-C.
  @objc(mutations) var mutationInfos: [PlatformViewMutationInfo] {
    mutations.map(PlatformViewMutationInfo.init)
  }

  init(viewId: Int64, boundingRect: CGRect, size: CGSize, mutations: [PlatformViewMutation]) {
    self.viewId = viewId
    self.boundingRect = boundingRect
    self.size = size
    self.mutations = mutations
  }

  /// Creates a layer from mutations that Objective-C wrapped.
  @objc(initWithViewId:boundingRect:size:mutations:)
  convenience init(
    viewId: Int64, boundingRect: CGRect, size: CGSize, mutationInfos: [PlatformViewMutationInfo]
  ) {
    self.init(
      viewId: viewId, boundingRect: boundingRect, size: size,
      mutations: mutationInfos.map(\.mutation))
  }

  override func isEqual(_ object: Any?) -> Bool {
    guard let other = object as? PlatformViewLayer else {
      return false
    }
    return self === other
      || (viewId == other.viewId && boundingRect == other.boundingRect && size == other.size
        && mutations == other.mutations)
  }

  override var hash: Int {
    var hasher = Hasher()
    hasher.combine(viewId)
    hasher.combine(size.width)
    hasher.combine(size.height)
    hasher.combine(mutations.count)
    return hasher.finalize()
  }
}

extension FlutterPlatformViewCornerRadii {
  /// Whether all four corners of `self` and `other` have the same radii.
  fileprivate func isEqual(to other: FlutterPlatformViewCornerRadii) -> Bool {
    topLeft == other.topLeft && topRight == other.topRight && bottomRight == other.bottomRight
      && bottomLeft == other.bottomLeft
  }
}
