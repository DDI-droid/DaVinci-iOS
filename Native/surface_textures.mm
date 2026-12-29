#include "surface_textures.hpp"

#import <CoreVideo/CVMetalTextureCache.h>
#import <Metal/Metal.h>

#include <chrono>
#include <mutex>
#include <utility>
#include <vector>

#include "apple/metal_device.hpp"
#include "davinci/payloads.hpp"
#include "davinci/render/shader.hpp"
#include "video_decoder.hpp"

namespace dvb {

using namespace dv::render;
using namespace dv::surface;

namespace {

using Clock = std::chrono::steady_clock;

constexpr const char *kVertex = "video_vertex", *kFragment = "video_fragment";

// As video.slang lays them out.
struct VideoData {
    float size[2], chroma_size[2];
    float kr, kb;
    uint32_t alpha;
    uint32_t pad;
};

struct SquareData {
    uint32_t x, y, width, height;
};

// What a video says of its own matrix: BT.709's, or else BT.601's, which NVENC writes.
void set_matrix(VideoData& data, CVPixelBufferRef picture) {
    const Kept<CFStringRef> matrix(static_cast<CFStringRef>(CVBufferCopyAttachment(picture, kCVImageBufferYCbCrMatrixKey, nullptr)));
    const bool bt709 = matrix && CFEqual(matrix.get(), kCVImageBufferYCbCrMatrix_ITU_R_709_2);
    data.kr = bt709 ? 0.2126f : 0.299f;
    data.kb = bt709 ? 0.0722f : 0.114f;
}

} // namespace

class SurfaceGpu {
public:
    SurfaceGpu(id<MTLDevice> d, Shader record, NSString* vertex, NSString* fragment)
        : device(d), queue([d newCommandQueue]), record_(std::move(record)), vertex_(vertex), fragment_(fragment) {
        MTLSamplerDescriptor* linear = [MTLSamplerDescriptor new];
        linear.minFilter = linear.magFilter = MTLSamplerMinMagFilterLinear;
        between = [d newSamplerStateWithDescriptor:linear];
    }

    // Compiled for the first video, by the media thread it comes to; nil if this GPU does not take it.
    id<MTLRenderPipelineState> video() {
        std::call_once(compiled_, [this] {
            MTLRenderPipelineDescriptor* pipeline = [MTLRenderPipelineDescriptor new];
            pipeline.vertexFunction = function(vertex_, kVertex);
            pipeline.fragmentFunction = function(fragment_, kFragment);
            pipeline.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm_sRGB;
            if (pipeline.vertexFunction && pipeline.fragmentFunction) video_ = [device newRenderPipelineStateWithDescriptor:pipeline error:nil];
        });
        return video_;
    }
    // Where the shader has a parameter, in Metal's table for its kind.
    NSUInteger place(const char* parameter) const {
        const Param* p = find_param(record_, parameter);
        return p ? p->metal_index : 0;
    }

    const id<MTLDevice> device;
    const id<MTLCommandQueue> queue;
    id<MTLSamplerState> between;

private:
    id<MTLFunction> function(NSString* source, const char* name) {
        return [[device newLibraryWithSource:source options:msl_options() error:nil] newFunctionWithName:@(name)];
    }

    const Shader record_;
    NSString* const vertex_;
    NSString* const fragment_;
    std::once_flag compiled_;
    id<MTLRenderPipelineState> video_ = nil;
};

std::shared_ptr<SurfaceGpu> open_surface_gpu(void* device, dv::World& w, dv::Hash128 video) {
    std::optional<Shader> record = get_shader(w, video);
    if (!record) return nullptr;
    const auto source = [&](const char* name) -> NSString* {
        const EntryPoint* entry = find_entry(*record, name);
        const dv::PayloadBytes* code = entry ? w.payloads().fetch(entry->msl, w.step_number()) : nullptr;
        return code ? [[NSString alloc] initWithBytes:code->data() length:code->size() encoding:NSUTF8StringEncoding] : nil;
    };
    NSString* vertex = source(kVertex);
    NSString* fragment = source(kFragment);
    if (!vertex || !fragment) return nullptr;
    return std::make_shared<SurfaceGpu>((__bridge id<MTLDevice>)device, std::move(*record), vertex, fragment);
}

struct SurfaceTextures::Impl {
    explicit Impl(std::shared_ptr<SurfaceGpu> g) : gpu(std::move(g)) {
        CVMetalTextureCacheRef made = nullptr;
        CVMetalTextureCacheCreate(nullptr, nullptr, gpu->device, nullptr, &made);
        cache.reset(made);
    }

    struct Sheet {
        id<MTLTexture> texture;
        // The last picture it was whole for.
        uint64_t picture = 0;
    };

    Sheet* next();
    id<MTLCommandBuffer> commands();
    id<MTLTexture> plane(CVPixelBufferRef picture, size_t index, MTLPixelFormat format);
    bool draw_video(const Surface& s, const std::vector<uint32_t>& squares, CVPixelBufferRef decoded);
    void copy_the_rest();

