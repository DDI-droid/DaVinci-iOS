#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// A main node the app can join, with an empty board: it runs in the UI test's process, on a thread of its own.
@interface LiveMainNode : NSObject
/// The folder has the scene's shaders, without which the app draws nothing.
- (instancetype)initWithShaders:(NSString *)folder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/// What pairs an iPad with it.
@property(readonly) NSString *link;
/// The colours of the finished strokes it has, oldest first.
@property(readonly) NSArray<UIColor *> *strokes;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
