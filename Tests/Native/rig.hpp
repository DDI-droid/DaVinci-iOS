#pragma once
#include <atomic>
#include <chrono>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>

#include "board_session.hpp"
#include "davinci/lib/board.hpp"
#include "davinci/lib/tree_sync.hpp"
#include "davinci/lib/wires.hpp"
#include "davinci/net/network.hpp"
#include "davinci/net/streams.hpp"
#include "davinci/save.hpp"
#include "scenarios.hpp"

// A main node and iPads in one process, stepped in turn.
namespace dvt {

using Clock = std::chrono::steady_clock;

// Longest a scenario waits for something that should happen.
constexpr auto kPatience = std::chrono::seconds(20);
constexpr auto kTick = std::chrono::milliseconds(2);
constexpr dv::Vec2 kScreen{1000, 800};
constexpr float kScale = 2;
constexpr float kRefresh = 120;
constexpr uint64_t kSampleGapNs = 4'000'000;
// Two boards of one main node.
constexpr uint64_t kFirstBoard = 0xA, kSecondBoard = 0xB;

// A folder of its own under the temporary directory, removed afterwards.
struct Folder {
    std::string path;
    Folder();
    ~Folder();
    Folder(const Folder&) = delete;
    Folder& operator=(const Folder&) = delete;
};

// The devices a main node lets in, as node/pairing.cpp keeps them, but in memory.
class PairedList final : public dv::net::PairedDevices {
public:
    bool has(const std::string& key) const override;
    bool expects_one() const override;
    void refresh() override {}
    dv::net::PairResult pair(const std::string& key, dv::MachineKind kind, const dv::net::PairingCode& code) override;
    // This code, 32 hex digits, lets one more device in.
    void expect(const std::string& code);
    void add(const std::string& key);
    void clear();

private:
    mutable std::mutex lock_;
    std::set<std::string> keys_;
    std::string code_;
};

// The main node as DaVinci's node/main.cpp sets it up: it saves its world, pairs machines and keeps each one's tree.
class MainNode {
public:
    // Without a list it lets every machine in.
    explicit MainNode(std::string key = {}, const std::string& listen = "127.0.0.1:0");
    explicit MainNode(PairedList& paired);
    ~MainNode() { stop(); }
    // With this board open, from its save when it has one; the key is the same whichever board it is.
    void start(const std::string& listen, uint64_t board = kFirstBoard);
    // The program ends: nothing of the board stays in memory.
    void stop();
    void step() { world_->step(); }

    dv::World& world() { return *world_; }
    // The top of the main node's own tree.
    dv::Id root() const { return library_->root(); }
    dv::streams::Streams& streams() { return *streams_; }
    // The connection to its machine is up and the machine's tree is in step.
    bool joined(dv::Id machine) const { return sync_ && sync_->joined(machine); }
    std::string address() const { return stack_->local_addresses().front(); }
    std::string endpoint() const { return address() + "#" + stack_->key(); }
    // How many connections asked it to take their key.
    int connections() const { return connections_; }

private:
    Folder folder_;
    std::string key_;
    PairedList* paired_ = nullptr;
    std::atomic<int> connections_ = 0;
    std::unique_ptr<dv::World> world_;
    std::unique_ptr<dv::net::QuicStack> stack_;
    std::unique_ptr<dv::net::Network> network_;
    std::unique_ptr<dv::board::Library> library_;
    std::unique_ptr<dv::save::Saver> saver_;
    std::unique_ptr<dv::sync::TreeSync> sync_;
    std::unique_ptr<dv::wires::Wires> wires_;
    std::unique_ptr<dv::streams::Streams> streams_;
};

// The key every iPad of the tests has, unless a test makes its own.
const std::string& ipad_key();
// The stack's timers: quick ones, so a test does not wait seconds for a main node gone, or the app's own.
enum class Timers { Quick, Apps };
// A launch of the app on this folder, each with the next launch number.
std::unique_ptr<dvb::BoardSession> open_ipad(const Folder& folder, const std::string& endpoint, const std::string& key = ipad_key(),
                                             std::function<void(const std::string&)> report = {}, Timers timers = Timers::Quick);

template <class Done> bool run_until(MainNode* node, dvb::BoardSession& ipad, Done done, Clock::duration patience = kPatience) {
    for (auto deadline = Clock::now() + patience; Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
        if (node) node->step();
        ipad.step();
        if (done()) return true;
    }
    return false;
}

void run_for(MainNode* node, dvb::BoardSession& ipad, Clock::duration span);
// Joined, with nothing left for the main node to save; says what stands in the way when it does not come to that.
bool settle(Checks& c, MainNode& node, dvb::BoardSession& ipad);
// Settled with its view laid out, its board entity in its tree, and the screen showing the latest board step; the board, or none.
dv::Id ready_board(Checks& c, MainNode& node, dvb::BoardSession& ipad);

// The main node's program ends and starts again at the same address with another board open; nobody tells the iPad.
void switch_board(MainNode& node, uint64_t board);

std::vector<dv::Id> strokes_of(dv::World& w);
// The stroke is finished, and its outline is here with it.
bool holds_finished(dv::World& w, dv::Id stroke);

dv::input::Input touch(dv::input::Phase phase, uint32_t pointer, float x, float y, uint64_t time_ns, float pressure = -1);
// A Pencil contact drawn from one screen point to another: down with the first samples, then the rest and the lift.
struct PencilLine {
    dv::Vec2 from, to;
    uint32_t pointer = 1;
    void begin(dvb::BoardSession& ipad) const;
    void finish(dvb::BoardSession& ipad) const;
};

} // namespace dvt
