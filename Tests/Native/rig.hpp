#pragma once
#include <chrono>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <thread>
#include <utility>

#include "../../Vendor/DaVinci/node/board_list.hpp"
#include "../../Vendor/DaVinci/node/cluster.hpp"
#include "../../Vendor/DaVinci/node/pairing.hpp"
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

// The list of paired devices is dv::pairing::Paired, here only in memory: one made with this name has every device on it.
inline const std::string kEveryone = "everyone";
// The code each new_code() of a list gives, so a test sees whether an iPad still has an old one; and one that no list gives.
inline const std::string kCode = "000102030405060708090a0b0c0d0e0f", kWrongCode = "f0e0d0c0b0a090807060504030201000";

// The main node as davinci-node is, in one process: DaVinci's own code hears the devices and keeps the list of boards, and each
// open board runs with its own world and network connection, at a new port whenever it is started.
class MainNode {
public:
    // Without a list it lets every device in. The board is opened as by --board, 0 for none.
    explicit MainNode(std::string key = {}, const std::string& listen = "127.0.0.1:0", uint64_t board = kFirstBoard);
    explicit MainNode(dv::pairing::Paired& paired);
    ~MainNode() { stop(); }
    // From what it saved; the key is the same whichever boards it has.
    void start(const std::string& listen, uint64_t board = kFirstBoard);
    // The program ends: nothing of a board stays in memory.
    void stop();
    void step();
    // Puts the board on the list, and starts it unless it runs. What follows is about the board opened last.
    void open(uint64_t board);
    // Tells the iPads that are here where the cluster is reached, if that has changed.
    void look_where();

    dv::World& world() { return *boards_.at(opened_)->world; }
    // The top of the main node's own tree.
    dv::Id root() const { return boards_.at(opened_)->library->root(); }
    dv::streams::Streams& streams() { return *boards_.at(opened_)->streams; }
    // The connection to its machine is up and the machine's tree is in step.
    bool joined(dv::Id machine) const { return boards_.contains(opened_) && boards_.at(opened_)->sync->joined(machine); }
    std::string address() const { return cluster_->stack().local_addresses().front(); }
    std::string endpoint() const { return address() + "#" + cluster_->stack().key(); }
    const std::vector<dv::node_process::Board>& boards() const { return list_.boards(); }
    // Where the board opened last listens.
    std::vector<std::string> board_addresses() const { return boards_.at(opened_)->stack->local_addresses(); }
    uint64_t board_packets_received() const { return boards_.at(opened_)->stack->totals().datagrams_received; }

    // A board that an iPad opens goes on loading while this is set, and can't be opened while this says why.
    bool loads = false;
    std::string cannot_open;
    unsigned list_requests = 0, make_requests = 0, open_requests = 0;
    std::vector<dv::net::ClusterMachine> machines;
    // An iPad waits for a board that loads.
    bool is_waited_for() const { return waits_.has_value(); }
    // Where a board listens that starts from now on.
    std::vector<std::string> board_listens{"127.0.0.1:0"};
    // Where else the cluster says it is reached, and where from outside, as if a router had given it that.
    std::vector<std::string> also_at;
    std::string outside;
    // The number that a board is said to have at home where nothing of it answers from here; 0 for its real one.
    uint16_t board_port_at_home = 0;

private:
    struct Board {
        Board(MainNode& node, uint64_t id);
        std::unique_ptr<dv::World> world;
        std::unique_ptr<dv::net::QuicStack> stack;
        std::unique_ptr<dv::net::Network> network;
        std::unique_ptr<dv::board::Library> library;
        std::unique_ptr<dv::save::Saver> saver;
        std::unique_ptr<dv::sync::TreeSync> sync;
        std::unique_ptr<dv::wires::Wires> wires;
        std::unique_ptr<dv::streams::Streams> streams;
    };
    void answer(dv::net::LinkId from, const dv::net::Ask& ask);
    dv::net::Answer with_list(dv::net::Answer answer) const;

    Folder folder_;
    std::string key_;
    dv::pairing::Paired everyone_{kEveryone};
    dv::pairing::Paired& paired_;
    dv::net::QuicIdentity identity_;
    dv::node_process::BoardList list_{folder_.path + "/boards"};
    std::unique_ptr<dv::node_process::Cluster> cluster_;
    std::map<uint64_t, std::unique_ptr<Board>> boards_;
    uint64_t opened_ = 0;
    int64_t times_opened_ = 0;
    std::optional<std::pair<dv::net::LinkId, dv::net::Ask>> waits_;
    std::vector<std::string> named_;
};

// The key every iPad of the tests has, unless a test makes its own.
const std::string& ipad_key();
// The stack's timers: quick ones, so a test does not wait seconds for a main node gone, or the app's own.
enum class Timers { Quick, Apps };
// A launch of the app on this folder, each with the next launch number.
std::unique_ptr<dvb::BoardSession> open_ipad(const Folder& folder, const std::string& endpoint, const std::string& key = ipad_key(),
                                             std::function<void(const std::string&)> report = {}, Timers timers = Timers::Quick,
                                             const std::string& code = {}, dvb::Surfaces::Around around_decoder = {}, bool select_board = true);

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

// The iPad goes to another board of the main node, as a screen that shows the list will have it do.
void switch_board(MainNode& node, dvb::BoardSession& ipad, uint64_t board);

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
