#include "pictures.hpp"

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <algorithm>
#include <cmath>

namespace dvt {

namespace {

NSData* encode(const std::vector<uint8_t>& rgba, uint32_t width, uint32_t height, CFStringRef colours) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(colours);
    CGDataProviderRef bytes = CGDataProviderCreateWithData(nullptr, rgba.data(), rgba.size(), nullptr);
    CGImageRef image = CGImageCreate(width, height, 8, 32, size_t(width) * 4, space, CGBitmapInfo(kCGImageAlphaNoneSkipLast), bytes, nullptr, false,
                                     kCGRenderingIntentDefault);
    NSMutableData* file = [NSMutableData data];
    CGImageDestinationRef to = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)file, (__bridge CFStringRef)UTTypePNG.identifier, 1, nullptr);
    CGImageDestinationAddImage(to, image, nullptr);
    const bool done = CGImageDestinationFinalize(to);
    CFRelease(to);
    CGImageRelease(image);
    CGDataProviderRelease(bytes);
    CGColorSpaceRelease(space);
    return done ? file : nil;
}

// Linear light to the sRGB curve, which Display P3 shares.
uint8_t encoded(float linear) {
    const float v = std::clamp(linear, 0.0f, 1.0f);
    return uint8_t(std::lround(255 * (v <= 0.0031308f ? 12.92f * v : 1.055f * std::pow(v, 1 / 2.4f) - 0.055f)));
}

} // namespace

std::vector<std::byte> png(const std::vector<uint8_t>& rgba, uint32_t width, uint32_t height) {
    NSData* file = encode(rgba, width, height, kCGColorSpaceSRGB);
    const auto* bytes = static_cast<const std::byte*>(file.bytes);
    return {bytes, bytes + file.length};
}

void keep_picture(const std::string& name, const std::vector<float>& rgba, uint32_t width, uint32_t height) {
    NSString* folder = NSProcessInfo.processInfo.environment[@"DAVINCI_PICTURES"];
    if (!folder.length) return;
    std::vector<uint8_t> pixels(rgba.size());
    std::transform(rgba.begin(), rgba.end(), pixels.begin(), encoded);
    NSData* file = encode(pixels, width, height, kCGColorSpaceDisplayP3);
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [file writeToFile:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%s.png", name.c_str()]] atomically:YES];
}

std::shared_ptr<void> display_texture(void* gpu, uint32_t width, uint32_t height) {
    MTLTextureDescriptor* made = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:width height:height mipmapped:NO];
    made.storageMode = MTLStorageModePrivate;
    made.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> texture = [(__bridge id<MTLDevice>)gpu newTextureWithDescriptor:made];
    if (!texture) return nullptr;
    return {const_cast<void*>(CFBridgingRetain(texture)), CFRelease};
}

} // namespace dvt