    const std::shared_ptr<SurfaceGpu> gpu;
    Kept<CVMetalTextureCacheRef> cache;
    VideoDecoder decoder;

    // The media thread's: the surface, the picture it draws, and which picture last changed each square.
    Surface surface;
    uint64_t picture = 0;
    std::vector<uint64_t> changed;
    std::vector<std::shared_ptr<Sheet>> sheets;
    std::shared_ptr<Sheet> drawing, newest;
    id<MTLCommandBuffer> buffer = nil;
    // What the GPU reads until it is done with the buffer.
    std::vector<Kept<CVMetalTextureRef>> reads;
    std::optional<Clock::time_point> video_came;
    Clock::time_point last_video;

    std::mutex mutex;
    // The last is what the frame before showed, which the GPU may still be drawing.
    std::shared_ptr<Sheet> ready, taken, leaving;
    Shown ready_as;
    Work work;
};

// A texture neither shown nor about to be: three are enough while the renderer takes each picture before the next.
SurfaceTextures::Impl::Sheet* SurfaceTextures::Impl::next() {
    if (drawing) return drawing.get();
    {
        const std::lock_guard lock(mutex);
        for (const auto& sheet : sheets)
            if (sheet != ready && sheet != taken && sheet != leaving) drawing = sheet;
    }
    if (drawing) return drawing.get();
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB
                                                                                 width:surface.width
                                                                                height:surface.height
                                                                             mipmapped:NO];
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> texture = [gpu->device newTextureWithDescriptor:d];
    if (!texture) return nullptr;
    drawing = sheets.emplace_back(std::make_shared<Sheet>(Sheet{texture}));
    return drawing.get();
}

id<MTLCommandBuffer> SurfaceTextures::Impl::commands() {
    if (!buffer) buffer = [gpu->queue commandBuffer];
    return buffer;
}

id<MTLTexture> SurfaceTextures::Impl::plane(CVPixelBufferRef picture, size_t index, MTLPixelFormat format) {
    CVMetalTextureRef made = nullptr;
    CVMetalTextureCacheCreateTextureFromImage(nullptr, cache.get(), picture, nullptr, format, CVPixelBufferGetWidthOfPlane(picture, index),
                                              CVPixelBufferGetHeightOfPlane(picture, index), index, &made);
    if (!made) return nil;
    reads.emplace_back(made);
    return CVMetalTextureGetTexture(made);
}

bool SurfaceTextures::Impl::draw_video(const Surface& s, const std::vector<uint32_t>& squares, CVPixelBufferRef decoded) {
    if (squares.empty() || CVPixelBufferGetWidth(decoded) < s.width || CVPixelBufferGetHeight(decoded) < s.height) return false;
    id<MTLTexture> luma = plane(decoded, 0, MTLPixelFormatR8Unorm), chroma = plane(decoded, 1, MTLPixelFormatRG8Unorm);
    id<MTLTexture> alpha = s.alpha ? plane(decoded, 2, MTLPixelFormatR8Unorm) : luma;
    Sheet* sheet = next();
    if (!luma || !chroma || !alpha || !sheet || !gpu->video()) return false;

    VideoData data{{float(s.width), float(s.height)}, {float(chroma.width), float(chroma.height)}, 0, 0, s.alpha, 0};
    set_matrix(data, decoded);
    std::vector<SquareData> areas;
    for (uint32_t i : squares) {
        const Area a = square_area(s.width, s.height, i);
        areas.push_back({a.x, a.y, a.width, a.height});
        changed[i] = picture;
    }
    id<MTLBuffer> places = [gpu->device newBufferWithBytes:areas.data() length:areas.size() * sizeof(SquareData) options:MTLResourceStorageModeShared];
    MTLRenderPassDescriptor* into = [MTLRenderPassDescriptor renderPassDescriptor];
    into.colorAttachments[0].texture = sheet->texture;
    into.colorAttachments[0].loadAction = MTLLoadActionLoad;
    into.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> pass = [commands() renderCommandEncoderWithDescriptor:into];
    [pass setRenderPipelineState:gpu->video()];
    [pass setVertexBuffer:places offset:0 atIndex:gpu->place("squares")];
    [pass setVertexBytes:&data length:sizeof(data) atIndex:gpu->place("video")];
    [pass setFragmentBytes:&data length:sizeof(data) atIndex:gpu->place("video")];
    [pass setFragmentTexture:luma atIndex:gpu->place("luma")];
    [pass setFragmentTexture:chroma atIndex:gpu->place("chroma")];
    [pass setFragmentTexture:alpha atIndex:gpu->place("alphas")];
    [pass setFragmentSamplerState:gpu->between atIndex:gpu->place("between")];
    [pass drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:areas.size()];
    [pass endEncoding];
    return true;
}

