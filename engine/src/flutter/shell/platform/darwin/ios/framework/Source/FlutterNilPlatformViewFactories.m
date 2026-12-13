// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#import "flutter/shell/platform/darwin/ios/framework/Source/FlutterNilPlatformViewFactories.h"

#import "flutter/shell/platform/darwin/common/framework/Headers/FlutterMacros.h"

FLUTTER_ASSERT_ARC

@implementation FlutterNilPlatformViewFactory

- (NSObject<FlutterPlatformView>*)createWithFrame:(CGRect)frame
                                   viewIdentifier:(int64_t)viewId
                                        arguments:(id _Nullable)args {
  return nil;
}

@end

/// A platform view whose `view` returns nil.
@interface FlutterNilViewPlatformView : NSObject <FlutterPlatformView>
@end

@implementation FlutterNilViewPlatformView

- (UIView*)view {
  return nil;
}

@end

@implementation FlutterNilViewPlatformViewFactory

- (NSObject<FlutterPlatformView>*)createWithFrame:(CGRect)frame
                                   viewIdentifier:(int64_t)viewId
                                        arguments:(id _Nullable)args {
  return [[FlutterNilViewPlatformView alloc] init];
}

@end
