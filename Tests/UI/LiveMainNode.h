#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A main node the app can join, with an empty board: it runs in the UI test's process, on a thread of its own.
@interface LiveMainNode : NSObject
/// What pairs an iPad with it.
@property(readonly) NSString *link;
/// The red, green and blue of the pen the iPad draws with, as the main node has it; empty while there is none.
@property(readonly) NSArray<NSNumber *> *pen;
/// The colour, as `pen` has it, of each finished stroke on the main node.
@property(readonly) NSArray<NSArray<NSNumber *> *> *strokes;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
