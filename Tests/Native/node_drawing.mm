#include "node_drawing.hpp"

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <mutex>
#include <numeric>
#include <span>
#include <utility>

#include "davinci/render/description.hpp"

namespace {

std::mutex closed_lock;
std::vector<std::thread::id> closed_on;

} // namespace

// The app's code is linked to this one, which notes the thread and calls the system's.
void VTDecompressionSessionInvalidate(VTDecompressionSessionRef session) {
    static const auto system = reinterpret_cast<void (*)(VTDecompressionSessionRef)>(dlsym(RTLD_NEXT, "VTDecompressionSessionInvalidate"));
    {
        const std::lock_guard lock(closed_lock);
        closed_on.push_back(std::this_thread::get_id());
    }
    system(session);
}

namespace dvt {

using namespace dv::surface;

std::vector<std::thread::id> decoders_closed() {
    const std::lock_guard lock(closed_lock);
    return std::exchange(closed_on, {});
}

namespace {

constexpr int kRate = 60;
constexpr int kBitsPerSecond = 20'000'000;

void add_unit(std::vector<std::byte>& hevc, const uint8_t* bytes, size_t size) {
    hevc.insert(hevc.end(), {std::byte(0), std::byte(0), std::byte(0), std::byte(1)});
    const auto* from = reinterpret_cast<const std::byte*>(bytes);
    hevc.insert(hevc.end(), from, from + size);
}

// The parameter sets, and with alpha the message that says it is premultiplied.
void add_parameter_sets(std::vector<std::byte>& hevc, CMFormatDescriptionRef format) {
    size_t count = 0;
    CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, 0, nullptr, nullptr, &count, nullptr);
    for (size_t i = 0; i < count; ++i) {
        const uint8_t* set = nullptr;
        size_t size = 0;
        CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, i, &set, &size, nullptr, nullptr);
        add_unit(hevc, set, size);
    }
}

std::vector<std::byte> annex_b(CMSampleBufferRef sample, bool with_sets) {
    std::vector<std::byte> hevc;
    if (with_sets) add_parameter_sets(hevc, CMSampleBufferGetFormatDescription(sample));
    CMBlockBufferRef data = CMSampleBufferGetDataBuffer(sample);
    std::vector<uint8_t> units(CMBlockBufferGetDataLength(data));
    CMBlockBufferCopyDataBytes(data, 0, units.size(), units.data());
    for (size_t at = 0; at + 4 <= units.size();) {
        const size_t size = size_t(units[at]) << 24 | size_t(units[at + 1]) << 16 | size_t(units[at + 2]) << 8 | units[at + 3];
        add_unit(hevc, &units[at + 4], size);
        at += 4 + size;
    }
    return hevc;
}

struct Plane {
    uint8_t* bytes;
    size_t row;
};

Plane plane(CVPixelBufferRef buffer, size_t index) {
    return {static_cast<uint8_t*>(CVPixelBufferGetBaseAddressOfPlane(buffer, index)), CVPixelBufferGetBytesPerRowOfPlane(buffer, index)};
}

uint8_t limited(float v, float from, float range) { return uint8_t(std::lround(std::clamp(from + v * range, 0.0f, 255.0f))); }

// What NVENC makes of RGB itself; black and clear beside the painting.
void write_ycbcr(CVPixelBufferRef buffer, const Painting& p, uint32_t width, uint32_t height, bool alpha) {
    CVPixelBufferLockBaseAddress(buffer, 0);
    const Plane luma = plane(buffer, 0), chroma = plane(buffer, 1), alphas = alpha ? plane(buffer, 2) : Plane{};
    const auto pixel = [&](uint32_t x, uint32_t y) { return x < p.width && y < p.height ? p.at(x, y) : Rgba8{0, 0, 0, 0}; };
    const auto luma_of = [](const Rgba8& c) { return (0.299f * c[0] + 0.587f * c[1] + 0.114f * c[2]) / 255; };
    for (uint32_t y = 0; y < height; ++y)
        for (uint32_t x = 0; x < width; ++x) {
            const Rgba8 c = pixel(x, y);
            luma.bytes[y * luma.row + x] = limited(luma_of(c), 16, 219);
            if (alpha) alphas.bytes[y * alphas.row + x] = c[3];
        }
    for (uint32_t y = 0; y < height; y += 2)
        for (uint32_t x = 0; x < width; x += 2) {
            float cb = 0, cr = 0;
            for (const Rgba8& c : {pixel(x, y), pixel(x, y + 1)}) {
                cb += (c[2] / 255.0f - luma_of(c)) / 1.772f / 2;
                cr += (c[0] / 255.0f - luma_of(c)) / 1.402f / 2;
            }
            chroma.bytes[y / 2 * chroma.row + x] = limited(cb, 128, 224);
            chroma.bytes[y / 2 * chroma.row + x + 1] = limited(cr, 128, 224);
        }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
}

} // namespace

