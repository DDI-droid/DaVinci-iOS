#import "LiveMainNode.h"

#import <UIKit/UIKit.h>

#include <atomic>
#include <future>
#include <mutex>
#include <thread>
#include <vector>

#include "../Native/rig.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/lib/ink_interact.hpp"
#include "davinci/lib/lasso.hpp"
#include "davinci/lib/machines.hpp"

static NSArray<NSNumber *> *colourOf(const dv::ink::Brush &brush) { return @[ @(brush.color.x), @(brush.color.y), @(brush.color.z) ]; }

static void makeGreen(dv::World &world) {
    std::vector<dv::Id> boards;
    world.query<const dv::IPad>().each([&](dv::Id ipad, const dv::IPad &) { boards.push_back(dv::machines::board_of(world, ipad)); });
    for (const dv::Id board : boards)
        if (board && !world.has<dv::board::Background>(board)) world.set(board, dv::board::Background{{0, 1, 0, 1}});
}

@implementation LiveMainNode {
    std::unique_ptr<dv::pairing::Paired> _list;
    std::thread _thread;
    std::atomic<bool> _stopping, _green, _loads, _leaves;
    std::mutex _mutex;
    NSArray<NSNumber *> *_pen;
    NSArray<NSArray<NSNumber *> *> *_strokes;
    NSArray<NSValue *> *_places;
    NSUInteger _selected;
}

- (instancetype)init {
    return [self initWithList:NO];
}

- (instancetype)initWithList:(BOOL)list {
    if (!(self = [super init])) return nil;
    _pen = @[];
    _strokes = @[];
    _places = @[];
    _list = std::make_unique<dv::pairing::Paired>(list ? "paired" : dvt::kEveryone);
    std::promise<std::string> endpoint;
    std::future<std::string> known = endpoint.get_future();
    __unsafe_unretained LiveMainNode *unretained = self;
    _thread = std::thread([unretained, endpoint = std::move(endpoint)]() mutable {
        dvt::MainNode node(*unretained->_list);
        const std::string away = "[::1]" + node.address().substr(node.address().rfind(':'));
        node.also_at = {away};
        endpoint.set_value(node.endpoint());
        for (; !unretained->_stopping; std::this_thread::sleep_for(dvt::kTick)) {
            @autoreleasepool {
                if (unretained->_leaves.exchange(false)) {
                    node.stop();
                    node.also_at.clear();
                    node.board_listens = {"[::1]:0"};
                    node.start(away);
                }
                node.loads = unretained->_loads;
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
    NSString *code = @(_list->new_code().c_str());
    NSArray<NSString *> *parts = [_link componentsSeparatedByString:@"#"];
    return [NSString stringWithFormat:@"davinci://join?address=%@&code=%@&key=%@", parts[0], code, parts[1]];
}

- (void)unpairAll {
    for (const dv::pairing::Device &device : _list->list()) _list->remove(device.key);
}

- (void)takeInkOf:(dv::World &)world {
    NSArray<NSNumber *> *pen = @[];
    world.query<const dv::input::ActiveTool>().each([&](dv::Id view, const dv::input::ActiveTool &) {
        const auto *tool = dv::input::active_tool<dv::ink_input::InkTool>(world, view);
        if (tool) pen = colourOf(tool->brush);
    });
    NSMutableArray<NSArray<NSNumber *> *> *strokes = [NSMutableArray array];
    NSMutableArray<NSValue *> *places = [NSMutableArray array];
    world.query<const dv::ink::Stroke, const dv::Placement>().each([&](dv::Id, const dv::ink::Stroke &stroke, const dv::Placement &at) {
        if (!stroke.complete) return;
        [strokes addObject:colourOf(stroke.brush)];
        [places addObject:[NSValue valueWithCGPoint:CGPointMake(at.pos.x, at.pos.y)]];
    });
    const NSUInteger selected = world.query<const dv::input::Selected>().count();
    std::lock_guard lock(_mutex);
    _pen = pen;
    _strokes = strokes;
    _places = places;
    _selected = selected;
}

- (NSArray<NSNumber *> *)pen {
    std::lock_guard lock(_mutex);
    return _pen;
}

- (NSArray<NSArray<NSNumber *> *> *)strokes {
    std::lock_guard lock(_mutex);
    return _strokes;
}

- (NSArray<NSValue *> *)places {
    std::lock_guard lock(_mutex);
    return _places;
}

- (NSUInteger)selected {
    std::lock_guard lock(_mutex);
    return _selected;
}

- (BOOL)loads {
    return _loads;
}

- (void)setLoads:(BOOL)loads {
    _loads = loads;
}

- (void)makeBoardsGreen {
    _green = true;
}

- (void)moveAway {
    _leaves = true;
}

- (void)stop {
    _stopping = true;
    if (_thread.joinable()) _thread.join();
}

- (void)dealloc {
    [self stop];
}

@end
