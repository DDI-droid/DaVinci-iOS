#import "TouchPath.h"

#import <UIKit/UIKit.h>
#import <XCTest/XCTest.h>

// XCTest's own calls, as WebDriverAgent makes them: its public ones move a finger in a straight line only.
@interface NSObject (XCTestTouches)
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(NSTimeInterval)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(NSTimeInterval)offset;
- (void)liftUpAtOffset:(NSTimeInterval)offset;
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(NSInteger)orientation;
- (void)addPointerEventPath:(id)path;
- (id)eventSynthesizer;
- (void)synthesizeEvent:(id)event completion:(void (^)(BOOL done, NSError *_Nullable problem))completion;
@end

static const NSTimeInterval kBetweenPoints = 0.02, kLongest = 30;

BOOL drawWithOneFinger(NSArray<NSValue *> *points) {
    NSTimeInterval at = 0;
    id path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:points.firstObject.CGPointValue offset:at];
    for (NSValue *point in points) {
        at += kBetweenPoints;
        [path moveToPoint:point.CGPointValue atOffset:at];
    }
    [path liftUpAtOffset:at + kBetweenPoints];
    id touch = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"draw" interfaceOrientation:UIInterfaceOrientationPortrait];
    [touch addPointerEventPath:path];

    XCTestExpectation *lifted = [[XCTestExpectation alloc] initWithDescription:@"the finger lifts"];
    __block BOOL drawn = NO;
    [[XCUIDevice.sharedDevice eventSynthesizer] synthesizeEvent:touch completion:^(BOOL done, NSError *problem) {
        if (problem) NSLog(@"no touch along the path: %@", problem);
        drawn = done && !problem;
        [lifted fulfill];
    }];
    return [XCTWaiter waitForExpectations:@[lifted] timeout:kLongest] == XCTWaiterResultCompleted && drawn;
}
