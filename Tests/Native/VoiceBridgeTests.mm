#import <XCTest/XCTest.h>

#include "davinci/lib/voice.hpp"
#include "davinci/payloads.hpp"
#include "rig.hpp"

@interface VoiceBridgeTests : XCTestCase
@end

@implementation VoiceBridgeTests

- (void)testVoiceEventsAndReconnect {
    dvt::Checks checks;
    dvt::MainNode node;
    dvt::Folder folder;
    auto ipad = dvt::open_ipad(folder, node.endpoint());
    const dv::Id board = dvt::ready_board(checks, node, *ipad);
    XCTAssertTrue(bool(board));
    if (!board) return;
    auto& world = node.world();
    const dv::Id agent = world.create(board);
    const auto unwired = world.payloads().put("not wired", 9, world.step_number());
    world.emit(agent, dv::voice::Speak{99, unwired});
    dvt::run_for(&node, *ipad, std::chrono::milliseconds(200));
    XCTAssertEqual(ipad->voice_speak().number, 0u);
    XCTAssertFalse(ipad->voice_hush());
    world.set(agent, dv::SendTo<dv::voice::Words>{dv::kMainMachine});
    world.set(agent, dv::SendTo<dv::voice::Spoken>{dv::kMainMachine});
    world.set(agent, dv::SendTo<dv::voice::Speak>{ipad->machine()});
    world.set(agent, dv::SendTo<dv::voice::Hush>{ipad->machine()});
    XCTAssertTrue(dvt::run_until(&node, *ipad, [&] {
        return ipad->world().has<dv::SendTo<dv::voice::Speak>>(agent);
    }));
    std::vector<std::string> words, spoken;
    world.on<dv::voice::Words>([&](dv::World& w, dv::Id id, const dv::voice::Words& event) {
        if (id != agent) return;
        const auto* bytes = w.payloads().get(event.text);
        if (bytes) words.emplace_back(reinterpret_cast<const char*>(bytes->data()), bytes->size());
    });
    world.on<dv::voice::Spoken>([&](dv::World& w, dv::Id id, const dv::voice::Spoken& event) {
        if (id != agent) return;
        const auto* bytes = w.payloads().get(event.text);
        if (bytes) spoken.emplace_back(reinterpret_cast<const char*>(bytes->data()), bytes->size());
    });
    ipad->voice_words("hello", true, false);
    ipad->voice_spoken(1, "heard");
    XCTAssertTrue(dvt::run_until(&node, *ipad, [&] { return words.size() == 1 && spoken.size() == 1; }));
    XCTAssertTrue(words.size() == 1 && words[0] == "hello");
    XCTAssertTrue(spoken.size() == 1 && spoken[0] == "heard");
    const auto body = world.payloads().put("answer.", 7, world.step_number());
    world.emit(agent, dv::voice::Hush{});
    world.emit(agent, dv::voice::Speak{1, body});
    bool hushed = false;
    dvb::BoardSession::VoiceSentence sentence;
    XCTAssertTrue(dvt::run_until(&node, *ipad, [&] {
        if (!hushed) hushed = ipad->voice_hush();
        if (hushed) sentence = ipad->voice_speak();
        return sentence.number != 0;
    }));
    XCTAssertTrue(hushed);
    XCTAssertEqual(sentence.number, 1u);
    XCTAssertTrue(sentence.text == "answer.");
    world.emit(agent, dv::voice::Speak{2, body});
    dvt::run_for(&node, *ipad, std::chrono::milliseconds(200));
    ipad->suspend();
    ipad->resume();
    XCTAssertTrue(dvt::settle(checks, node, *ipad));
    XCTAssertEqual(ipad->voice_speak().number, 0u);
    XCTAssertFalse(ipad->voice_hush());
    XCTAssertEqual(spoken.size(), 1u);
    ipad->voice_words("again", true, false);
    XCTAssertTrue(dvt::run_until(&node, *ipad, [&] { return words.size() == 2; }));
    XCTAssertTrue(words.size() == 2 && words[1] == "again");
    for (const auto& failure : checks.failures) XCTFail(@"%s", failure.c_str());
}
@end
