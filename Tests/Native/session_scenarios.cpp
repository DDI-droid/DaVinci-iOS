#include "session_scenarios.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <thread>

#include "board_session.hpp"
#include "davinci/lib/board.hpp"
#include "davinci/sync_server.hpp"
#include "davinci/tcp.hpp"

namespace dvt {

using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;

bool Checks::expect(bool ok, const char* what, int line) {
    if (!ok) failures.push_back("line " + std::to_string(line) + ": " + what);
    return ok;
}

namespace {

constexpr const char* kLoopback = "127.0.0.1";
constexpr uint64_t kBoardId = 7;
constexpr uint64_t kKey = 0xD1;
constexpr uint64_t kOtherKey = 0xD2;
// Longest a scenario waits for something that should happen; retries are capped well below it.
constexpr auto kPatience = 20s;
constexpr auto kTick = 2ms;
constexpr double kQuickRetryCap = 1;
constexpr size_t kProbeBytes = 3 << 20;

dv::sync::Timing timing() { return dv::sync::Timing{60, 2, 2}; }

dvb::BoardSession::Settings settings() {
    dvb::BoardSession::Settings s;
    s.timing = timing();
    s.link.retry_cap_s = kQuickRetryCap;
    s.report = [](const std::string& m) { std::fprintf(stderr, "session report: %s\n", m.c_str()); };
    return s;
}

dv::Placement at(double x) {
    dv::Placement p;
    p.pos.x = x;
    return p;
}

double x_of(dv::World& w, dv::Id id) {
    const dv::Placement* p = w.get<dv::Placement>(id);
    return p ? p->pos.x : -1;
}

// A folder of its own under the temporary directory, removed afterwards.
struct Folder {
    std::string path;
    Folder() {
        static std::atomic<uint32_t> made{0};
        auto stamp = std::to_string(Clock::now().time_since_epoch().count()) + "-" + std::to_string(made++);
        path = (std::filesystem::temp_directory_path() / ("dvt-board-" + stamp)).string();
    }
    ~Folder() {
        std::error_code ignored;
        std::filesystem::remove_all(path, ignored);
    }
};

// The node's end of a link, which the test can also close, as a dropped connection would.
class SharedLink : public dv::sync::Link {
public:
    explicit SharedLink(std::shared_ptr<dv::sync::Link> inner) : inner_(std::move(inner)) {}
    bool send(const std::byte* p, size_t n) override { return inner_->send(p, n); }
    void recv(std::vector<std::byte>& into) override { inner_->recv(into); }
    bool up() const override { return inner_->up(); }
    void close() override { inner_->close(); }
    int fd() const override { return inner_->fd(); }
    void on_arrival(std::function<void()> f) override { inner_->on_arrival(std::move(f)); }
    size_t unsent() const override { return inner_->unsent(); }

private:
    std::shared_ptr<dv::sync::Link> inner_;
};

// A node in this process: one board served over the core's TCP listener on the loopback address.
class LoopNode {
public:
    LoopNode() : world_(dv::World::create(dv::kNodeDevice)), library_(*world_) {
        root_ = library_.open();
        start(0);
    }
    ~LoopNode() { stop(); }

    void start(uint16_t port) {
        server_ = std::make_unique<dv::sync::Server>(*world_, kBoardId, timing());
        listener_ = dv::sync::TcpListener::listen(port);
        port_ = listener_ ? listener_->port() : 0;
    }
    void stop() {
        listener_.reset();
        server_.reset();
        links_.clear();
    }
    void step() {
        if (listener_)
            while (std::unique_ptr<dv::sync::Link> link = listener_->accept()) attach(std::move(link));
        world_->step();
    }
    void drop_links() {
        for (auto& weak : links_)
            if (auto link = weak.lock()) link->close();
    }
    dv::World& world() { return *world_; }
    dv::Id root() const { return root_; }
    uint16_t port() const { return port_; }
    uint32_t accepted() const { return accepted_; }

private:
    void attach(std::unique_ptr<dv::sync::Link> link) {
        std::shared_ptr<dv::sync::Link> shared = std::move(link);
        links_.push_back(shared);
        accepted_ += 1;
        server_->attach(std::make_unique<SharedLink>(shared));
    }

