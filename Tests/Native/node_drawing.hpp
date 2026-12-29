#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <thread>
#include <vector>

#include "davinci/lib/surface_stream.hpp"
#include "davinci/net/streams.hpp"
#include "rig.hpp"

// What a node draws of an entity, as the tests' main node sends it to an iPad.
namespace dvt {

using Rgba8 = std::array<uint8_t, 4>;

// Pixels as a node sends them: premultiplied in linear light and then sRGB-encoded, in Display P3.
struct Painting {
    uint32_t width = 0, height = 0;
    bool alpha = false;
    std::vector<uint8_t> rgba;

    Rgba8 at(uint32_t x, uint32_t y) const {
        const uint8_t* p = &rgba[(size_t(y) * width + x) * 4];
        return {p[0], p[1], p[2], p[3]};
    }
};
Painting painted(uint32_t width, uint32_t height, const std::function<Rgba8(uint32_t x, uint32_t y)>& paint, bool alpha = false);
// The same colour as the renderer has it: linear light.
dv::Vec4 linear(const Rgba8& pixel);

// What a node says of the first picture of a new surface, which one record holds whole.
dv::surface::Head beginning(uint32_t width, uint32_t height);
// A record with these squares of the painting, exactly.
std::vector<std::byte> exact_record(const Painting& p, const dv::surface::Head& head, const std::vector<uint32_t>& squares);
// A record with the video's picture of this number for every square, which builds on the one before unless the record begins.
std::vector<std::byte> video_record(const dv::surface::Head& head, uint32_t number, std::span<const std::byte> hevc);

// The threads on which video decoders were closed since this was last asked.
std::vector<std::thread::id> decoders_closed();

// HEVC laid out as the node's NVENC writes it: limited-range BT.601, start codes, and its parameter sets before each picture that needs no other.
// VideoToolbox encodes it, since no NVIDIA GPU is here.
class HevcMaker {
public:
    HevcMaker(uint32_t width, uint32_t height, bool alpha);
    ~HevcMaker();
    // The painting is the video's top left part. Empty when the encoder failed.
    std::vector<std::byte> encode(const Painting& p, bool from_nothing);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

// An entity on an iPad's board that the main node draws, and the stream its picture goes by.
class NodeDrawing {
public:
    // A new entity of this size, or one that is there already, from now on drawn by the node.
    NodeDrawing(MainNode& node, dv::Id board, dv::Vec2 at, dv::Vec2 size);
    NodeDrawing(MainNode& node, dv::Id entity);

    // Each is the whole picture unless it names squares, and false while the iPad has no room for it. A beginning needs nothing before it.
    enum class Goes { On, Anew };
    bool put_exact(const Painting& p, Goes goes, std::vector<uint32_t> squares = {}, bool last = true);
    bool put_video(const Painting& p, std::span<const std::byte> hevc, Goes goes);
    // The iPad waits for a beginning.
    bool beginning_wanted() const { return producer_.beginning_wanted(); }
    bool ready() const { return producer_.ready(); }

    dv::Id entity, stream;

private:
    void draw_on_the_node();
    dv::surface::Head head(const Painting& p, Goes goes, bool last);
    bool put(std::vector<std::byte> bytes, const dv::surface::Head& head);

    MainNode& node_;
    dv::streams::Producer producer_;
    dv::surface::Surface surface_;
    uint32_t videos_ = 0;
};

} // namespace dvt
