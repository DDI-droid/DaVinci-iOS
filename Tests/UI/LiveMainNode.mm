#import "LiveMainNode.h"

#include <atomic>
#include <future>
#include <mutex>
#include <thread>

#include "../Native/rig.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/lib/ink_interact.hpp"

static NSArray<NSNumber *> *colourOf(const dv::ink::Brush &brush) { return @[ @(brush.color.x), @(brush.color.y), @(brush.color.z) ]; }

@implementation LiveMainNode {
    std::thread _thread;
    std::atomic<bool> _stopping;
    std::mutex _mutex;
    NSArray<NSNumber *> *_pen;
    NSArray<NSArray<NSNumber *> *> *_strokes;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pen = @[];
    _strokes = @[];
    std::promise<std::string> endpoint;
    std::future<std::string> known = endpoint.get_future();
    __unsafe_unretained LiveMainNode *unretained = self;
    _thread = std::thread([unretained, endpoint = std::move(endpoint)]() mutable {
        dvt::MainNode node;
        endpoint.set_value(node.endpoint());
        for (; !unretained->_stopping; std::this_thread::sleep_for(dvt::kTick)) {
            @autoreleasepool {
                node.step();
                [unretained takeInkOf:node.world()];
            }
        }
    });
    _link = [NSString stringWithUTF8String:known.get().c_str()];
    return self;
}

- (void)takeInkOf:(dv::World &)world {
    NSArray<NSNumber *> *pen = @[];
    world.query<const dv::input::ActiveTool>().each([&](dv::Id view, const dv::input::ActiveTool &) {
        const auto *tool = dv::input::active_tool<dv::ink_input::InkTool>(world, view);
        if (tool) pen = colourOf(tool->brush);
    });
    NSMutableArray<NSArray<NSNumber *> *> *strokes = [NSMutableArray array];
    world.query<const dv::ink::Stroke>().each([&](dv::Id, const dv::ink::Stroke &stroke) {
        if (stroke.complete) [strokes addObject:colourOf(stroke.brush)];
    });
    std::lock_guard lock(_mutex);
    _pen = pen;
    _strokes = strokes;
}

- (NSArray<NSNumber *> *)pen {
    std::lock_guard lock(_mutex);
    return _pen;
}

- (NSArray<NSArray<NSNumber *> *> *)strokes {
    std::lock_guard lock(_mutex);
    return _strokes;
}

- (void)stop {
    _stopping = true;
    if (_thread.joinable()) _thread.join();
}

- (void)dealloc {
    [self stop];
}

@end