    std::unique_ptr<dv::World> world_;
    dv::board::Library library_;
    dv::Id root_;
    std::unique_ptr<dv::sync::Server> server_;
    std::unique_ptr<dv::sync::TcpListener> listener_;
    std::vector<std::weak_ptr<dv::sync::Link>> links_;
    uint16_t port_ = 0;
    uint32_t accepted_ = 0;
};

template <class Done> bool run_until(LoopNode& node, dvb::BoardSession& pad, Done done) {
    for (auto deadline = Clock::now() + kPatience; Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
        node.step();
        pad.step();
        if (done()) return true;
    }
    return false;
}

void run_for(LoopNode& node, dvb::BoardSession& pad, Clock::duration span) {
    for (auto end = Clock::now() + span; Clock::now() < end; std::this_thread::sleep_for(kTick)) {
        node.step();
        pad.step();
    }
}

std::unique_ptr<dvb::BoardSession> open_pad(uint64_t key, const Folder& folder, const LoopNode& node) {
    auto pad = std::make_unique<dvb::BoardSession>(key, folder.path, settings());
    pad->set_node(dvb::NodeAddress{kLoopback, node.port()});
    return pad;
}

bool settled(dvb::BoardSession& pad) { return pad.client().joined() && pad.drained(); }

// An element this iPad makes under the board's root.
dv::Id make_element(dvb::BoardSession& pad, double x) {
    dv::World& w = pad.world();
    dv::Id id = w.create(dv::root(w));
    w.set(id, at(x));
    return id;
}

} // namespace

void joins_and_syncs_both_ways(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return pad->client().joined(); }))) return;
    DVT_EXPECT(c, pad->client().device() != dv::kNodeDevice);

    dv::Id mine = make_element(*pad, 1);
    dv::Id theirs = node.world().create(node.root());
    node.world().set(theirs, at(2));
    DVT_EXPECT(c, run_until(node, *pad, [&] {
        return x_of(node.world(), mine) == 1 && x_of(pad->world(), theirs) == 2 && pad->drained();
    }));
}

void reconnects_after_the_link_drops(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    uint16_t device = pad->client().device();
    dv::Id mine = make_element(*pad, 1);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1; }))) return;

    node.drop_links();
    pad->world().set(mine, at(5));
    DVT_EXPECT(c, run_until(node, *pad, [&] { return node.accepted() >= 2 && settled(*pad) && x_of(node.world(), mine) == 5; }));
    DVT_EXPECT(c, pad->client().device() == device);
}

void waits_for_a_node_that_is_not_up_yet(Checks& c) {
    LoopNode node;
    uint16_t port = node.port();
    node.stop();
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    run_for(node, *pad, 1500ms);
    DVT_EXPECT(c, !pad->client().online());

    node.start(port);
    if (!DVT_EXPECT(c, node.port() == port)) return;
    DVT_EXPECT(c, run_until(node, *pad, [&] { return pad->client().joined(); }));
}

void suspend_closes_the_link_and_resume_catches_up(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    dv::Id mine = make_element(*pad, 1);
    pad->step();

    pad->suspend();
    DVT_EXPECT(c, pad->suspended());
    DVT_EXPECT(c, !pad->client().online());
    uint64_t frozen = pad->world().step_number();
    dv::Id theirs = node.world().create(node.root());
    node.world().set(theirs, at(3));
    run_for(node, *pad, 200ms);
    DVT_EXPECT(c, pad->world().step_number() == frozen);
    DVT_EXPECT(c, !pad->world().alive(theirs));

    pad->resume();
    DVT_EXPECT(c, !pad->suspended());
    DVT_EXPECT(c, run_until(node, *pad, [&] {
        return settled(*pad) && x_of(node.world(), mine) == 1 && x_of(pad->world(), theirs) == 3;
    }));
}

void a_relaunch_sends_changes_made_offline(Checks& c) {
    LoopNode node;
    Folder folder;
    dv::Id mine;
    {
        auto pad = open_pad(kKey, folder, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        mine = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1 && pad->drained(); }))) return;
        pad->set_node({});
        pad->world().set(mine, at(9));
        run_for(node, *pad, 100ms);
        DVT_EXPECT(c, !pad->drained());
    }
    auto pad = std::make_unique<dvb::BoardSession>(kKey, folder.path, settings());
    DVT_EXPECT(c, x_of(pad->world(), mine) == 9);
    DVT_EXPECT(c, !pad->drained());
    pad->set_node(dvb::NodeAddress{kLoopback, node.port()});
    DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad) && x_of(node.world(), mine) == 9; }));
}

