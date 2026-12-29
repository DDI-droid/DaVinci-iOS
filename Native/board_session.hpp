#pragma once
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <variant>

#include "board_renderer.hpp"
#include "davinci/lib/board.hpp"
#include "davinci/lib/ink_interact.hpp"
#include "davinci/lib/interact.hpp"
#include "davinci/lib/lasso.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/lib/tree_sync.hpp"
#include "davinci/lib/wires.hpp"
#include "davinci/net/network.hpp"
#include "davinci/net/quic/quic_stack.hpp"
#include "davinci/net/streams.hpp"
#include "davinci/render/world_data.hpp"
#include "surfaces.hpp"

namespace dvb {

void log_to_system(const std::string& message);

// What one launch opens the board with.
struct Launch {
    // This iPad's private key as PEM, and the folder the stack reads it from.
    std::string key;
    std::string identity_dir;
    // The main node, as "host:port#key".
    std::string main_node;
    // This launch's number, never reused on the iPad.
    uint32_t number = 0;
};

// This iPad's tree: its world and library, kept in step with the main node's copy over the core's network, and only in memory.
// It holds no board until it joins the main node and gets the one open there. When the connection drops the board stays, and
// what changes meanwhile goes out once it is back. When the main node has another board open, this one goes and that one comes.
// Every call is made on the thread that steps the board.
class BoardSession {
public:
    struct Settings {
        dv::sync::Timing timing;
        dv::input::RouterSettings input;
        dv::input::InteractSettings interact;
        dv::ink_input::Settings ink;
        // Tests only: the app runs the stack on the core's own settings.
        std::function<void(dv::net::QuicConfig&)> tune;
        std::function<void(const std::string&)> report = log_to_system;
    };

    BoardSession(Launch launch, Settings settings);
    ~BoardSession();
    BoardSession(const BoardSession&) = delete;
    BoardSession& operator=(const BoardSession&) = delete;

    using NextFrame = std::function<BoardRenderer::Frame()>;
    // One step, whose last system, dv.render, draws into the frame it asks for: the result, or none when it drew nothing.
    std::optional<dv::render::RenderResult> step(const NextFrame& next_frame = {});
    // The app is left: what is changed from now on doesn't keep it from being suspended.
    void leave() { left_at_ = world_->step_number(); }
    // Closes the connection and stops stepping, for an app about to be suspended; the board and its unsent changes stay in memory.
    void suspend();
    void resume();
    bool suspended() const { return suspended_; }
    // The same main node, found at another "host:port"; its key stays the one the connection must prove.
    void set_address(const std::string& address);
    // The code of a pairing link of this main node, 32 hex digits, which it is shown if it needs one.
    void pair(std::string code) { code_ = std::move(code); }
    // Where the main node is dialed: the address given, or the one in use when it opened another board.
    const std::string& address() const { return address_; }

    // The link is up, and this iPad's tree holds the main node's copy and is live.
    bool joined() const { return !suspended_ && connected() && sync_->joined(); }
    // The main node has saved every change this iPad made.
    bool drained() const { return sync_->outbox() == 0; }
    // Stepping on would save nothing more that was changed before the app was left: the main node has it, or is not reached.
    bool ready_to_suspend() const { return !joined() || (left_at_ ? sync_->saved_through(*left_at_) : drained()); }
    // The main node turned this iPad away: it isn't paired, or no longer is.
    bool not_paired() const { return network_->not_paired(); }
    // Why the main node is not reached; empty while joined or before the first attempt ends.
    std::string problem() const;

    // The main node's board this iPad has open; 0 until it joins.
    uint64_t board_id() const { return sync_->board(); }
    // This iPad's machine entity, and the board entity the main node made under it; none until they are here.
    dv::Id machine() const;
    dv::Id board() const { return dv::machines::own_board(*world_); }
    dv::Id view_entity() const { return parts_.view; }

