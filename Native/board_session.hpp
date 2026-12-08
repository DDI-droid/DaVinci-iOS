#pragma once
#include <functional>
#include <memory>
#include <string>

#include "davinci/lib/board.hpp"
#include "davinci/save.hpp"
#include "davinci/sync_client.hpp"
#include "nw_link.hpp"

namespace dvb {

// Where the node listens for this iPad; an empty host keeps the board offline.
struct NodeAddress {
    std::string host;
    uint16_t port = 0;
};

void log_to_system(const std::string& message);

// The iPad's copy of one board: its world and library, saved in a folder, kept in step with the node over the dev link.
// Every call is made on the thread that steps the board.
class BoardSession {
public:
    struct Settings {
        LinkSettings link;
        dv::sync::Timing timing;
        dv::save::Config save;
        std::function<void(const std::string&)> report = log_to_system;
    };

    // device_key is this iPad's lasting id; the folder holds the saved world and the session file and belongs to one key.
    BoardSession(uint64_t device_key, std::string folder, Settings settings);
    ~BoardSession();
    BoardSession(const BoardSession&) = delete;
    BoardSession& operator=(const BoardSession&) = delete;

    void set_node(NodeAddress node);
    void step();
    // Stops dialing, closes the link and makes everything durable, for an app about to be suspended.
    void suspend();
    void resume();
    bool suspended() const { return !saver_; }
    // The node holds every change this iPad made, on disk.
    bool drained() const { return client_->outbox() == 0; }

    dv::World& world() { return *world_; }
    dv::sync::Client& client() { return *client_; }
    const std::string& folder() const { return folder_; }

private:
    void claim_folder();
    void open_world();
    void open_saver();
    void tend_link();

    uint64_t key_;
    std::string folder_;
    Settings settings_;
    std::unique_ptr<dv::World> world_;
    std::unique_ptr<dv::sync::Client> client_;
    std::unique_ptr<dv::board::Library> library_;
    std::unique_ptr<dv::save::Saver> saver_;
    std::unique_ptr<Dialer> dialer_;
    std::shared_ptr<const LinkPath> path_;
};

} // namespace dvb
