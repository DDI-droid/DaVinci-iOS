#import <XCTest/XCTest.h>

#include "session_scenarios.hpp"

// Each test runs one scenario of the iPad's board session against a node in this process.
@interface SessionTests : XCTestCase
- (void)testInputWaitsForTheViewerAndCarriesTheStepOnScreen {
    [self runScenario:dvt::input_waits_for_the_viewer_and_carries_the_step_on_screen];
}

- (void)testAPencilStrokeBecomesInkOnTheNode {
    [self runScenario:dvt::a_pencil_stroke_becomes_ink_on_the_node];
}

- (void)testTwoFingersPanAndZoomTheView {
    [self runScenario:dvt::two_fingers_pan_and_zoom_the_view];
}

- (void)testTheViewSizeReachesTheViewerElement {
    [self runScenario:dvt::the_view_size_reaches_the_viewer_element];
}

@end

@implementation SessionTests

- (void)runScenario:(dvt::Scenario)scenario {
    dvt::Checks checks;
    scenario(checks);
    for (const std::string& failure : checks.failures) XCTFail(@"%s", failure.c_str());
}

- (void)testJoinsAndSyncsBothWays {
    [self runScenario:dvt::joins_and_syncs_both_ways];
}

- (void)testReconnectsAfterTheLinkDrops {
    [self runScenario:dvt::reconnects_after_the_link_drops];
}

- (void)testWaitsForANodeThatIsNotUpYet {
    [self runScenario:dvt::waits_for_a_node_that_is_not_up_yet];
}

- (void)testSuspendClosesTheLinkAndResumeCatchesUp {
    [self runScenario:dvt::suspend_closes_the_link_and_resume_catches_up];
}

- (void)testARelaunchSendsChangesMadeOffline {
    [self runScenario:dvt::a_relaunch_sends_changes_made_offline];
}

- (void)testAReinstallKeepsTheDeviceNumber {
    [self runScenario:dvt::a_reinstall_keeps_the_device_number];
}

- (void)testAFolderOfAnotherKeyStartsOver {
    [self runScenario:dvt::a_folder_of_another_key_starts_over];
}

- (void)testALinkCarriesBytesBothWaysAndEndsWithItsPeer {
    [self runScenario:dvt::a_link_carries_bytes_both_ways_and_ends_with_its_peer];
}

- (void)testAPathCountsAsGoneOnlyAfterItsGrace {
    [self runScenario:dvt::a_path_counts_as_gone_only_after_its_grace];
}

- (void)testInputWaitsForTheViewerAndCarriesTheStepOnScreen {
    [self runScenario:dvt::input_waits_for_the_viewer_and_carries_the_step_on_screen];
}

- (void)testAPencilStrokeBecomesInkOnTheNode {
    [self runScenario:dvt::a_pencil_stroke_becomes_ink_on_the_node];
}

- (void)testTwoFingersPanAndZoomTheView {
    [self runScenario:dvt::two_fingers_pan_and_zoom_the_view];
}

- (void)testTheViewSizeReachesTheViewerElement {
    [self runScenario:dvt::the_view_size_reaches_the_viewer_element];
}

@end