    // One input record with its screen point, made by this iPad's touch or Pencil; dropped until its parts are here, and
    // while suspended unless it ends a touch.
    void feed(dv::input::Input in, dv::input::Source category);
    // A frame went to the screen: records fed from now on carry the board step it showed.
    void frame_shown();
    // The view's size in points, its pixels per point and its refresh rate, kept on this iPad's screen part.
    void set_screen(dv::Vec2 points, float scale, float refresh_hz);
    dv::render::ViewParams view() const;
    const dv::input::RouterSettings& input_settings() const { return settings_.input; }
    void set_input_settings(const dv::input::RouterSettings& s);
    // The Pencil's tool from now on: the ready-made tool entity of its kind, a child of this iPad's view, active on that view.
    using Tool = std::variant<dv::ink_input::InkTool, dv::input::ObjectEraser, dv::ink_input::PartialEraser, dv::input::Lasso>;
    void use_tool(const Tool& tool);
    const std::optional<Tool>& tool() const { return tool_; }
    // Nanoseconds since the session opened, from the platform's uptime clock in seconds (UIKit's event clock).
    uint64_t input_time(double uptime_seconds) const;
    // A contact's pointer for the life of the board: this launch's number above the app's count of this launch's contacts.
    dv::input::PointerId pointer(uint32_t contact) const { return dv::input::PointerId(launch_.number) << kContactBits | contact; }

    // Opens the GPU, once; false, saying why, when it cannot. The renderer then draws whichever board is open.
    bool open_renderer(std::string* error);
    BoardRenderer* renderer() { return renderer_.get(); }

    // These go when another board opens.
    dv::World& world() { return *world_; }
    dv::board::Library& library() { return *library_; }
    dv::sync::TreeSync* sync() { return sync_.get(); }
    dv::input::Router* router() { return router_.get(); }

private:
    // This iPad's inputs, screen and view, children of its machine entity.
    struct Parts {
        dv::Id touch, pencil, screen, view;
    };

    bool connected() const { return network_->epoch(network_->main_link()) != 0; }
    std::string endpoint() const { return address_ + "#" + main_key_; }
    void open();
    void close();
    void open_link();
    void use_code();
    void show_board();
    void render();
    void tend_parts();
    Parts find_parts(dv::Id machine) const;
    void make_missing(dv::Id machine, Parts& parts);
    dv::Id make_source(dv::Id machine, dv::input::Source category);
    void open_router();
    void write_screen();
    void write_tool();
    template <class T> void put(dv::Id entity, const T& value);
    void report_problem();

    static constexpr unsigned kContactBits = 32;

    Launch launch_;
    std::string address_, main_key_;
    // Until the network has it, or the main node let this iPad in without it.
    std::string code_;
    Settings settings_;
    std::string identity_error_;
    dv::net::QuicIdentity identity_;
    std::unique_ptr<dv::World> world_;
    std::unique_ptr<dv::net::QuicStack> stack_;
    std::unique_ptr<dv::net::Network> network_;
    std::unique_ptr<dv::sync::TreeSync> sync_;
    std::unique_ptr<dv::wires::Wires> wires_;
    std::unique_ptr<dv::streams::Streams> streams_;
    std::unique_ptr<dv::board::Library> library_;
    bool suspended_ = false;
    // The step the app was left in, until it is back.
    std::optional<uint64_t> left_at_;
    Parts parts_;
    bool parts_made_ = false;
    bool problem_reported_ = false;
    // Holds outlive the router whose recognizers claim them.
    std::unique_ptr<dv::input::LocalHolds> holds_;
    std::unique_ptr<dv::input::Router> router_;
    std::unique_ptr<BoardRenderer> renderer_;
    std::unique_ptr<Surfaces> surfaces_;
    // Of the step that is running: when it began, where its frame comes from, and what drawing it came to.
    uint64_t step_ns_ = 0;
    NextFrame next_frame_;
    std::optional<dv::render::RenderResult> drawn_;
    dv::Screen screen_;
    std::optional<Tool> tool_;
    uint64_t opened_ns_;
};

} // namespace dvb
