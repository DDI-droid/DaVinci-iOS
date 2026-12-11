#import <XCTest/XCTest.h>

#include "session_scenarios.hpp"

// The board drawn by the core's renderer through the Metal device, on the simulator's GPU, with the library's shader
// files this test bundle ships as the app does.
@interface DrawingTests : XCTestCase
@end

@implementation DrawingTests

- (void)runScenario:(dvt::DrawingScenario)scenario {
    dvt::Checks checks;
    scenario(checks, [NSBundle bundleForClass:[DrawingTests class]].resourcePath.UTF8String);
    for (const std::string& failure : checks.failures) XCTFail(@"%s", failure.c_str());
}

- (void)testTheBoardDrawsAKnownSceneOverItsBackground {
    [self runScenario:dvt::the_board_draws_a_known_scene_over_its_background];
}

- (void)testTheBoardDrawsText {
    [self runScenario:dvt::the_board_draws_text];
}

- (void)testAStrokeTheNodeMakesIsDrawnOnTheIPad {
    [self runScenario:dvt::a_stroke_the_node_makes_is_drawn_on_the_ipad];
}

- (void)testAPencilStrokeIsDrawnAndTwoFingersPanIt {
    [self runScenario:dvt::a_pencil_stroke_is_drawn_and_two_fingers_pan_it];
}

@end
