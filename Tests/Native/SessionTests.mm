#import <XCTest/XCTest.h>

#include "scenarios.hpp"

// Each test runs one scenario of the iPad's board session against a main node in this process.
@interface SessionTests : XCTestCase
@end

@implementation SessionTests

- (void)runScenario:(dvt::Scenario)scenario {
    dvt::Checks checks;
    checks.resources = [NSBundle bundleForClass:[SessionTests class]].resourcePath.UTF8String;
    scenario(checks);
    for (const std::string& failure : checks.failures) XCTFail(@"%s", failure.c_str());
}

- (void)testNearViewFollowsTheSessionBoard {
    [self runScenario:dvt::near_view_follows_the_session_board];
}

- (void)testJoinsAsAnIPadWithItsCommit {
    [self runScenario:dvt::joins_as_an_ipad_with_its_commit];
}

- (void)testARelaunchWithTheSameKeyIsTheSameMachine {
    [self runScenario:dvt::a_relaunch_with_the_same_key_is_the_same_machine];
}

- (void)testARelaunchStartsWithNothingSelected {
    [self runScenario:dvt::a_relaunch_starts_with_nothing_selected];
}

- (void)testMakesItsPartsOnceUnderItsMachineEntity {
    [self runScenario:dvt::makes_its_parts_once_under_its_machine_entity];
}

- (void)testATapReachesTheMainNodeOnceAndOnlyFromAnEntityWiredToIt {
    [self runScenario:dvt::a_tap_reaches_the_main_node_once_and_only_from_an_entity_wired_to_it];
}

- (void)testAWiredTapStillArrivesOnceAfterTheBackgroundAndOnAnotherBoard {
    [self runScenario:dvt::a_wired_tap_still_arrives_once_after_the_background_and_on_another_board];
}

- (void)testAPencilStrokeOverAnImageReachesTheMainNodeLiveAndFinished {
    [self runScenario:dvt::a_pencil_stroke_over_an_image_reaches_the_main_node_live_and_finished];
}

- (void)testAPencilStrokeOnTheEmptyBoardReachesTheMainNodeLiveAndFinished {
    [self runScenario:dvt::a_pencil_stroke_on_the_empty_board_reaches_the_main_node_live_and_finished];
}

- (void)testThePalettesToolIsUsedAndKeptOnce {
    [self runScenario:dvt::the_palettes_tool_is_used_and_kept_once];
}

- (void)testALassoPickedAgainLooksAsCodeMadeIt {
    [self runScenario:dvt::a_lasso_picked_again_looks_as_code_made_it];
}

- (void)testErasersEraseOnTheBoard {
    [self runScenario:dvt::erasers_erase_on_the_board];
}

- (void)testTwoFingersPanAndZoomTheView {
    [self runScenario:dvt::two_fingers_pan_and_zoom_the_view];
}

- (void)testInkTextAndAnImageFromTheMainNodeArrive {
    [self runScenario:dvt::ink_text_and_an_image_from_the_main_node_arrive];
}

- (void)testSuspendsOnceTheMainNodeHasSavedEverythingAndResumes {
    [self runScenario:dvt::suspends_once_the_main_node_has_saved_everything_and_resumes];
}

- (void)testAStrokeThatEndsWhileSuspendedLetsTheNextOneDraw {
    [self runScenario:dvt::a_stroke_that_ends_while_suspended_lets_the_next_one_draw];
}

- (void)testAMainNodeThatAnswersNothingIsReportedOnceAndJoinedWhenItComes {
    [self runScenario:dvt::a_main_node_that_answers_nothing_is_reported_once_and_joined_when_it_comes];
}

- (void)testAMainNodeWithAnotherKeyIsRefused {
    [self runScenario:dvt::a_main_node_with_another_key_is_refused];
}

- (void)testAMainNodeFoundAtANewAddressIsTheSameBoard {
    [self runScenario:dvt::a_main_node_found_at_a_new_address_is_the_same_board];
}

- (void)testAnotherBoardOpensAtTheAddressInUseWhenTheKnownOneIsDead {
    [self runScenario:dvt::another_board_opens_at_the_address_in_use_when_the_known_one_is_dead];
}

