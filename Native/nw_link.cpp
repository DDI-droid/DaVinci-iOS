#include "nw_link.hpp"

#include <Network/Network.h>
#include <dispatch/dispatch.h>

#include <algorithm>
#include <chrono>
#include <mutex>
#include <random>
#include <vector>

#include "davinci/session.hpp"
#include "davinci/tcp.hpp"

namespace dvb {

namespace {

constexpr uint32_t kReceiveChunk = 64 << 10;
constexpr const char* kQueueLabel = "davinci.devlink";

int64_t now_ns() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

void configure_tcp(nw_protocol_options_t tcp, const LinkSettings& s) {
    nw_tcp_options_set_no_delay(tcp, true);
    nw_tcp_options_set_enable_keepalive(tcp, true);
    nw_tcp_options_set_keepalive_idle_time(tcp, s.keepalive_idle_s);
    nw_tcp_options_set_keepalive_interval(tcp, s.keepalive_interval_s);
    nw_tcp_options_set_keepalive_count(tcp, s.keepalive_count);
    nw_tcp_options_set_connection_timeout(tcp, s.handshake_timeout_s);
    nw_tcp_options_set_retransmit_connection_drop_time(tcp, s.drop_after_s);
}

nw_connection_t create_connection(const std::string& host, uint16_t port, const LinkSettings& s) {
    nw_endpoint_t endpoint = nw_endpoint_create_host(host.c_str(), std::to_string(port).c_str());
    LinkSettings settings = s;
    nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                             ^(nw_protocol_options_t tcp) { configure_tcp(tcp, settings); });
    nw_parameters_set_service_class(params, nw_service_class_responsive_data);
    nw_connection_t c = nw_connection_create(endpoint, params);
    nw_release(endpoint);
    nw_release(params);
    return c;
}

} // namespace

bool LinkPath::unviable_for(double seconds) const {
    int64_t since = unviable_since_.load(std::memory_order_relaxed);
    return since && double(now_ns() - since) >= seconds * 1e9;
}

void LinkPath::set_viable(bool viable) {
    if (viable) unviable_since_.store(0, std::memory_order_relaxed);
    else {
        int64_t none = 0;
        unviable_since_.compare_exchange_strong(none, now_ns(), std::memory_order_relaxed);
    }
}

// One nw_connection: its callbacks hold it weakly, so it ends with its last owner.
class NwConnection : public std::enable_shared_from_this<NwConnection> {
public:
    enum class Event { Ready, Waiting, Failed };
    using Listener = std::function<void(NwConnection&, Event)>;

    static std::shared_ptr<NwConnection> open(const std::string& host, uint16_t port, const LinkSettings& s, dispatch_queue_t queue,
                                              Listener listener) {
        auto c = std::shared_ptr<NwConnection>(new NwConnection(create_connection(host, port, s), std::move(listener)));
        c->start(queue);
        return c;
    }

    ~NwConnection() {
        nw_connection_cancel(conn_);
        nw_release(conn_);
    }

    bool send(const std::byte* p, size_t n) {
        if (!open_.load()) return false;
        if (n == 0) return true;
        if (in_flight_.load() + n > max_unsent_.load()) {
            close();
            return false;
        }
        dispatch_data_t data = dispatch_data_create(p, n, nullptr, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        in_flight_ += n;
        std::weak_ptr<NwConnection> weak = weak_from_this();
        nw_connection_send(conn_, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
            if (auto self = weak.lock()) self->sent(n, error);
        });
        dispatch_release(data);
        return true;
    }

    void take_received(std::vector<std::byte>& into) {
        std::lock_guard<std::mutex> g(m_);
        into.insert(into.end(), inbox_.begin(), inbox_.end());
        inbox_.clear();
    }

    bool up() const { return open_.load(); }
    size_t unsent() const { return in_flight_.load(); }
    void limit(size_t max_unsent) { max_unsent_.store(max_unsent); }

    void close() {
        open_.store(false);
        nw_connection_cancel(conn_);
    }

    void on_arrival(std::function<void()> f) {
        std::lock_guard<std::mutex> g(m_);
        arrival_ = std::move(f);
    }

    const std::shared_ptr<LinkPath>& path() const { return path_; }

private:
    NwConnection(nw_connection_t conn, Listener listener) : conn_(conn), listener_(std::move(listener)) {}

    void start(dispatch_queue_t queue) {
        std::weak_ptr<NwConnection> weak = weak_from_this();
        nw_connection_set_state_changed_handler(conn_, ^(nw_connection_state_t state, nw_error_t) {
            if (auto self = weak.lock()) self->on_state(state);
        });
        nw_connection_set_viability_changed_handler(conn_, ^(bool viable) {
            if (auto self = weak.lock()) self->path_->set_viable(viable);
        });
        nw_connection_set_better_path_available_handler(conn_, ^(bool better) {
            if (auto self = weak.lock()) self->path_->set_better(better);
        });
        nw_connection_set_queue(conn_, queue);
        nw_connection_start(conn_);
    }

    void on_state(nw_connection_state_t state) {
        switch (state) {
        case nw_connection_state_ready:
            open_.store(true);
            receive_next();
            return listener_(*this, Event::Ready);
        case nw_connection_state_waiting: return listener_(*this, Event::Waiting);
        case nw_connection_state_failed:
            close();
            return listener_(*this, Event::Failed);
        case nw_connection_state_cancelled: open_.store(false); return;
        default: return;
        }
    }

    // A receive is always pending, so the stream ending is seen at once.
    void receive_next() {
        std::weak_ptr<NwConnection> weak = weak_from_this();
        nw_connection_receive(conn_, 1, kReceiveChunk, ^(dispatch_data_t content, nw_content_context_t, bool complete, nw_error_t error) {
            if (auto self = weak.lock()) self->received(content, complete || error);
        });
    }

