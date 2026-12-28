#include "video_decoder.hpp"

#import <Foundation/Foundation.h>

#include <span>
#include <utility>

namespace dvb {

namespace {

using Unit = std::span<const std::byte>;

constexpr int kLengthBytes = 4;
constexpr int kFirstSet = 32, kLastSet = 34;

int kind(Unit unit) { return int(unit[0]) >> 1 & 63; }

// HEVC's units, which each start with the bytes 0, 0, 1 and end without zeros.
std::vector<Unit> units_of(Unit hevc) {
    std::vector<size_t> starts;
    for (size_t i = 0; i + 3 <= hevc.size(); ++i)
        if (hevc[i] == std::byte(0) && hevc[i + 1] == std::byte(0) && hevc[i + 2] == std::byte(1)) starts.push_back(i += 3);
    std::vector<Unit> units;
    for (size_t k = 0; k < starts.size(); ++k) {
        size_t end = k + 1 < starts.size() ? starts[k + 1] - 3 : hevc.size();
        while (end > starts[k] && hevc[end - 1] == std::byte(0)) --end;
        if (end > starts[k]) units.push_back(hevc.subspan(starts[k], end - starts[k]));
    }
    return units;
}

// The same unit as VideoToolbox takes it, behind its length.
void add(std::vector<std::byte>& picture, Unit unit) {
    for (int shift = 24; shift >= 0; shift -= 8) picture.push_back(std::byte(unit.size() >> shift));
    picture.insert(picture.end(), unit.begin(), unit.end());
}

// The picture stays the caller's until it is decoded.
Kept<CMSampleBufferRef> sample_of(std::vector<std::byte>& picture, CMVideoFormatDescriptionRef format) {
    CMBlockBufferRef block = nullptr;
    const size_t size = picture.size();
    if (CMBlockBufferCreateWithMemoryBlock(nullptr, picture.data(), size, kCFAllocatorNull, nullptr, 0, size, 0, &block) != noErr) return nullptr;
    const Kept<CMBlockBufferRef> bytes(block);
    CMSampleBufferRef sample = nullptr;
    CMSampleBufferCreateReady(nullptr, block, format, 1, 0, nullptr, 1, &size, &sample);
    return Kept<CMSampleBufferRef>(sample);
}

} // namespace

bool hardware_decodes_hevc(bool alpha) { return VTIsHardwareDecodeSupported(alpha ? kCMVideoCodecType_HEVCWithAlpha : kCMVideoCodecType_HEVC); }

void VideoDecoder::close() {
    if (session_) VTDecompressionSessionInvalidate(session_.get());
    session_.reset();
    format_.reset();
    sets_.clear();
}

// The same parameter sets come before each picture that needs no other, and the open session goes on with it.
bool VideoDecoder::open(const std::vector<Unit>& sets) {
    std::vector<std::byte> all;
    std::vector<const uint8_t*> at;
    std::vector<size_t> sizes;
    for (const Unit set : sets) {
        add(all, set);
        at.push_back(reinterpret_cast<const uint8_t*>(set.data()));
        sizes.push_back(set.size());
    }
    if (session_ && all == sets_) return true;
    close();
    CMVideoFormatDescriptionRef format = nullptr;
    if (CMVideoFormatDescriptionCreateFromHEVCParameterSets(nullptr, at.size(), at.data(), sizes.data(), kLengthBytes, nullptr, &format) != noErr) return false;
    format_.reset(format);
    const bool alpha = CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_ContainsAlphaChannel) == kCFBooleanTrue;
    const OSType pixels = alpha ? kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    NSDictionary* wanted = @{
        (__bridge NSString*)kCVPixelBufferPixelFormatTypeKey: @(pixels),
        (__bridge NSString*)kCVPixelBufferMetalCompatibilityKey: @YES,
        (__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    VTDecompressionSessionRef session = nullptr;
    if (VTDecompressionSessionCreate(nullptr, format, nullptr, (__bridge CFDictionaryRef)wanted, nullptr, &session) != noErr) return false;
    session_.reset(session);
    VTSessionSetProperty(session, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
    sets_ = std::move(all);
    return true;
}

Kept<CVPixelBufferRef> VideoDecoder::decode(const dv::surface::Video& video) {
    std::vector<Unit> sets;
    std::vector<std::byte> picture;
    for (const Unit unit : units_of(video.hevc)) {
        if (kind(unit) >= kFirstSet && kind(unit) <= kLastSet) sets.push_back(unit);
        else add(picture, unit);
    }
    __block CVPixelBufferRef decoded = nullptr;
    @autoreleasepool {
        if (sets.empty() || open(sets)) {
            const Kept<CMSampleBufferRef> sample = session_ ? sample_of(picture, format_.get()) : nullptr;
            // Without the flag for asynchronous decoding the handler runs before the call returns.
            if (sample) VTDecompressionSessionDecodeFrameWithOutputHandler(session_.get(), sample.get(), 0, nullptr,
                ^(OSStatus status, VTDecodeInfoFlags, CVImageBufferRef image, CMTime, CMTime) {
                    if (status == noErr && image) decoded = CVPixelBufferRetain(image);
                });
        }
    }
    if (!decoded) close();
    return Kept<CVPixelBufferRef>(decoded);
}

} // namespace dvb
