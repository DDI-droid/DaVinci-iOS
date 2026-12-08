#include "board_session.hpp"

#include <os/log.h>

#include <filesystem>
#include <fstream>

namespace dvb {

namespace {

// The node gives this iPad its device number when it first joins; until then its world uses none.
constexpr uint16_t kDeviceBeforePairing = 0;
// The saved world cannot record its board's id yet: the sync client does not name it.
constexpr uint64_t kBoardNotNamed = 0;

std::string world_dir(const std::string& folder) { return folder + "/world"; }
std::string session_dir(const std::string& folder) { return folder + "/session"; }
std::string key_file(const std::string& folder) { return folder + "/device-key"; }

} // namespace

void log_to_system(const std::string& message) { os_log_error(OS_LOG_DEFAULT, "DaVinci: %{public}s", message.c_str()); }

BoardSession::BoardSession(uint64_t device_key, std::string folder, Settings settings)
    : key_(device_key), folder_(std::move(folder)), settings_(std::move(settings)) {
    claim_folder();
    open_world();
    open_saver();
}

BoardSession::~BoardSession() { suspend(); }

// A folder written under another device key holds another device's elements, so it starts over.
void BoardSession::claim_folder() {
    std::string held;
    if (std::ifstream in(key_file(folder_)); in) std::getline(in, held);
    if (held == std::to_string(key_)) return;
    std::error_code ignored;
    std::filesystem::remove_all(folder_, ignored);
    std::filesystem::create_directories(folder_, ignored);
    std::ofstream(key_file(folder_), std::ios::trunc) << key_;
}

// The saved copy if it reads back, else a fresh world that joins from the node's board.
void BoardSession::open_world() {
    std::string saved = world_dir(folder_);
    dv::save::Loaded loaded = dv::save::load(saved);
    if (!loaded.error.empty()) {
        settings_.report("board: the saved copy in " + saved + " cannot be read (" + loaded.error + "); joining afresh");
        std::error_code ignored;
        std::filesystem::remove_all(saved, ignored);
        std::filesystem::remove_all(session_dir(folder_), ignored);
    }
    if (!loaded.warning.empty()) settings_.report("board: " + loaded.warning);
    world_ = loaded.world ? std::move(loaded.world) : dv::World::create(kDeviceBeforePairing);
    world_->on_error = settings_.report;
    world_->payloads().backing = [saved](dv::Hash128 h, std::vector<std::byte>& out) { return dv::save::load_payload(saved, h, out); };
    client_ = std::make_unique<dv::sync::Client>(*world_, key_, settings_.timing, session_dir(folder_));
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
}

void BoardSession::open_saver() { saver_ = std::make_unique<dv::save::Saver>(*world_, world_dir(folder_), kBoardNotNamed, settings_.save); }

void BoardSession::set_node(NodeAddress node) {
    dialer_.reset();
    path_.reset();
    client_->disconnect();
    if (!node.host.empty()) dialer_ = std::make_unique<Dialer>(std::move(node.host), node.port, settings_.link);
}

void BoardSession::step() {
    if (suspended()) return;
    tend_link();
    world_->step();
}

// Hands a ready connection to the client, dials while offline, and moves off a path that is gone or no longer best.
void BoardSession::tend_link() {
    if (!dialer_) return;
    if (std::unique_ptr<NwLink> link = dialer_->take()) {
        path_ = link->path();
        client_->connect(std::move(link));
        return;
    }
    if (!client_->online()) return dialer_->dial();
    if (client_->joined()) dialer_->reset_backoff();
    if (path_ && path_->unviable_for(settings_.link.unviable_grace_s)) client_->disconnect();
    else if (path_ && path_->better()) dialer_->dial();
}

// Closing the saver records a clean stop: iOS usually ends a suspended app without warning.
void BoardSession::suspend() {
    if (suspended()) return;
    if (dialer_) dialer_->stop();
    path_.reset();
    client_->disconnect();
    client_->flush_storage();
    saver_.reset();
}

void BoardSession::resume() {
    if (suspended()) open_saver();
}

} // namespace dvb
