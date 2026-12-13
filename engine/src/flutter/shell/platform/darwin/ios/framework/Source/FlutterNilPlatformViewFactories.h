// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef FLUTTER_SHELL_PLATFORM_DARWIN_IOS_FRAMEWORK_SOURCE_FLUTTERNILPLATFORMVIEWFACTORIES_H_
#define FLUTTER_SHELL_PLATFORM_DARWIN_IOS_FRAMEWORK_SOURCE_FLUTTERNILPLATFORMVIEWFACTORIES_H_

#import <Foundation/Foundation.h>

#import "flutter/shell/platform/darwin/ios/framework/Headers/FlutterPlatformViews.h"

// Platform view factories that return nil where the protocols require an object, as some plugins
// do. Swift can't implement these, since it imports the return types as nonnull.

NS_ASSUME_NONNULL_BEGIN

/// A factory whose `createWithFrame:viewIdentifier:arguments:` returns nil.
NS_SWIFT_NAME(NilPlatformViewFactory)
@interface FlutterNilPlatformViewFactory : NSObject <FlutterPlatformViewFactory>
@end

/// A factory that creates platform views whose `view` returns nil.
NS_SWIFT_NAME(NilViewPlatformViewFactory)
@interface FlutterNilViewPlatformViewFactory : NSObject <FlutterPlatformViewFactory>
@end

NS_ASSUME_NONNULL_END

#endif  // FLUTTER_SHELL_PLATFORM_DARWIN_IOS_FRAMEWORK_SOURCE_FLUTTERNILPLATFORMVIEWFACTORIES_H_
