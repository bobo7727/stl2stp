// STEP file -> display scene: triangles, colours, edges, assembly tree, millimetres.
// The public interface and its rules are in stl2stp.h (stl2stp_scene_*).
#ifndef STL2STP_STEP_SCENE_HPP
#define STL2STP_STEP_SCENE_HPP

#include <stl2stp/stl2stp.h>

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace step_scene {

using Color = std::array<std::uint8_t, 4>;

// Vertices are shared inside a CAD face, never across faces.
struct Mesh {
    std::vector<float> positions; // xyz, mm, part coordinates
    std::vector<float> normals;
    std::vector<std::uint32_t> indices;
    std::vector<stl2stp_scene_range> ranges; // one per colour
    std::vector<float> edges;                // line list (xyz xyz), real CAD edges
};

struct Bounds {
    std::array<double, 3> minimum{1e300, 1e300, 1e300}, maximum{-1e300, -1e300, -1e300};
    bool valid() const { return minimum[0] <= maximum[0]; }
};

struct Node {
    std::string name;
    int parent = -1;
    int mesh = -1;                      // -1 = assembly; instances share a mesh
    std::array<double, 12> transform{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0}; // 3x4 row-major, part -> model, mm
    Color color{180, 184, 190, 255};
    bool has_color = false;
};

class Stop;

// Loading fills this from its own threads while another thread reads it. `mutex` guards
// everything except what is published: nodes stop changing once the stage is MESHING, and a
// mesh stops changing once its state is not PENDING.
struct Scene {
    Scene();
    ~Scene();
    stl2stp_status load(const std::string& path, const stl2stp_scene_options& options) noexcept;
    void cancel();

    mutable std::mutex mutex;
    stl2stp_scene_info info{};      // pointers and activity are filled in when asked for
    std::string schema, length_unit, error;
    std::vector<Node> nodes;
    std::vector<Mesh> meshes;
    std::vector<stl2stp_scene_state> states;
    std::vector<std::uint64_t> mesh_faces, mesh_missing;
    std::unique_ptr<Stop> stop;
    bool used = false;
};

std::uint64_t resident_bytes();

} // namespace step_scene

struct stl2stp_scene {
    std::shared_ptr<step_scene::Scene> scene; // a running load keeps its own reference
};
#endif