    void received(dispatch_data_t content, bool ended) {
        if (content) {
            std::function<void()> notify;
            {
                std::lock_guard<std::mutex> g(m_);
                std::vector<std::byte>* inbox = &inbox_;
                dispatch_data_apply(content, ^bool(dispatch_data_t, size_t, const void* bytes, size_t size) {
                    auto b = static_cast<const std::byte*>(bytes);
                    inbox->insert(inbox->end(), b, b + size);
                    return true;
                });
                notify = arrival_;
            }
            if (notify) notify();
        }
        if (ended) return close();
        receive_next();
    }

    void sent(size_t n, nw_error_t error) {
        in_flight_ -= n;
        if (error) close();
    }

    nw_connection_t conn_;
    Listener listener_;
    std::shared_ptr<LinkPath> path_ = std::make_shared<LinkPath>();
    std::atomic<bool> open_{false};
    std::atomic<size_t> in_flight_{0};
    std::atomic<size_t> max_unsent_{dv::sync::Timing{}.max_unsent};
    std::mutex m_;
    std::vector<std::byte> inbox_;
    std::function<void()> arrival_;
};

NwLink::NwLink(std::shared_ptr<NwConnection> connection) : connection_(std::move(connection)) {}

NwLink::~NwLink() { close(); }

bool NwLink::send(const std::byte* p, size_t n) { return connection_->send(p, n); }

void NwLink::recv(std::vector<std::byte>& into) { connection_->take_received(into); }

bool NwLink::up() const { return connection_->up(); }

void NwLink::close() { connection_->close(); }

void NwLink::on_arrival(std::function<void()> f) { connection_->on_arrival(std::move(f)); }

size_t NwLink::unsent() const { return connection_->unsent(); }

void NwLink::limit(size_t max_unsent) { connection_->limit(max_unsent); }

std::shared_ptr<const LinkPath> NwLink::path() const { return connection_->path(); }

// The dialer's state, shared weakly with connection callbacks and scheduled retries on its queue.
struct Dialer::Shared {
    std::string host;
    uint16_t port = 0;
    LinkSettings settings;
    dispatch_queue_t queue = dispatch_queue_create(kQueueLabel, DISPATCH_QUEUE_SERIAL);
    std::mutex m;
    std::shared_ptr<NwConnection> attempt, ready;
    // Attempts since a link last reached the board.
    uint32_t retries = 0;
    // Raised by stop, so attempts scheduled before it never start.
    uint64_t generation = 0;
    bool scheduled = false;
    std::mt19937_64 random{std::random_device{}()};

    ~Shared() { dispatch_release(queue); }

    double backoff_locked() {
        if (retries == 0) return 0;
        double ceiling = std::min(settings.retry_cap_s, settings.retry_base_s * double(uint64_t(1) << std::min<uint32_t>(retries - 1, 30)));
        return std::uniform_real_distribution<double>(0, ceiling)(random);
    }

    static void schedule_locked(const std::shared_ptr<Shared>& s) {
        double delay = s->backoff_locked();
        s->retries += 1;
        s->scheduled = true;
        std::weak_ptr<Shared> weak = s;
        uint64_t generation = s->generation;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(delay * double(NSEC_PER_SEC))), s->queue, ^{
            if (auto shared = weak.lock()) start_attempt(shared, generation);
        });
    }

    static void start_attempt(const std::shared_ptr<Shared>& s, uint64_t generation) {
        std::lock_guard<std::mutex> g(s->m);
        if (generation != s->generation || !s->scheduled) return;
        s->scheduled = false;
        std::weak_ptr<Shared> weak = s;
        s->attempt = NwConnection::open(s->host, s->port, s->settings, s->queue, [weak](NwConnection& c, NwConnection::Event e) {
            if (auto shared = weak.lock()) on_event(shared, c, e);
        });
    }

    // An attempt that waits (no path, or refused) or fails is replaced by a fresh one after the backoff.
    static void on_event(const std::shared_ptr<Shared>& s, NwConnection& c, NwConnection::Event e) {
        std::lock_guard<std::mutex> g(s->m);
        if (s->attempt.get() != &c) return;
        if (e == NwConnection::Event::Ready) {
            s->ready = std::move(s->attempt);
            return;
        }
        s->attempt->close();
        s->attempt.reset();
        schedule_locked(s);
    }
};

Dialer::Dialer(std::string host, uint16_t port, LinkSettings settings) : shared_(std::make_shared<Shared>()) {
    shared_->host = std::move(host);
    shared_->port = port;
    shared_->settings = settings;
}

Dialer::~Dialer() { stop(); }

void Dialer::dial() {
    std::lock_guard<std::mutex> g(shared_->m);
    if (shared_->attempt || shared_->ready || shared_->scheduled) return;
    Shared::schedule_locked(shared_);
}

void Dialer::stop() {
    std::lock_guard<std::mutex> g(shared_->m);
    shared_->generation += 1;
    shared_->scheduled = false;
    shared_->retries = 0;
    for (auto* c : {&shared_->attempt, &shared_->ready})
        if (*c) {
            (*c)->close();
            c->reset();
        }
}

std::unique_ptr<NwLink> Dialer::take() {
    std::lock_guard<std::mutex> g(shared_->m);
    std::shared_ptr<NwConnection> ready = std::move(shared_->ready);
    if (!ready || !ready->up()) return nullptr;
    return std::make_unique<NwLink>(std::move(ready));
}

void Dialer::reset_backoff() {
    std::lock_guard<std::mutex> g(shared_->m);
    shared_->retries = 0;
}

} // namespace dvb
