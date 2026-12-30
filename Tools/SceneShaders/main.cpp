// scene-shaders: writes the core's shaders for the scene, for video and for models as the main node compiles them, each file a shader's record, then the payloads it names.
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>

#include "davinci/world.hpp"
#include "render/slang_compiler.hpp"

namespace {

// Each part as its 64-bit length, then its bytes.
void write_part(std::ofstream& f, const void* data, uint64_t size) {
    f.write(reinterpret_cast<const char*>(&size), sizeof(size));
    f.write(static_cast<const char*>(data), std::streamsize(size));
}

} // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::fprintf(stderr, "usage: scene-shaders OUT_DIR\n");
        return 2;
    }
    const std::filesystem::path out = argv[1];
    std::filesystem::create_directories(out);
    dv::render::SlangCompiler compiler({DV_SHADERS_DIR, DV_HARFBUZZ_DIR});
    std::unique_ptr<dv::World> world = dv::World::create(0);
    for (const std::string name : {"scene_cull", "scene", "video", "model"}) {
        std::stringstream source;
        source << std::ifstream(std::string(DV_SHADERS_DIR) + "/" + name + ".slang").rdbuf();
        std::string error;
        std::optional<dv::render::Compiled> compiled = compiler.compile(name, source.str(), &error);
        if (!compiled) {
            std::fprintf(stderr, "%s: %s\n", name.c_str(), error.c_str());
            return 1;
        }
        // Storing fills in the hashes the record names its payloads by.
        dv::render::store(*world, *compiled);
        const std::vector<std::byte> record = dv::render::encode(compiled->shader);
        std::ofstream file(out / (name + ".shader"), std::ios::binary);
        write_part(file, record.data(), record.size());
        write_part(file, compiled->spirv.data(), compiled->spirv.size());
        for (const std::string& msl : compiled->msl) write_part(file, msl.data(), msl.size());
        if (!file.flush()) return 1;
        std::printf("%s: %zu entry points, %s\n", name.c_str(), compiled->shader.entries.size(), compiled->shader.compilers.c_str());
    }
    return 0;
}
