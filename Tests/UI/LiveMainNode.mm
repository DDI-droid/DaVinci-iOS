#import "LiveMainNode.h"

#include <atomic>
#include <future>
#include <mutex>
#include <thread>

#include "../Native/rig.hpp"
#include "davinci/lib/ink_interact.hpp"

@implementation LiveMainNode {
    std::thread _thread;
    std::atomic<bool> _stopping;
    std::mutex _mutex;
    NSArray<NSNumber *> *_pen;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pen = @[];
    std::promise<std::string> endpoint;
    std::future<std::string> known = endpoint.get_future();
    __unsafe_unretained LiveMainNode *unretained = self;
    _thread = std::thread([unretained, endpoint = std::move(endpoint)]() mutable {
        dvt::MainNode node;
        endpoint.set_value(node.endpoint());
        for (; !unretained->_stopping; std::this_thread::sleep_for(dvt::kTick)) {
            @autoreleasepool {
                node.step();
                [unretained takePenOf:node.world()];
            }
        }
    });
    _link = [NSString stringWithUTF8String:known.get().c_str()];
    return self;
}

- (void)takePenOf:(dv::World &)world {
    NSArray<NSNumber *> *pen = @[];
    world.query<const dv::input::ActiveTool>().each([&](dv::Id view, const dv::input::ActiveTool &) {
        const auto *tool = dv::input::active_tool<dv::ink_input::InkTool>(world, view);
        if (tool) pen = @[ @(tool->brush.color.x), @(tool->brush.color.y), @(tool->brush.color.z) ];
    });
    std::lock_guard lock(_mutex);
    _pen = pen;
}

- (NSArray<NSNumber *> *)pen {
    std::lock_guard lock(_mutex);
    return _pen;
}

- (void)stop {
    _stopping = true;
    if (_thread.joinable()) _thread.join();
}

- (void)dealloc {
    [self stop];
}

@end
