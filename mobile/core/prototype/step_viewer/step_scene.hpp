// Prototype: STEP -> display scene (triangles, colours, assembly tree, mm).
// Not part of stl2stp-core and not called by the app.
#ifndef STL2STP_PROTOTYPE_STEP_SCENE_HPP
#define STL2STP_PROTOTYPE_STEP_SCENE_HPP

#include <array>
#include <cstdint>
#include <functional>
#include <stdexcept>
#include <string>
#include <vector>

namespace step_scene {

enum class Status { ok = 0, argument = 2, io = 3, format = 4, truncated = 5, empty = 6,
                    too_large = 7, memory = 8, cancelled = 9, geometry = 10 };
const char* status_name(Status status);

struct Error : std::runtime_error {
    Status status;
    Error(Status code, const std::string& message) : std::runtime_error(message), status(code) {}
};

struct Options {
    double linear_ratio = 5e-4;         // chord error as a share of the model diagonal
    double angular = 0.35;              // radians
    std::uint64_t max_file_bytes = 0;   // 0 = unlimited
    std::uint64_t max_memory_bytes = 0; // resident memory of the process, 0 = unlimited
    std::uint64_t max_triangles = 0;    // unique triangles kept in memory, 0 = unlimited
    unsigned threads = 4;               // independent bodies are repaired and meshed in parallel
    bool library_healing = false;       // OCCT's own single-threaded repair, for comparison
    bool measure = false;               // also compute exact bounds (slow)
    std::function<bool()> cancelled;
};

using Color = std::array<std::uint8_t, 4>;

// One colour of one part. Vertices are shared inside a CAD face, never across faces.
struct Mesh {
    std::vector<float> positions; // xyz, mm, part coordinates
    std::vector<float> normals;
    std::vector<std::uint32_t> indices;
    std::vector<Color> colors;    // one per triangle; alpha 0 = use the instance colour
    std::vector<float> edges;     // line list (xyz xyz), real CAD edges
};

struct Node {
    std::string name;
    int parent = -1;
    int mesh = -1;                       // leaf parts only; meshes are shared by instances
    std::array<double, 12> transform{};  // 3x4 row-major, part -> model, mm
    Color color{180, 184, 190, 255};
    bool has_color = false;
    bool failed = false;                 // the part could not be displayed
};

struct Bounds {
    std::array<double, 3> minimum{1e300, 1e300, 1e300}, maximum{-1e300, -1e300, -1e300};
    bool valid() const { return minimum[0] <= maximum[0]; }
};

struct Scene {
    std::vector<Mesh> meshes;
    std::vector<Node> nodes;
    std::string schema, length_unit;
    Bounds mesh_bounds, exact_bounds;    // exact_bounds only with Options::measure
    std::uint64_t unique_triangles = 0, instance_triangles = 0, faces = 0, failed_faces = 0;
    std::uint64_t source_faces = 0;      // CAD faces stored in the file
    std::uint64_t dropped_faces = 0;     // damaged in the file, not shown
    bool colors_damaged = false;
    int failed_parts = 0, parts_without_faces = 0;
    std::vector<std::string> missing_files; // parts stored in other files that are not available
    double seconds_parse = 0, seconds_transfer = 0, seconds_mesh = 0;
    double seconds_most = 0;             // when 90% of the bodies were ready to draw (progressive display)
};

Scene load(const std::string& path, const Options& options);
std::uint64_t resident_bytes();

} // namespace step_scene
#endif
