#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One finger touches the first of these screen points, goes along the rest and lifts; false when XCTest doesn't get it done.
FOUNDATION_EXPORT BOOL drawWithOneFinger(NSArray<NSValue *> *points);

NS_ASSUME_NONNULL_END
