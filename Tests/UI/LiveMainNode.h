#import <Foundation/Foundation.h>

#import "TouchPath.h"

NS_ASSUME_NONNULL_BEGIN

/// A main node the app can join, with an empty board: it runs in the UI test's process, on a thread of its own.
@interface LiveMainNode : NSObject
/// What pairs an iPad with it; one with a list lets an iPad that isn't on it in only by `linkWithCode`.
@property(readonly) NSString *link;
/// One that lets everyone in, or only the devices on its list, as DaVinci's own does.
- (instancetype)initWithList:(BOOL)list;
/// What `davinci-node pair` shows: a pairing link with a new code, which lets one device in.
- (NSString *)linkWithCode;
/// As `davinci-node unpair` does, for every device on its list.
- (void)unpairAll;
/// While this is set the main node loads the board, and the app waits for it.
@property BOOL loads;
/// The red, green and blue of the pen the iPad draws with, as the main node has it; empty while there is none.
@property(readonly) NSArray<NSNumber *> *pen;
/// The colour, as `pen` has it, of each finished stroke on the main node.
@property(readonly) NSArray<NSArray<NSNumber *> *> *strokes;
/// Where each of them is on its board, as a CGPoint, in the same order.
@property(readonly) NSArray<NSValue *> *places;
/// How many things the iPad has selected with its lasso.
@property(readonly) NSUInteger selected;
/// Gives each iPad's board a green background.
- (void)makeBoardsGreen;
/// Starts again where only the other address that it has named leads to it, as for an iPad that has left the house.
- (void)moveAway;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
