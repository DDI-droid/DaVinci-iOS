#pragma once
#include <atomic>
#include <cstdint>
#include <memory>
#include <string>

#include "davinci/sync.hpp"

// The development link to the node over Network.framework: the core's Link on one TCP connection.
namespace dvb {

struct LinkSettings {
    uint32_t handshake_timeout_s = 5;
    uint32_t keepalive_idle_s = 5;
    uint32_t keepalive_interval_s = 2;
    uint32_t keepalive_count = 3;
    // Seconds of unanswered retransmissions before the node counts as gone.
    uint32_t drop_after_s = 10;
    // Delay before a retry: random up to retry_base_s * 2^(retries - 1), at most retry_cap_s (full jitter).
    double retry_base_s = 0.25;
    double retry_cap_s = 8;
    // A link whose path stays unusable this long is given up, so a new attempt can wait for a path.
    double unviable_grace_s = 5;
};

// What Network.framework says about a connection's path; written on its queue, read from any thread.
class LinkPath {
public:
    bool better() const { return better_.load(std::memory_order_relaxed); }
    bool unviable_for(double seconds) const;
    void set_viable(bool viable);
    void set_better(bool better) { better_.store(better, std::memory_order_relaxed); }

private:
    std::atomic<bool> better_{false};
    // Steady-clock nanoseconds when the path became unusable; 0 while it is usable.
    std::atomic<int64_t> unviable_since_{0};
};

class NwConnection;

class NwLink : public dv::sync::Link {
public:
    explicit NwLink(std::shared_ptr<NwConnection> connection);
    ~NwLink() override;
    bool send(const std::byte* p, size_t n) override;
    void recv(std::vector<std::byte>& into) override;
    bool up() const override;
    void close() override;
    void on_arrival(std::function<void()> f) override;
    // Bytes handed to the connection whose sends have not completed yet.
    size_t unsent() const override;
    // The session's cap on unsent bytes, past which the link closes.
    void limit(size_t max_unsent) override;
    std::shared_ptr<const LinkPath> path() const;

private:
    std::shared_ptr<NwConnection> connection_;
};

// Connects to one node: retries attempts that wait or fail with backoff, and hands each over once it is ready.
class Dialer {
public:
    Dialer(std::string host, uint16_t port, LinkSettings settings = {});
    ~Dialer();
    Dialer(const Dialer&) = delete;
    Dialer& operator=(const Dialer&) = delete;
    // Starts an attempt unless one is under way or waiting to be taken; retries after the first wait their backoff.
    void dial();
    // Cancels the attempt and any connection not yet taken; the next dial starts at once.
    void stop();
    // The connection once it is ready, or nullptr.
    std::unique_ptr<NwLink> take();
    // A link reached the board, so the next attempt starts at once.
    void reset_backoff();

private:
    struct Shared;
    std::shared_ptr<Shared> shared_;
};

} // namespace dvb
