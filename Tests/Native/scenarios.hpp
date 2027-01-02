#pragma once
#include <string>
#include <vector>

// The iPad's board session and renderer against a main node in the same process, over real QUIC on the loopback address.
namespace dvt {

struct Checks {
    // The test bundle's resources: the font, and the scene's shaders as CI's Linux job compiled them.
    std::string resources;
    std::vector<std::string> failures;
    bool expect(bool ok, const char* what, int line);
};

#define DVT_EXPECT(checks, condition) (checks).expect((condition), #condition, __LINE__)

using Scenario = void (*)(Checks&);

void near_view_follows_the_session_board(Checks& c);
void joins_as_an_ipad_with_its_commit(Checks& c);
void a_relaunch_with_the_same_key_is_the_same_machine(Checks& c);
void a_relaunch_starts_with_nothing_selected(Checks& c);
void makes_its_parts_once_under_its_machine_entity(Checks& c);
void a_tap_reaches_the_main_node_once_and_only_from_an_entity_wired_to_it(Checks& c);
void a_wired_tap_still_arrives_once_after_the_background_and_on_another_board(Checks& c);
void a_pencil_stroke_over_an_image_reaches_the_main_node_live_and_finished(Checks& c);
void a_pencil_stroke_on_the_empty_board_reaches_the_main_node_live_and_finished(Checks& c);
void the_palettes_tool_is_used_and_kept_once(Checks& c);
void a_lasso_picked_again_looks_as_code_made_it(Checks& c);
void erasers_erase_on_the_board(Checks& c);
void two_fingers_pan_and_zoom_the_view(Checks& c);
void ink_text_and_an_image_from_the_main_node_arrive(Checks& c);
void suspends_once_the_main_node_has_saved_everything_and_resumes(Checks& c);
void a_stroke_that_ends_while_suspended_lets_the_next_one_draw(Checks& c);
void two_boards_of_one_main_node_stay_apart(Checks& c);
void what_was_drawn_meanwhile_outlives_another_board_at_the_old_port(Checks& c);
void launch_lists_boards_without_opening_or_making_one(Checks& c);
void a_refused_board_can_be_selected_again_without_losing_the_old_one(Checks& c);
void choosing_another_board_keeps_the_old_one_while_it_loads(Checks& c);
void opens_the_board_opened_last_and_makes_the_first_one(Checks& c);
void suspends_while_a_board_loads_and_opens_it_when_it_is_back(Checks& c);
void a_board_that_cannot_open_says_why_and_opens_when_the_main_node_starts_again(Checks& c);
void a_board_that_cannot_open_is_asked_for_again_until_it_opens(Checks& c);
void a_main_node_that_answers_nothing_is_reported_once_and_joined_when_it_comes(Checks& c);
void a_main_node_with_another_key_is_refused(Checks& c);
void a_main_node_found_at_a_new_address_is_the_same_board(Checks& c);
void another_board_opens_at_the_address_in_use_when_the_known_one_is_dead(Checks& c);
void the_next_launch_finds_the_cluster_at_every_address_it_named(Checks& c);
void the_cluster_is_found_at_an_address_that_it_names_while_joined(Checks& c);
void a_main_node_is_found_again_where_it_was_found_before(Checks& c);
void from_outside_a_board_is_dialed_only_where_the_router_has_it(Checks& c);
void a_stopped_main_node_is_noticed_with_the_apps_own_timers(Checks& c);
void input_waits_for_the_view_and_carries_the_step_on_screen(Checks& c);
void pointers_are_never_reused_across_launches(Checks& c);
void a_key_is_read_back_and_named_by_its_hash(Checks& c);

void an_agents_system_from_the_main_node_moves_something_here(Checks& c);
void an_agents_system_that_is_taken_away_stops_here(Checks& c);
void what_an_agents_system_moves_goes_on_from_where_it_was_when_the_app_is_back(Checks& c);
void leaving_waits_only_for_what_was_changed_before(Checks& c);

void a_links_code_lets_the_ipad_in_once_and_is_then_forgotten(Checks& c);
void a_new_ipad_shows_the_code_on_its_first_connection(Checks& c);
void turned_away_it_says_how_to_pair_and_tries_on_until_it_is_let_in(Checks& c);
void taken_off_the_list_a_new_code_lets_it_in_again(Checks& c);
void taken_off_in_the_background_the_code_it_comes_back_with_lets_it_in(Checks& c);
void a_new_code_while_it_is_still_paired_loses_nothing(Checks& c);

void draws_what_the_main_node_makes_with_its_scene_over_the_boards_background(Checks& c);
void draws_on_while_its_main_node_is_away(Checks& c);
void draws_on_through_the_background_while_its_main_node_is_away(Checks& c);
void shows_no_board_until_its_main_node_is_there(Checks& c);
void draws_whichever_board_the_main_node_has_open(Checks& c);
void draws_a_pencil_stroke_as_it_is_drawn(Checks& c);
void draws_a_touch_in_the_frame_of_the_step_after_it(Checks& c);
void draws_what_a_step_changes_in_that_steps_frame(Checks& c);
void draws_what_the_main_node_moves_on_its_way_there(Checks& c);
void goes_on_while_the_gpu_draws_a_steps_frame(Checks& c);
void steps_at_once_while_the_gpu_is_far_from_done(Checks& c);
void asks_for_its_whole_scene_in_one_frame(Checks& c);
void draws_last_in_a_step_when_its_changes_are_sent(Checks& c);
void draws_nothing_while_dv_render_is_off_and_the_board_goes_on(Checks& c);
void steps_on_without_a_gpu_and_without_a_frame(Checks& c);
void a_shader_that_is_still_being_compiled_is_no_problem(Checks& c);
void draws_a_line_of_one_finger_that_stays(Checks& c);
void draws_the_lassos_loop_and_the_frame_around_what_it_picks(Checks& c);
void draws_vivid_colours_as_picked(Checks& c);

void shows_what_a_node_draws_between_the_boards_ink(Checks& c);
void a_nodes_picture_keeps_the_squares_that_did_not_change(Checks& c);
void shows_a_nodes_video(Checks& c);
void shows_a_nodes_video_that_is_see_through(Checks& c);
void draws_a_nodes_video_with_the_shader_that_the_node_sent(Checks& c);
void an_entity_goes_to_a_node_and_back_without_a_gap(Checks& c);
void a_nodes_picture_goes_with_its_wire_and_the_entity_always_shows_something(Checks& c);
void a_nodes_picture_goes_with_its_wire_from_an_entity_that_only_shows_it(Checks& c);
void a_deleted_streams_picture_never_comes_back(Checks& c);
void a_video_that_cannot_be_decoded_leaves_the_last_picture_and_asks_for_a_beginning(Checks& c);
void decodes_nothing_that_is_out_of_view(Checks& c);
void decodes_nothing_for_steps_without_a_frame(Checks& c);
void decodes_nothing_while_dv_render_is_off(Checks& c);
void a_decoder_closes_on_its_own_thread(Checks& c);
void a_decoder_without_video_closes_after_a_while(Checks& c);
void a_still_picture_sends_nothing(Checks& c);
void a_nodes_picture_that_comes_before_the_scene_is_asked_for_again(Checks& c);
void a_nodes_picture_goes_on_after_the_background(Checks& c);
void a_touch_on_a_nodes_picture_says_the_step_it_showed(Checks& c);
void a_picture_is_drawn_over_only_once_no_frame_can_show_it(Checks& c);
void a_frame_never_waits_for_the_picture_that_is_decoded(Checks& c);
void a_step_does_not_wait_for_a_nodes_video(Checks& c);
void shows_a_video_of_the_board_and_tells_how_many_it_decodes(Checks& c);
void a_video_of_the_board_decodes_nothing_in_the_background_and_goes_on_after_it(Checks& c);

} // namespace dvt