- (void)testTheNextLaunchFindsTheClusterAtEveryAddressItNamed {
    [self runScenario:dvt::the_next_launch_finds_the_cluster_at_every_address_it_named];
}

- (void)testTheClusterIsFoundAtAnAddressThatItNamesWhileJoined {
    [self runScenario:dvt::the_cluster_is_found_at_an_address_that_it_names_while_joined];
}

- (void)testAMainNodeIsFoundAgainWhereItWasFoundBefore {
    [self runScenario:dvt::a_main_node_is_found_again_where_it_was_found_before];
}

- (void)testFromOutsideABoardIsDialedOnlyWhereTheRouterHasIt {
    [self runScenario:dvt::from_outside_a_board_is_dialed_only_where_the_router_has_it];
}

- (void)testAStoppedMainNodeIsNoticedWithTheAppsOwnTimers {
    [self runScenario:dvt::a_stopped_main_node_is_noticed_with_the_apps_own_timers];
}

- (void)testInputWaitsForTheViewAndCarriesTheStepOnScreen {
    [self runScenario:dvt::input_waits_for_the_view_and_carries_the_step_on_screen];
}

- (void)testPointersAreNeverReusedAcrossLaunches {
    [self runScenario:dvt::pointers_are_never_reused_across_launches];
}

- (void)testAKeyIsReadBackAndNamedByItsHash {
    [self runScenario:dvt::a_key_is_read_back_and_named_by_its_hash];
}

- (void)testAnAgentsSystemFromTheMainNodeMovesSomethingHere {
    [self runScenario:dvt::an_agents_system_from_the_main_node_moves_something_here];
}

- (void)testAnAgentsSystemThatIsTakenAwayStopsHere {
    [self runScenario:dvt::an_agents_system_that_is_taken_away_stops_here];
}

- (void)testWhatAnAgentsSystemMovesGoesOnFromWhereItWasWhenTheAppIsBack {
    [self runScenario:dvt::what_an_agents_system_moves_goes_on_from_where_it_was_when_the_app_is_back];
}

- (void)testLeavingWaitsOnlyForWhatWasChangedBefore {
    [self runScenario:dvt::leaving_waits_only_for_what_was_changed_before];
}

- (void)testALinksCodeLetsTheIPadInOnceAndIsThenForgotten {
    [self runScenario:dvt::a_links_code_lets_the_ipad_in_once_and_is_then_forgotten];
}

- (void)testANewIPadShowsTheCodeOnItsFirstConnection {
    [self runScenario:dvt::a_new_ipad_shows_the_code_on_its_first_connection];
}

- (void)testTurnedAwayItSaysHowToPairAndTriesOnUntilItIsLetIn {
    [self runScenario:dvt::turned_away_it_says_how_to_pair_and_tries_on_until_it_is_let_in];
}

- (void)testTakenOffTheListANewCodeLetsItInAgain {
    [self runScenario:dvt::taken_off_the_list_a_new_code_lets_it_in_again];
}

- (void)testTakenOffInTheBackgroundTheCodeItComesBackWithLetsItIn {
    [self runScenario:dvt::taken_off_in_the_background_the_code_it_comes_back_with_lets_it_in];
}

- (void)testANewCodeWhileItIsStillPairedLosesNothing {
    [self runScenario:dvt::a_new_code_while_it_is_still_paired_loses_nothing];
}

- (void)testDrawsWhatTheMainNodeMakesWithItsSceneOverTheBoardsBackground {
    [self runScenario:dvt::draws_what_the_main_node_makes_with_its_scene_over_the_boards_background];
}

- (void)testDrawsOnWhileItsMainNodeIsAway {
    [self runScenario:dvt::draws_on_while_its_main_node_is_away];
}

- (void)testDrawsOnThroughTheBackgroundWhileItsMainNodeIsAway {
    [self runScenario:dvt::draws_on_through_the_background_while_its_main_node_is_away];
}

- (void)testShowsNoBoardUntilItsMainNodeIsThere {
    [self runScenario:dvt::shows_no_board_until_its_main_node_is_there];
}

- (void)testTwoBoardsOfOneMainNodeStayApart {
    [self runScenario:dvt::two_boards_of_one_main_node_stay_apart];
}

