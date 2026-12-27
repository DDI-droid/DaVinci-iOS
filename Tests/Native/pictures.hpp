#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

// PNG files, through ImageIO: one for the tests' main node to make an image entity of, and the renderings a person looks at;
// and a texture as the display gives one.
namespace dvt {

// Opaque 8-bit sRGB pixels, four bytes each, as a PNG file.
std::vector<std::byte> png(const std::vector<uint8_t>& rgba, uint32_t width, uint32_t height);
// Writes a rendering, linear Display P3 floats, to <name>.png in the folder CI collects (DAVINCI_PICTURES); does nothing without one.
void keep_picture(const std::string& name, const std::vector<float>& rgba, uint32_t width, uint32_t height);
// An id<MTLTexture> on this GPU (an id<MTLDevice>) in the board view's pixel format, as a drawable's is.
std::shared_ptr<void> display_texture(void* gpu, uint32_t width, uint32_t height);

} // namespace dvt
