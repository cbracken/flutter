// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Testing
import UIKit

@testable import InternalFlutterSwift

/// Returns a filter for `visualEffectView`, with a 10×10 frame and a blur radius of 5, or nil if
/// the internals of `visualEffectView` can't be found.
@MainActor
private func makeFilter(visualEffectView: UIVisualEffectView) -> PlatformViewFilter? {
  guard let internals = VisualEffectViewInternals(of: visualEffectView) else {
    return nil
  }
  return PlatformViewFilter(
    frame: CGRect(x: 0, y: 0, width: 10, height: 10), blurRadius: 5, cornerRadius: 0,
    isRoundedSuperellipse: false, visualEffectView: visualEffectView, internals: internals)
}

/// Whether `view`'s class name ends with `suffix`.
private func classNameOf(_ view: UIView, hasSuffix suffix: String) -> Bool {
  NSStringFromClass(type(of: view)).hasSuffix(suffix)
}

/// Tests that `VisualEffectViewInternals` finds what blur filters modify in a `UIVisualEffectView`,
/// and fails when that has changed in `UIVisualEffectView`'s private implementation.
@MainActor
struct VisualEffectViewInternalsTests {

  /// Verifies that the internals of a standard `UIVisualEffectView` are found.
  @Test func findsTheInternalsOfABlurEffectView() throws {
    let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))

    let internals = try #require(VisualEffectViewInternals(of: visualEffectView))

    let subviews = visualEffectView.subviews
    #expect(classNameOf(subviews[internals.backdropViewIndex], hasSuffix: "BackdropView"))
    #expect(
      classNameOf(subviews[internals.visualEffectSubviewIndex], hasSuffix: "VisualEffectSubview"))
    #expect((internals.gaussianBlurFilter.value(forKey: "name") as? String) == "gaussianBlur")
  }

  /// Verifies that no internals are found in a `UIVisualEffectView` with no blur effect.
  @Test func failsWithoutABlurEffect() {
    #expect(VisualEffectViewInternals(of: UIVisualEffectView()) == nil)
  }

  /// Verifies that no internals are found if the backdrop view has no `gaussianBlur` filter.
  @Test func failsWithoutAGaussianBlurFilter() throws {
    let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))
    try #require(
      setGaussianBlurFilterValue("notGaussianBlur", forKey: "name", in: visualEffectView))

    #expect(VisualEffectViewInternals(of: visualEffectView) == nil)
  }

  /// Verifies that no internals are found if the `gaussianBlur` filter's input radius isn't a
  /// number.
  @Test func failsIfTheInputRadiusIsNotANumber() throws {
    let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))
    try #require(
      setGaussianBlurFilterValue("invalidInputRadius", forKey: "inputRadius", in: visualEffectView))

    #expect(VisualEffectViewInternals(of: visualEffectView) == nil)
  }

  /// Sets `value` for `key` on the `gaussianBlur` filter of `visualEffectView`'s backdrop view, and
  /// returns whether the filter was found.
  private func setGaussianBlurFilterValue(
    _ value: String, forKey key: String, in visualEffectView: UIVisualEffectView
  ) -> Bool {
    guard
      let backdropView = visualEffectView.subviews.first(where: {
        classNameOf($0, hasSuffix: "BackdropView")
      }),
      let gaussianBlur = backdropView.layer.filters?.compactMap({ $0 as? NSObject }).first(where: {
        ($0.value(forKey: "name") as? String) == "gaussianBlur"
      })
    else {
      return false
    }
    gaussianBlur.setValue(value, forKey: key)
    return true
  }
}

@MainActor
struct PlatformViewFilterTests {

  /// Verifies that the filter clears the background colour of the visual effect subview, and
  /// doesn't keep the `UIVisualEffectView` alive.
  @Test func backdropFilterVisualEffectSubviewBackgroundColor() throws {
    weak var weakVisualEffectView: UIVisualEffectView?

    try autoreleasepool {
      let visualEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .light))
      weakVisualEffectView = visualEffectView
      let filter = try #require(makeFilter(visualEffectView: visualEffectView))
      var visualEffectSubviewBackgroundColor: CGColor?
      for view in filter.backdropFilterView.subviews
      where classNameOf(view, hasSuffix: "VisualEffectSubview") {
        visualEffectSubviewBackgroundColor = view.layer.backgroundColor
      }
      #expect(visualEffectSubviewBackgroundColor == UIColor.clear.cgColor)
    }
    #expect(weakVisualEffectView == nil)
  }
}
