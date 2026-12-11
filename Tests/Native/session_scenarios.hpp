#pragma once
#include <string>
#include <vector>

// The iPad's board session against a node in the same process, over the real Network.framework link.
namespace dvt {

struct Checks {
    std::vector<std::string> failures;
    bool expect(bool ok, const char* what, int line);
};

#define DVT_EXPECT(checks, condition) (checks).expect((condition), #condition, __LINE__)

using Scenario = void (*)(Checks&);

void joins_and_syncs_both_ways(Checks& c);
void reconnects_after_the_link_drops(Checks& c);
void waits_for_a_node_that_is_not_up_yet(Checks& c);
void suspend_closes_the_link_and_resume_catches_up(Checks& c);
void a_relaunch_sends_changes_made_offline(Checks& c);
void a_reinstall_keeps_the_device_number(Checks& c);
void a_folder_of_another_key_starts_over(Checks& c);
void a_link_carries_bytes_both_ways_and_ends_with_its_peer(Checks& c);
void a_path_counts_as_gone_only_after_its_grace(Checks& c);
void input_waits_for_the_viewer_and_carries_the_step_on_screen(Checks& c);
void a_pencil_stroke_becomes_ink_on_the_node(Checks& c);
void pointers_are_never_reused_across_launches(Checks& c);
void two_fingers_pan_and_zoom_the_view(Checks& c);
void the_view_size_reaches_the_viewer_element(Checks& c);

// Drawing, with the library's shader files and the test font in `resources`.
using DrawingScenario = void (*)(Checks&, const std::string& resources);
void the_board_draws_a_known_scene_over_its_background(Checks& c, const std::string& resources);
void the_board_draws_text(Checks& c, const std::string& resources);
void a_stroke_the_node_makes_is_drawn_on_the_ipad(Checks& c, const std::string& resources);
void a_pencil_stroke_is_drawn_and_two_fingers_pan_it(Checks& c, const std::string& resources);

} // namespace dvt