- (void)testWhatWasDrawnMeanwhileOutlivesAnotherBoardAtTheOldPort {
    [self runScenario:dvt::what_was_drawn_meanwhile_outlives_another_board_at_the_old_port];
}

- (void)testLaunchListsBoardsWithoutOpeningOrMakingOne {
    [self runScenario:dvt::launch_lists_boards_without_opening_or_making_one];
}

- (void)testARefusedBoardCanBeSelectedAgainWithoutLosingTheOldOne {
    [self runScenario:dvt::a_refused_board_can_be_selected_again_without_losing_the_old_one];
}

- (void)testChoosingAnotherBoardKeepsTheOldOneWhileItLoads {
    [self runScenario:dvt::choosing_another_board_keeps_the_old_one_while_it_loads];
}

- (void)testOpensTheBoardOpenedLastAndMakesTheFirstOne {
    [self runScenario:dvt::opens_the_board_opened_last_and_makes_the_first_one];
}

- (void)testSuspendsWhileABoardLoadsAndOpensItWhenItIsBack {
    [self runScenario:dvt::suspends_while_a_board_loads_and_opens_it_when_it_is_back];
}

- (void)testABoardThatCannotOpenSaysWhyAndOpensWhenTheMainNodeStartsAgain {
    [self runScenario:dvt::a_board_that_cannot_open_says_why_and_opens_when_the_main_node_starts_again];
}

- (void)testABoardThatCannotOpenIsAskedForAgainUntilItOpens {
    [self runScenario:dvt::a_board_that_cannot_open_is_asked_for_again_until_it_opens];
}

- (void)testDrawsWhicheverBoardTheMainNodeHasOpen {
    [self runScenario:dvt::draws_whichever_board_the_main_node_has_open];
}

- (void)testDrawsAPencilStrokeAsItIsDrawn {
    [self runScenario:dvt::draws_a_pencil_stroke_as_it_is_drawn];
}

- (void)testDrawsATouchInTheFrameOfTheStepAfterIt {
    [self runScenario:dvt::draws_a_touch_in_the_frame_of_the_step_after_it];
}

- (void)testDrawsWhatAStepChangesInThatStepsFrame {
    [self runScenario:dvt::draws_what_a_step_changes_in_that_steps_frame];
}

- (void)testDrawsWhatTheMainNodeMovesOnItsWayThere {
    [self runScenario:dvt::draws_what_the_main_node_moves_on_its_way_there];
}

- (void)testGoesOnWhileTheGPUDrawsAStepsFrame {
    [self runScenario:dvt::goes_on_while_the_gpu_draws_a_steps_frame];
}

- (void)testStepsAtOnceWhileTheGPUIsFarFromDone {
    [self runScenario:dvt::steps_at_once_while_the_gpu_is_far_from_done];
}

- (void)testAsksForItsWholeSceneInOneFrame {
    [self runScenario:dvt::asks_for_its_whole_scene_in_one_frame];
}

- (void)testDrawsLastInAStepWhenItsChangesAreSent {
    [self runScenario:dvt::draws_last_in_a_step_when_its_changes_are_sent];
}

- (void)testDrawsNothingWhileDvRenderIsOffAndTheBoardGoesOn {
    [self runScenario:dvt::draws_nothing_while_dv_render_is_off_and_the_board_goes_on];
}

- (void)testStepsOnWithoutAGPUAndWithoutAFrame {
    [self runScenario:dvt::steps_on_without_a_gpu_and_without_a_frame];
}

- (void)testAShaderThatIsStillBeingCompiledIsNoProblem {
    [self runScenario:dvt::a_shader_that_is_still_being_compiled_is_no_problem];
}

- (void)testDrawsALineOfOneFingerThatStays {
    [self runScenario:dvt::draws_a_line_of_one_finger_that_stays];
}

- (void)testDrawsTheLassosLoopAndTheFrameAroundWhatItPicks {
    [self runScenario:dvt::draws_the_lassos_loop_and_the_frame_around_what_it_picks];
}

- (void)testDrawsVividColoursAsPicked {
    [self runScenario:dvt::draws_vivid_colours_as_picked];
}

