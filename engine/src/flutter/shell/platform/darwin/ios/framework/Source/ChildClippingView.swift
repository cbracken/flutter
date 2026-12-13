// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIKit

/// The root view of a platform view, which clips the platform view to its bounds and displays its
/// backdrop filters.
@objc(ChildClippingView)
final class ChildClippingView: UIView {

  /// The views that display the filters applied by the last call to `applyBlurBackdropFilters(_:)`,
  /// in the same order.
  @objc private(set) var backdropFilterSubviews: [UIVisualEffectView] = []

  // This view's frame is the bounding rect of the platform view. Only hit test and consume touches
  // inside the embedded platform view, which may be smaller if it's rotated.
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    subviews.contains { $0.point(inside: convert(point, to: $0), with: event) }
  }

  // This view only positions and clips the platform view, so it never takes a touch itself.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let view = super.hitTest(point, with: event)
    return view === self ? nil : view
  }

  /// Applies `filters` as blur backdrop filters to this view, reusing the views of the previous
  /// filters where possible.
  func applyBlurBackdropFilters(_ filters: [PlatformViewFilter]) {
    for (index, filter) in filters.enumerated() {
      if index < backdropFilterSubviews.count {
        filter.updateVisualEffectView(backdropFilterSubviews[index])
      } else {
        let backdropFilterView = filter.backdropFilterView
        addSubview(backdropFilterView)
        backdropFilterSubviews.append(backdropFilterView)
      }
    }
    while backdropFilterSubviews.count > filters.count {
      backdropFilterSubviews.removeLast().removeFromSuperview()
    }
  }
}
