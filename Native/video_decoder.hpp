#pragma once
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoToolbox/VideoToolbox.h>

#include <cstddef>
#include <memory>
#include <span>
#include <type_traits>
#include <vector>

#include "davinci/lib/surface_stream.hpp"

namespace dvb {

struct CfRelease {
    void operator()(const void* it) const { CFRelease(it); }
};
// An object of Apple's C libraries, released with this.
template <class Ref> using Kept = std::unique_ptr<std::remove_pointer_t<Ref>, CfRelease>;

// Whether this iPad's hardware decodes HEVC, or HEVC with an alpha layer.
bool hardware_decodes_hevc(bool alpha);

// One stream's HEVC, decoded by VideoToolbox on the thread that asks.
class VideoDecoder {
public:
    VideoDecoder() = default;
    ~VideoDecoder() { close(); }
    VideoDecoder(const VideoDecoder&) = delete;
    VideoDecoder& operator=(const VideoDecoder&) = delete;

    // The picture's Y'CbCr in video range, and its alpha as a third plane if the video has that layer. Nothing when it cannot be decoded, and then the next has to need no other.
    Kept<CVPixelBufferRef> decode(const dv::surface::Video& video);
    // The next picture then has to need no other too.
    void close();
    bool is_open() const { return session_ != nullptr; }

private:
    bool open(const std::vector<std::span<const std::byte>>& sets);

    // The parameter sets the session was opened with.
    std::vector<std::byte> sets_;
    Kept<CMVideoFormatDescriptionRef> format_;
    Kept<VTDecompressionSessionRef> session_;
};

} // namespace dvb