- (void)testShowsWhatANodeDrawsBetweenTheBoardsInk {
    [self runScenario:dvt::shows_what_a_node_draws_between_the_boards_ink];
}

- (void)testANodesPictureKeepsTheSquaresThatDidNotChange {
    [self runScenario:dvt::a_nodes_picture_keeps_the_squares_that_did_not_change];
}

- (void)testShowsANodesVideo {
    [self runScenario:dvt::shows_a_nodes_video];
}

- (void)testShowsAVideoOfTheBoardAndTellsHowManyItDecodes {
    [self runScenario:dvt::shows_a_video_of_the_board_and_tells_how_many_it_decodes];
}

- (void)testAVideoOfTheBoardDecodesNothingInTheBackgroundAndGoesOnAfterIt {
    [self runScenario:dvt::a_video_of_the_board_decodes_nothing_in_the_background_and_goes_on_after_it];
}

- (void)testShowsANodesVideoThatIsSeeThrough {
    [self runScenario:dvt::shows_a_nodes_video_that_is_see_through];
}

- (void)testDrawsANodesVideoWithTheShaderThatTheNodeSent {
    [self runScenario:dvt::draws_a_nodes_video_with_the_shader_that_the_node_sent];
}

- (void)testAnEntityGoesToANodeAndBackWithoutAGap {
    [self runScenario:dvt::an_entity_goes_to_a_node_and_back_without_a_gap];
}

- (void)testANodesPictureGoesWithItsWireAndTheEntityAlwaysShowsSomething {
    [self runScenario:dvt::a_nodes_picture_goes_with_its_wire_and_the_entity_always_shows_something];
}

- (void)testANodesPictureGoesWithItsWireFromAnEntityThatOnlyShowsIt {
    [self runScenario:dvt::a_nodes_picture_goes_with_its_wire_from_an_entity_that_only_shows_it];
}

- (void)testADeletedStreamsPictureNeverComesBack {
    [self runScenario:dvt::a_deleted_streams_picture_never_comes_back];
}

- (void)testAVideoThatCannotBeDecodedLeavesTheLastPictureAndAsksForABeginning {
    [self runScenario:dvt::a_video_that_cannot_be_decoded_leaves_the_last_picture_and_asks_for_a_beginning];
}

- (void)testDecodesNothingThatIsOutOfView {
    [self runScenario:dvt::decodes_nothing_that_is_out_of_view];
}

- (void)testDecodesNothingForStepsWithoutAFrame {
    [self runScenario:dvt::decodes_nothing_for_steps_without_a_frame];
}

- (void)testDecodesNothingWhileDvRenderIsOff {
    [self runScenario:dvt::decodes_nothing_while_dv_render_is_off];
}

- (void)testADecoderClosesOnItsOwnThread {
    [self runScenario:dvt::a_decoder_closes_on_its_own_thread];
}

- (void)testADecoderWithoutVideoClosesAfterAWhile {
    [self runScenario:dvt::a_decoder_without_video_closes_after_a_while];
}

- (void)testAStillPictureSendsNothing {
    [self runScenario:dvt::a_still_picture_sends_nothing];
}

- (void)testANodesPictureThatComesBeforeTheSceneIsAskedForAgain {
    [self runScenario:dvt::a_nodes_picture_that_comes_before_the_scene_is_asked_for_again];
}

- (void)testANodesPictureGoesOnAfterTheBackground {
    [self runScenario:dvt::a_nodes_picture_goes_on_after_the_background];
}

- (void)testATouchOnANodesPictureSaysTheStepItShowed {
    [self runScenario:dvt::a_touch_on_a_nodes_picture_says_the_step_it_showed];
}

- (void)testAPictureIsDrawnOverOnlyOnceNoFrameCanShowIt {
    [self runScenario:dvt::a_picture_is_drawn_over_only_once_no_frame_can_show_it];
}

- (void)testAFrameNeverWaitsForThePictureThatIsDecoded {
    [self runScenario:dvt::a_frame_never_waits_for_the_picture_that_is_decoded];
}

- (void)testAStepDoesNotWaitForANodesVideo {
    [self runScenario:dvt::a_step_does_not_wait_for_a_nodes_video];
}

@end