Painting painted(uint32_t width, uint32_t height, const std::function<Rgba8(uint32_t, uint32_t)>& paint, bool alpha) {
    Painting p{width, height, alpha, {}};
    for (uint32_t y = 0; y < height; ++y)
        for (uint32_t x = 0; x < width; ++x)
            for (uint8_t v : paint(x, y)) p.rgba.push_back(v);
    return p;
}

dv::Vec4 linear(const Rgba8& pixel) {
    const auto light = [](uint8_t v) {
        const float s = v / 255.0f;
        return s <= 0.04045f ? s / 12.92f : std::pow((s + 0.055f) / 1.055f, 2.4f);
    };
    return {light(pixel[0]), light(pixel[1]), light(pixel[2]), pixel[3] / 255.0f};
}

struct HevcMaker::Impl {
    uint32_t width, height;
    bool alpha;
    VTCompressionSessionRef session = nullptr;
    int64_t pictures = 0;
};

HevcMaker::HevcMaker(uint32_t width, uint32_t height, bool alpha) : impl_(new Impl{width, height, alpha}) {
    const CMVideoCodecType codec = alpha ? kCMVideoCodecType_HEVCWithAlpha : kCMVideoCodecType_HEVC;
    VTCompressionSessionCreate(nullptr, int32_t(width), int32_t(height), codec, nullptr, nullptr, nullptr, nullptr, nullptr, &impl_->session);
    if (!impl_->session) return;
    NSMutableDictionary* settings = [@{
        (__bridge NSString*)kVTCompressionPropertyKey_AllowFrameReordering: @NO,
        (__bridge NSString*)kVTCompressionPropertyKey_ExpectedFrameRate: @(kRate),
        (__bridge NSString*)kVTCompressionPropertyKey_AverageBitRate: @(kBitsPerSecond),
        (__bridge NSString*)kVTCompressionPropertyKey_ColorPrimaries: (__bridge NSString*)kCVImageBufferColorPrimaries_P3_D65,
        (__bridge NSString*)kVTCompressionPropertyKey_TransferFunction: (__bridge NSString*)kCVImageBufferTransferFunction_sRGB,
        (__bridge NSString*)kVTCompressionPropertyKey_YCbCrMatrix: (__bridge NSString*)kCVImageBufferYCbCrMatrix_ITU_R_601_4,
    } mutableCopy];
    if (alpha) settings[(__bridge NSString*)kVTCompressionPropertyKey_AlphaChannelMode] = (__bridge NSString*)kVTAlphaChannelMode_PremultipliedAlpha;
    for (NSString* key in settings) VTSessionSetProperty(impl_->session, (__bridge CFStringRef)key, (__bridge CFTypeRef)settings[key]);
}

HevcMaker::~HevcMaker() {
    if (!impl_->session) return;
    VTCompressionSessionInvalidate(impl_->session);
    CFRelease(impl_->session);
}

