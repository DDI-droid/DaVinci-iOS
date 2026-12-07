#pragma once
#include <atomic>
#include <cstdint>
#include <swift/bridging>

namespace dv {
class World;
}

namespace dvb {
class Core;
}

void dvbRetain(dvb::Core* core);
void dvbRelease(dvb::Core* core);

namespace dvb {

// A core world owned by the app; Swift holds it by reference count.
class Core {
public:
    static Core* create(uint32_t elements, uint64_t reserveBytes) SWIFT_RETURNS_RETAINED;

    void step();
    uint64_t elementCount() const;
    uint64_t stepNumber() const;

private:
    Core() = default;
    ~Core();

    dv::World* world_ = nullptr;
    std::atomic<uint32_t> refs_{1};

    friend void ::dvbRetain(Core*);
    friend void ::dvbRelease(Core*);
} SWIFT_SHARED_REFERENCE(dvbRetain, dvbRelease);

} // namespace dvb