// The squares this picture leaves as they are, which this texture has from an earlier one than the last.
void SurfaceTextures::Impl::copy_the_rest() {
    id<MTLBlitCommandEncoder> copy = nil;
    for (uint32_t i = 0; i < changed.size(); ++i) {
        if (changed[i] <= drawing->picture || changed[i] == picture) continue;
        if (!copy) copy = [commands() blitCommandEncoder];
        const Area a = square_area(surface.width, surface.height, i);
        const MTLOrigin at = MTLOriginMake(a.x, a.y, 0);
        [copy copyFromTexture:newest->texture
                  sourceSlice:0
                  sourceLevel:0
                 sourceOrigin:at
                   sourceSize:MTLSizeMake(a.width, a.height, 1)
                    toTexture:drawing->texture
             destinationSlice:0
             destinationLevel:0
            destinationOrigin:at];
    }
    [copy endEncoding];
}

SurfaceTextures::SurfaceTextures(std::shared_ptr<SurfaceGpu> gpu) : impl_(std::make_unique<Impl>(std::move(gpu))) {}
SurfaceTextures::~SurfaceTextures() = default;

void SurfaceTextures::begin(const Surface& s) {
    Impl& m = *impl_;
    if (s.width != m.surface.width || s.height != m.surface.height) m.sheets.clear();
    m.surface = s;
    ++m.picture;
    m.changed.assign(square_count(s.width, s.height), 0);
    m.drawing = m.newest = nullptr;
    m.buffer = nil;
    m.reads.clear();
    m.video_came.reset();
}

bool SurfaceTextures::draw(const Surface& s, std::span<const Square> squares) {
    Impl& m = *impl_;
    @autoreleasepool {
        size_t size = 0;
        for (const Square& q : squares) {
            const Area a = square_area(s.width, s.height, q.index);
            size += size_t(a.width) * a.height * kPixelBytes;
        }
        Impl::Sheet* sheet = m.next();
        id<MTLBuffer> pixels = size ? [m.gpu->device newBufferWithLength:size options:MTLResourceStorageModeShared] : nil;
        if (!sheet || !pixels) return false;
        size_t at = 0;
        id<MTLBlitCommandEncoder> copy = [m.commands() blitCommandEncoder];
        bool good = true;
        for (const Square& q : squares) {
            const Area a = square_area(s.width, s.height, q.index);
            const size_t row = size_t(a.width) * kPixelBytes, bytes = row * a.height;
            good = good && unpack(q.packed, a.width, a.height, static_cast<uint8_t*>(pixels.contents) + at, row);
            [copy copyFromBuffer:pixels
                       sourceOffset:at
                  sourceBytesPerRow:row
                sourceBytesPerImage:bytes
                         sourceSize:MTLSizeMake(a.width, a.height, 1)
                          toTexture:sheet->texture
                   destinationSlice:0
                   destinationLevel:0
                  destinationOrigin:MTLOriginMake(a.x, a.y, 0)];
            m.changed[q.index] = m.picture;
            at += bytes;
        }
        [copy endEncoding];
        return good;
    }
}

bool SurfaceTextures::draw(const Surface& s, const Video& video) {
    Impl& m = *impl_;
    // One that builds on others lacks them once the decoder was closed, which is no failure.
    if (video.after && !m.decoder.is_open()) return false;
    if (!m.video_came) m.video_came = Clock::now();
    @autoreleasepool {
        const Kept<CVPixelBufferRef> decoded = m.decoder.decode(video);
        const bool drawn = decoded && m.draw_video(s, video.squares, decoded.get());
        m.last_video = Clock::now();
        const std::lock_guard lock(m.mutex);
        m.work.failed = !drawn;
        return drawn;
    }
}

bool SurfaceTextures::show(const Head& head) {
    Impl& m = *impl_;
    @autoreleasepool {
        m.copy_the_rest();
        id<MTLCommandBuffer> all = std::exchange(m.buffer, nil);
        [all commit];
        [all waitUntilCompleted];
        const bool done = all.status == MTLCommandBufferStatusCompleted;
        m.reads.clear();
        if (!done) return false;
    }
    m.drawing->picture = m.picture++;
    m.newest = std::exchange(m.drawing, nullptr);
    const std::lock_guard lock(m.mutex);
    m.ready = m.newest;
    m.ready_as = {(__bridge void*)m.ready->texture, head.surface, head.step};
    ++m.work.pictures;
    if (const auto came = std::exchange(m.video_came, std::nullopt)) {
        ++m.work.videos;
        m.work.video_ms += std::chrono::duration<double, std::milli>(Clock::now() - *came).count();
    }
    return true;
}

void SurfaceTextures::close_decoder(Clock::duration idle) {
    if (Clock::now() - impl_->last_video >= idle) impl_->decoder.close();
}

std::optional<SurfaceTextures::Shown> SurfaceTextures::take() {
    Impl& m = *impl_;
    const std::lock_guard lock(m.mutex);
    m.leaving = nullptr;
    if (!m.ready) return std::nullopt;
    m.leaving = std::exchange(m.taken, std::exchange(m.ready, nullptr));
    return m.ready_as;
}

SurfaceTextures::Work SurfaceTextures::work() {
    const std::lock_guard lock(impl_->mutex);
    return std::exchange(impl_->work, Work{.failed = impl_->work.failed});
}

} // namespace dvb
