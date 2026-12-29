#import "LiveMainNode.h"

#include <atomic>
#include <future>
#include <mutex>
#include <thread>
#include <vector>

#include "../Native/rig.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/lib/ink_interact.hpp"
#include "davinci/lib/machines.hpp"

static NSArray<NSNumber *> *colourOf(const dv::ink::Brush &brush) { return @[ @(brush.color.x), @(brush.color.y), @(brush.color.z) ]; }

static void makeGreen(dv::World &world) {
    std::vector<dv::Id> boards;
    world.query<const dv::IPad>().each([&](dv::Id ipad, const dv::IPad &) { boards.push_back(dv::machines::board_of(world, ipad)); });
    for (const dv::Id board : boards)
        if (board && !world.has<dv::board::Background>(board)) world.set(board, dv::board::Background{{0, 1, 0, 1}});
}

@implementation LiveMainNode {
    dvt::PairedList _list;
    std::thread _thread;
    std::atomic<bool> _stopping, _green;
    std::mutex _mutex;
    NSArray<NSNumber *> *_pen;
    NSArray<NSArray<NSNumber *> *> *_strokes;
}

- (instancetype)init {
    return [self initWithList:NO];
}

- (instancetype)initWithList:(BOOL)list {
    if (!(self = [super init])) return nil;
    _pen = @[];
    _strokes = @[];
    std::promise<std::string> endpoint;
    std::future<std::string> known = endpoint.get_future();
    __unsafe_unretained LiveMainNode *unretained = self;
    _thread = std::thread([unretained, list, endpoint = std::move(endpoint)]() mutable {
        const auto made = list ? std::make_unique<dvt::MainNode>(unretained->_list) : std::make_unique<dvt::MainNode>();
        dvt::MainNode &node = *made;
        endpoint.set_value(node.endpoint());
        for (; !unretained->_stopping; std::this_thread::sleep_for(dvt::kTick)) {
            @autoreleasepool {
                node.step();
                [unretained takeInkOf:node.world()];
                if (unretained->_green) makeGreen(node.world());
            }
        }
    });
    _link = [NSString stringWithUTF8String:known.get().c_str()];
    return self;
}

- (NSString *)linkWithCode {
    NSString *code = [[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString;
    _list.expect(code.UTF8String);
    NSArray<NSString *> *parts = [_link componentsSeparatedByString:@"#"];
    return [NSString stringWithFormat:@"davinci://join?address=%@&code=%@&key=%@", parts[0], code, parts[1]];
}

- (void)unpairAll {
    _list.clear();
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

- (void)makeBoardsGreen {
    _green = true;
}

- (void)stop {
    _stopping = true;
    if (_thread.joinable()) _thread.join();
}

- (void)dealloc {
    [self stop];
}

@end
