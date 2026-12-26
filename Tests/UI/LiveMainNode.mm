#import "LiveMainNode.h"

#include <algorithm>
#include <atomic>
#include <future>
#include <mutex>
#include <thread>

#include "../Native/rig.hpp"
#include "davinci/lib/ink.hpp"

@implementation LiveMainNode {
    std::thread _thread;
    std::atomic<bool> _stopping;
    std::mutex _mutex;
    NSMutableArray<UIColor *> *_finished;
}

- (instancetype)initWithShaders:(NSString *)folder {
    if (!(self = [super init])) return nil;
    _finished = [NSMutableArray array];
    std::promise<std::string> endpoint;
    std::future<std::string> known = endpoint.get_future();
    __unsafe_unretained LiveMainNode *unretained = self;
    _thread = std::thread([unretained, resources = std::string(folder.UTF8String), endpoint = std::move(endpoint)]() mutable {
        dvt::MainNode node;
        dvt::Checks checks;
        checks.resources = resources;
        dvt::give_scene(checks, node);
        for (const std::string &failure : checks.failures) NSLog(@"the main node: %s", failure.c_str());
        endpoint.set_value(node.endpoint());
        std::vector<dv::Id> seen;
        for (; !unretained->_stopping; std::this_thread::sleep_for(dvt::kTick)) {
            @autoreleasepool {
                node.step();
                [unretained takeFinishedStrokesOf:node.world() after:seen];
            }
        }
    });
    _link = [NSString stringWithUTF8String:known.get().c_str()];
    return self;
}

- (void)takeFinishedStrokesOf:(dv::World &)world after:(std::vector<dv::Id> &)seen {
    for (dv::Id id : dvt::strokes_of(world)) {
        const dv::ink::Stroke *stroke = world.get<dv::ink::Stroke>(id);
        if (!stroke->complete || world.has<dv::ink::Unfinished>(id) || std::find(seen.begin(), seen.end(), id) != seen.end()) continue;
        seen.push_back(id);
        const dv::Vec4 c = stroke->brush.color;
        std::lock_guard lock(_mutex);
        [_finished addObject:[UIColor colorWithRed:c.x green:c.y blue:c.z alpha:c.w]];
    }
}

- (NSArray<UIColor *> *)strokes {
    std::lock_guard lock(_mutex);
    return [_finished copy];
}

- (void)stop {
    _stopping = true;
    if (_thread.joinable()) _thread.join();
}

- (void)dealloc {
    [self stop];
}

@end
