// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import UIKit

/// The views that make up an embedded platform view. These consist of the plugin-provided view,
/// the touch interceptor wrapper view, and the clipping view at the root of the hierarchy.
struct PlatformViewInfo {
  /// The platform view created by the plugin's factory.
  ///
  /// Nothing reads this. It keeps the plugin's object alive as long as its view.
  let view: any FlutterPlatformView

  /// The view that wraps `view.view()` and intercepts its touches.
  let touchInterceptor: TouchInterceptingView

  /// The view at the root of the platform view's hierarchy, which clips it.
  let rootView: UIView
}