std::vector<std::byte> HevcMaker::encode(const Painting& p, bool from_nothing) {
    __block std::vector<std::byte> hevc;
    if (!impl_->session) return hevc;
    @autoreleasepool {
        CVPixelBufferRef buffer = nullptr;
        const OSType pixels = impl_->alpha ? kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        CVPixelBufferCreate(nullptr, impl_->width, impl_->height, pixels,
                            (__bridge CFDictionaryRef)@{(__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &buffer);
        if (!buffer) return hevc;
        write_ycbcr(buffer, p, impl_->width, impl_->height, impl_->alpha);
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
        NSDictionary* asked = @{(__bridge NSString*)kVTEncodeFrameOptionKey_ForceKeyFrame: @(from_nothing)};
        VTCompressionSessionEncodeFrameWithOutputHandler(impl_->session, buffer, CMTimeMake(impl_->pictures++, kRate), kCMTimeInvalid,
                                                         (__bridge CFDictionaryRef)asked, nullptr,
                                                         ^(OSStatus status, VTEncodeInfoFlags, CMSampleBufferRef sample) {
                                                             if (status == noErr && sample) hevc = annex_b(sample, from_nothing);
                                                         });
        VTCompressionSessionCompleteFrames(impl_->session, kCMTimeInvalid);
        CVPixelBufferRelease(buffer);
    }
    return hevc;
}

Head beginning(uint32_t width, uint32_t height) {
    Head head;
    head.begins = head.whole = head.last = true;
    head.step = 1;
    head.surface.number = 1;
    head.surface.width = width;
    head.surface.height = height;
    head.surface.max = {float(width), float(height)};
    return head;
}

std::vector<std::byte> exact_record(const Painting& p, const Head& head, const std::vector<uint32_t>& squares) {
    std::vector<std::vector<std::byte>> packed(squares.size());
    std::vector<Square> all;
    const size_t stride = size_t(p.width) * kPixelBytes;
    for (size_t i = 0; i < squares.size(); ++i) {
        const Area a = square_area(p.width, p.height, squares[i]);
        pack(p.rgba.data() + a.y * stride + size_t(a.x) * kPixelBytes, stride, a.width, a.height, packed[i]);
        all.push_back({squares[i], packed[i]});
    }
    return write_squares(head, all);
}

std::vector<std::byte> video_record(const Head& head, uint32_t number, std::span<const std::byte> hevc) {
    Video video;
    video.number = number;
    video.after = head.begins ? 0 : number - 1;
    video.squares.resize(square_count(head.surface.width, head.surface.height));
    std::iota(video.squares.begin(), video.squares.end(), 0u);
    video.hevc = hevc;
    return write_video(head, video);
}

NodeDrawing::NodeDrawing(MainNode& node, dv::Id board, dv::Vec2 at, dv::Vec2 size) : node_(node) {
    dv::World& w = node.world();
    entity = w.create(board);
    dv::Placement placement;
    placement.pos = {at.x, at.y, 0};
    w.set(entity, placement);
    // Its size is all that the iPad needs of what the node draws it by.
    w.set(entity, dv::RenderDescription{dv::render::put(w, dv::render::Description{}), size});
    draw_on_the_node();
}

NodeDrawing::NodeDrawing(MainNode& node, dv::Id entity) : entity(entity), node_(node) { draw_on_the_node(); }

void NodeDrawing::draw_on_the_node() {
    dv::World& w = node_.world();
    const dv::Id stream = w.create(node_.root());
    w.set(stream, dv::StreamSource{});
    w.set(entity, dv::StreamSink{stream});
    w.set(entity, dv::RenderOn{dv::RenderMethod::NodeEncode});
    producer_ = node_.streams().producer(stream);
}

Head NodeDrawing::head(const Painting& p, Goes goes, bool last) {
    if (surface_.width != p.width || surface_.height != p.height) {
        ++surface_.number;
        surface_.width = p.width;
        surface_.height = p.height;
        surface_.max = {float(p.width), float(p.height)};
    }
    surface_.alpha = p.alpha;
    return {goes == Goes::Anew, true, last, node_.world().step_number(), surface_};
}

bool NodeDrawing::put(std::vector<std::byte> bytes, const Head& head) {
    const auto owner = std::make_shared<const std::vector<std::byte>>(std::move(bytes));
    return producer_.put({std::make_shared<const dv::net::Buffer>(owner, std::span(*owner)), head.step, head.begins, true});
}

bool NodeDrawing::put_exact(const Painting& p, Goes goes, std::vector<uint32_t> squares, bool last) {
    if (squares.empty()) {
        squares.resize(square_count(p.width, p.height));
        std::iota(squares.begin(), squares.end(), 0u);
    }
    const Head h = head(p, goes, last);
    return put(exact_record(p, h, squares), h);
}

bool NodeDrawing::put_video(const Painting& p, std::span<const std::byte> hevc, Goes goes) {
    const Head h = head(p, goes, true);
    return put(video_record(h, ++videos_, hevc), h);
}

} // namespace dvt
