#import <XCTest/XCTest.h>

#include <cstring>

#include "apple/metal_device.hpp"
#include "davinci/render/colour.hpp"

// The core's Metal backend, as the app builds it, on the iPad's GPU (the simulator's on CI).
@interface MetalDeviceTests : XCTestCase
@end

@implementation MetalDeviceTests

- (void)testTheMetalDeviceClearsATargetInTheWorkingFormatAndReadsItBack {
    using namespace dv::render;
    constexpr uint32_t kSide = 8;
    std::string error;
    std::unique_ptr<MetalDevice> device = MetalDevice::open(&error);
    XCTAssertTrue(device != nullptr, @"%s", error.c_str());
    if (!device) return;
    XCTAssertFalse(device->clip_y_down());
    DeviceHandle target = device->create_texture({kSide, kSide, kWorkingFormat, kUseAttachment});
    RenderPassInfo pass;
    pass.colors = {{target, Load::Clear, {0.25f, 0.5f, 0.75f, 1}}};
    pass.uses = {{target, Access::Color}};
    pass.width = pass.height = kSide;
    device->begin_render_pass(pass);
    device->end_render_pass();
    std::string failed;
    XCTAssertTrue(device->submit(&failed), @"%s", failed.c_str());
    std::vector<std::byte> pixels;
    XCTAssertTrue(device->read_texture(target, pixels));
    const uint16_t want[4] = {dv::render::to_half(0.25f), dv::render::to_half(0.5f), dv::render::to_half(0.75f), dv::render::to_half(1)};
    XCTAssertEqual(pixels.size(), size_t(kSide) * kSide * sizeof(want));
    for (size_t at = 0; at + sizeof(want) <= pixels.size(); at += sizeof(want))
        XCTAssertEqual(std::memcmp(pixels.data() + at, want, sizeof(want)), 0, @"pixel %zu", at / sizeof(want));
    XCTAssertEqual(device->errors(), 0u, @"%s", device->first_error().c_str());
    device->destroy(target);
}

@end
