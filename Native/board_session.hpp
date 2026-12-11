#pragma once
#include <functional>
#include <memory>
#include <string>

#include "davinci/lib/board.hpp"
#include "davinci/lib/ink_interact.hpp"
#include "davinci/lib/interact.hpp"
#include "davinci/render/world_data.hpp"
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
        dv::input::RouterSettings input;
        dv::input::InteractSettings interact;
        dv::ink_input::Settings ink;
        std::function<void(const std::string&)> report = log_to_system;
    };

    // device_key is this iPad's lasting id and launch this launch's number, never reused on the iPad; the folder holds
    // the saved world and the session file and belongs to one key.
    BoardSession(uint64_t device_key, uint32_t launch, std::string folder, Settings settings);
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

    // One input record with its screen point; routed once this iPad has its viewer element, else dropped.
    void feed(dv::input::Input in);
    // A frame went to the screen: records fed from now on carry the board step it showed.
    void frame_shown();
    // The view's size in points and pixels per point, kept on this iPad's viewer element.
    void set_screen(dv::Vec2 points, float scale);
    const dv::input::RouterSettings& input_settings() const { return settings_.input; }
    void set_input_settings(const dv::input::RouterSettings& s);
    // Nanoseconds since the session opened, from the platform's uptime clock in seconds (UIKit's event clock).
    uint64_t input_time(double uptime_seconds) const;
    // A contact's pointer for the life of the board: this launch's number above the app's count of this launch's contacts.
    dv::input::PointerId pointer(uint32_t contact) const { return dv::input::PointerId(launch_) << kContactBits | contact; }

    // What this iPad shows: its viewer element's camera and zoom on the screen as laid out now; before pairing, the
    // board's origin at the centre.
    dv::render::ViewParams view();

    dv::World& world() { return *world_; }
    dv::board::Library& library() { return *library_; }
    dv::sync::Client& client() { return *client_; }
    dv::input::Router* router() { return router_.get(); }
    const std::string& folder() const { return folder_; }

private:
    void claim_folder();
    void open_world();
    void open_saver();
    void tend_link();
    void tend_router();
    void write_screen();

    static constexpr unsigned kContactBits = 32;

    uint64_t key_;
    uint32_t launch_;
    std::string folder_;
    Settings settings_;
    std::unique_ptr<dv::World> world_;
    std::unique_ptr<dv::sync::Client> client_;
    std::unique_ptr<dv::board::Library> library_;
    std::unique_ptr<dv::save::Saver> saver_;
    std::unique_ptr<Dialer> dialer_;
    std::shared_ptr<const LinkPath> path_;
    // Holds outlive the router whose recognizers claim them.
    std::unique_ptr<dv::input::LocalHolds> holds_;
    std::unique_ptr<dv::input::Router> router_;
    // Unknown until the view lays out.
    dv::Vec2 screen_{};
    float scale_ = 1;
    uint64_t opened_ns_;
};

} // namespace dvb
