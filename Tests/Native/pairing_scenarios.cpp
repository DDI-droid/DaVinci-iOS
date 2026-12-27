#include "network_setup.hpp"
#include "rig.hpp"

// Whom the main node lets in, as the iPad sees it: with a pairing link's code, without one, and after it was taken off the list.
namespace dvt {

using namespace std::chrono_literals;

namespace {

const std::string kCode = "000102030405060708090a0b0c0d0e0f", kNextCode = "f0e0d0c0b0a090807060504030201000";

const std::string& own_name() {
    static const std::string name = dvb::key_hash(ipad_key());
    return name;
}

// In one line.
bool says_how_to_pair(const dvb::BoardSession& ipad) {
    const std::string said = ipad.problem();
    return said.find("davinci-node pair") != std::string::npos && said.find('\n') == std::string::npos;
}

// The same code lets one in again, so an iPad that still had it would be back within a few of its tries.
void expect_code_forgotten(Checks& c, MainNode& node, PairedList& list, dvb::BoardSession& ipad, const std::string& code) {
    list.clear();
    DVT_EXPECT(c, run_until(&node, ipad, [&] { return says_how_to_pair(ipad); }));
    list.expect(code);
    run_for(&node, ipad, 2s);
    DVT_EXPECT(c, says_how_to_pair(ipad) && list.expects_one());
}

} // namespace

void a_links_code_lets_the_ipad_in_once_and_is_then_forgotten(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    list.expect(kCode);
    {
        auto ipad = open_ipad(folder, node.endpoint());
        ipad->pair(kCode);
        if (!settle(c, node, *ipad)) return;
        DVT_EXPECT(c, list.has(own_name()) && !list.expects_one());
        expect_code_forgotten(c, node, list, *ipad, kCode);
    }
    // Paired, it needs no code, whichever board the main node has open.
    list.add(own_name());
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    switch_board(node, kSecondBoard);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->board_id() == kSecondBoard; }));
}

// The iPad draws slowly and the main node steps seldom, so it would see a connection without the code and the one with it at once.
void a_new_ipad_shows_the_code_on_its_first_connection(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    list.expect(kCode);
    auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), {}, Timers::Apps);
    std::string error;
    if (!DVT_EXPECT(c, ipad->open_renderer(&error))) return;
    ipad->pair(kCode);
    const auto slow_frame = [] {
        std::this_thread::sleep_for(30ms);
        return dvb::BoardRenderer::Frame{};
    };
    bool turned_away = false;
    const auto deadline = Clock::now() + kPatience;
    for (auto next = Clock::now() + 100ms; !ipad->joined() && Clock::now() < deadline;) {
        if (Clock::now() >= next) {
            node.step();
            next += 100ms;
        }
        ipad->step(slow_frame);
        turned_away |= ipad->not_paired();
    }
    DVT_EXPECT(c, ipad->joined() && list.has(own_name()));
    DVT_EXPECT(c, !turned_away);
    DVT_EXPECT(c, node.connections() == 1);
}

void turned_away_it_says_how_to_pair_and_tries_on_until_it_is_let_in(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    std::vector<std::string> reports;
    auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), [&](const std::string& m) {
        if (m.starts_with("network:")) reports.push_back(m);
    });
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !ipad->problem().empty(); }));
    run_for(&node, *ipad, 2s);
    if (!says_how_to_pair(*ipad)) c.failures.push_back("it does not say how to pair: " + ipad->problem());
    DVT_EXPECT(c, reports.size() == 1);

    list.add(own_name());
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->problem().empty());
    list.clear();
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return says_how_to_pair(*ipad); }));
}

void taken_off_the_list_a_new_code_lets_it_in_again(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    list.add(own_name());
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    const dv::Id machine = ipad->machine(), mine = ipad->world().create(machine);
    ipad->step();
    if (!settle(c, node, *ipad)) return;
    list.clear();
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !ipad->problem().empty(); }));

    list.expect(kNextCode);
    ipad->pair(kCode);
    run_for(&node, *ipad, 1s);
    DVT_EXPECT(c, !ipad->joined() && list.expects_one());
    ipad->pair(kNextCode);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->world().alive(mine); }));
    DVT_EXPECT(c, ipad->machine() == machine && list.has(own_name()) && !list.expects_one());
    DVT_EXPECT(c, ipad->problem().empty());
}

// The camera that scans the code sends the app to the background, so it comes back without knowing that it was taken off.
void taken_off_in_the_background_the_code_it_comes_back_with_lets_it_in(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    list.add(own_name());
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    ipad->suspend();
    list.clear();
    run_for(&node, *ipad, 1500ms);
    list.expect(kNextCode);
    ipad->resume();
    ipad->pair(kNextCode);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !list.expects_one(); }));
    settle(c, node, *ipad);
}

// As when the main node's address changed and its link is scanned again.
void a_new_code_while_it_is_still_paired_loses_nothing(Checks& c) {
    PairedList list;
    MainNode node(list);
    Folder folder;
    list.add(own_name());
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    node.stop();
    const dv::Id meanwhile = ipad->world().create(ipad->machine());
    run_for(nullptr, *ipad, 50ms);
    node.start("127.0.0.1:0");
    list.expect(kNextCode);
    ipad->set_address(node.address());
    ipad->pair(kNextCode);
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, node.world().alive(meanwhile));
    expect_code_forgotten(c, node, list, *ipad, kNextCode);
}

} // namespace dvt