void a_reinstall_keeps_the_device_number(Checks& c) {
    LoopNode node;
    uint16_t device = 0;
    dv::Id before;
    {
        Folder first;
        auto pad = open_pad(kKey, first, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        device = pad->client().device();
        before = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), before) == 1 && pad->drained(); }))) return;
    }
    Folder fresh;
    auto pad = open_pad(kKey, fresh, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    DVT_EXPECT(c, pad->client().device() == device);
    dv::Id after = make_element(*pad, 2);
    DVT_EXPECT(c, after != before);
    DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), after) == 2 && x_of(pad->world(), before) == 1; }));
}

void a_folder_of_another_key_starts_over(Checks& c) {
    LoopNode node;
    Folder folder;
    uint16_t device = 0;
    dv::Id mine;
    {
        auto pad = open_pad(kKey, folder, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        device = pad->client().device();
        mine = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1 && pad->drained(); }))) return;
    }
    auto pad = open_pad(kOtherKey, folder, node);
    DVT_EXPECT(c, !pad->world().alive(mine));
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    DVT_EXPECT(c, pad->client().device() != device);
    DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(pad->world(), mine) == 1; }));
}

void a_link_carries_bytes_both_ways_and_ends_with_its_peer(Checks& c) {
    auto listener = dv::sync::TcpListener::listen(0);
    if (!DVT_EXPECT(c, listener != nullptr)) return;
    dvb::Dialer dialer(kLoopback, listener->port());
    dialer.dial();
    std::atomic<uint32_t> arrivals{0};
    std::unique_ptr<dvb::NwLink> link;
    std::unique_ptr<dv::sync::Link> peer;
    for (auto deadline = Clock::now() + kPatience; (!link || !peer) && Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
        if (!link) link = dialer.take();
        if (!peer) peer = listener->accept();
    }
    if (!DVT_EXPECT(c, link && peer && link->up())) return;
    link->on_arrival([&] { arrivals += 1; });

    std::vector<std::byte> out(kProbeBytes);
    for (size_t i = 0; i < out.size(); ++i) out[i] = std::byte(i * 31);
    DVT_EXPECT(c, link->send(out.data(), out.size()));
    std::vector<std::byte> got;
    for (auto deadline = Clock::now() + kPatience; got.size() < out.size() && Clock::now() < deadline; std::this_thread::sleep_for(kTick))
        peer->recv(got);
    DVT_EXPECT(c, got == out);
    for (auto deadline = Clock::now() + kPatience; link->unsent() && Clock::now() < deadline;) std::this_thread::sleep_for(kTick);
    DVT_EXPECT(c, link->unsent() == 0);

    const std::byte back[] = {std::byte{1}, std::byte{2}, std::byte{3}};
    peer->send(back, sizeof(back));
    std::vector<std::byte> in;
    for (auto deadline = Clock::now() + kPatience; in.size() < sizeof(back) && Clock::now() < deadline; std::this_thread::sleep_for(kTick))
        link->recv(in);
    DVT_EXPECT(c, in == std::vector<std::byte>(back, back + sizeof(back)));
    DVT_EXPECT(c, arrivals.load() > 0);

    peer.reset();
    for (auto deadline = Clock::now() + kPatience; link->up() && Clock::now() < deadline;) std::this_thread::sleep_for(kTick);
    DVT_EXPECT(c, !link->up());
    DVT_EXPECT(c, !link->send(back, sizeof(back)));
}

void a_path_counts_as_gone_only_after_its_grace(Checks& c) {
    dvb::LinkPath path;
    DVT_EXPECT(c, !path.unviable_for(0));
    path.set_viable(false);
    DVT_EXPECT(c, path.unviable_for(0));
    DVT_EXPECT(c, !path.unviable_for(3600));
    path.set_viable(true);
    DVT_EXPECT(c, !path.unviable_for(0));
    path.set_better(true);
    DVT_EXPECT(c, path.better());
}

} // namespace dvt
