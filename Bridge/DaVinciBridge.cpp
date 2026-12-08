#include "DaVinciBridge.hpp"

#include "davinci/world.hpp"

namespace dvb {

struct Spin {
    float angle;
    float speed;
};

} // namespace dvb

DV_FIELDS(dvb::Spin, angle, speed)

namespace dvb {

// Device 0 is the node; the iPad's real number comes from the node once they sync.
constexpr uint16_t kLocalDevice = 1;

Core* Core::create(uint32_t elements, uint64_t reserveBytes) {
    auto* core = new Core();
    core->world_ = dv::World::create(kLocalDevice, reserveBytes).release();
    dv::World& w = *core->world_;
    w.system("spin", [](dv::World& world) {
        world.query<Spin>().each([](dv::Id, Spin& s) { s.angle += s.speed; });
    });
    for (uint32_t i = 0; i < elements; ++i) w.set(w.create(), Spin{0.0f, 0.001f * float(i % 360)});
    return core;
}

Core::~Core() { delete world_; }

void Core::step() { world_->step(); }

uint64_t Core::elementCount() const { return world_->store().index.live; }

uint64_t Core::stepNumber() const { return world_->step_number(); }

} // namespace dvb

void dvbRetain(dvb::Core* core) { core->refs_.fetch_add(1, std::memory_order_relaxed); }

void dvbRelease(dvb::Core* core) {
    if (core->refs_.fetch_sub(1, std::memory_order_acq_rel) == 1) delete core;
}
