// stl2stp-step-probe: loads one STEP file through the public C API while a second thread reads
// the scene, as an app would, and prints one JSON line. See check_step_viewer.py.
#include <stl2stp/stl2stp.h>

#include <BRepBndLib.hxx>
#include <Bnd_Box.hxx>
#include <STEPControl_Reader.hxx>
#include <TopoDS_Shape.hxx>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <set>
#include <string>
#include <sys/resource.h>
#include <thread>
#include <vector>

namespace {

using Clock = std::chrono::steady_clock;
double since(Clock::time_point start) { return std::chrono::duration<double>(Clock::now() - start).count(); }

const char* status_name(stl2stp_status status) {
    switch (status) {
    case STL2STP_OK: return "ok";
    case STL2STP_WARNING_PARTIAL: return "partial";
    case STL2STP_ERROR_ARGUMENT: return "argument";
    case STL2STP_ERROR_IO: return "io";
    case STL2STP_ERROR_FORMAT: return "format";
    case STL2STP_ERROR_EMPTY: return "empty";
    case STL2STP_ERROR_CANCELLED: return "cancelled";
    case STL2STP_ERROR_OCCT: return "occt";
    case STL2STP_ERROR_MEMORY: return "memory";
    case STL2STP_ERROR_TRUNCATED: return "truncated";
    case STL2STP_ERROR_TOO_LARGE: return "too_large";
    default: return "unexpected";
    }
}

std::string quoted(const std::string& text) {
    std::string result = "\"";
    for (const char c : text) {
        if (c == '"' || c == '\\') { result += '\\'; result += c; }
        else if (static_cast<unsigned char>(c) < 0x20) { result += ' '; }
        else { result += c; }
    }
    return result + "\"";
}

void require(bool condition, const char* what) {
    if (!condition) {
        std::cout << "{\"status\":\"api_rule_broken\",\"message\":" << quoted(what) << "}" << std::endl;
        std::_Exit(3);
    }
}

void check_mesh(const stl2stp_scene_mesh& mesh) {
    require(mesh.index_count % 3 == 0 && mesh.edge_vertex_count % 2 == 0, "whole triangles and lines");
    require(mesh.faces_missing <= mesh.faces, "missing faces");
    for (std::uint32_t i = 0; i < mesh.index_count; ++i) { require(mesh.indices[i] < mesh.vertex_count, "index in range"); }
    for (std::uint32_t i = 0; i < mesh.vertex_count * 3; ++i) {
        require(std::isfinite(mesh.positions[i]) && std::isfinite(mesh.normals[i]), "finite vertices");
    }
    std::uint32_t next = 0;
    for (std::uint32_t i = 0; i < mesh.range_count; ++i) {
        require(mesh.ranges[i].first_index == next && mesh.ranges[i].index_count > 0, "ranges are in order");
        next += mesh.ranges[i].index_count;
    }
    require(next == mesh.index_count, "ranges cover all triangles");
}

// What a viewer does during the load: look at the progress, take each mesh once.
class Watcher {
public:
    explicit Watcher(stl2stp_scene* scene) : scene_(scene), thread_([this] { while (!stop_) { look(); std::this_thread::sleep_for(std::chrono::milliseconds(5)); } }) {}
    void finish() {
        stop_ = true;
        thread_.join();
        look();
        for (std::size_t i = 0; i < taken_.size(); ++i) {
            stl2stp_scene_mesh mesh{};
            if (taken_[i] && stl2stp_scene_get_mesh(scene_, static_cast<std::uint32_t>(i), &mesh) == STL2STP_OK) {
                require(mesh.positions == taken_[i], "a mesh does not move once it is ready");
            }
        }
    }
    int early = 0; // meshes that could be drawn before the load had finished

private:
    void look() {
        stl2stp_scene_info info{};
        const bool no_error = *stl2stp_scene_error(scene_) == 0; // first: the load may end between the two calls
        require(stl2stp_scene_get_info(scene_, &info) == STL2STP_OK, "info is always available");
        require(info.progress >= progress_ && info.progress <= 1 && info.stage >= stage_, "progress never goes back");
        progress_ = info.progress;
        stage_ = info.stage;
        stl2stp_scene_node node{};
        stl2stp_scene_mesh mesh{};
        if (info.stage < STL2STP_SCENE_MESHING) {
            require(info.nodes == 0 && *info.schema == 0 && no_error, "nothing is published early");
            return;
        }
        taken_.resize(info.meshes);
        for (std::uint32_t i = 0; i < info.nodes; ++i) {
            require(stl2stp_scene_get_node(scene_, i, &node) == STL2STP_OK && node.name && node.parent < static_cast<int>(i) &&
                        node.mesh < static_cast<int>(info.meshes), "nodes are complete");
        }
        for (std::uint32_t i = 0; i < info.meshes; ++i) {
            if (taken_[i]) { continue; }
            const auto status = stl2stp_scene_get_mesh(scene_, i, &mesh);
            require(status == STL2STP_OK || status == STL2STP_ERROR_NOT_READY, "mesh is there or pending");
            if (status != STL2STP_OK || mesh.vertex_count == 0) { continue; }
            check_mesh(mesh);
            taken_[i] = mesh.positions;
            if (info.stage != STL2STP_SCENE_FINISHED) { ++early; }
        }
    }
    stl2stp_scene* scene_;
    std::atomic<bool> stop_{false};
    double progress_ = 0;
    int stage_ = 0;
    std::vector<const float*> taken_;
    std::thread thread_; // last: starts when everything else exists
};

void write_ply(const stl2stp_scene* scene, const stl2stp_scene_info& info, const std::string& path) {
    std::ofstream output(path, std::ios::binary);
    output << "ply\nformat binary_little_endian 1.0\nelement vertex " << info.triangles_displayed * 3
           << "\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\n"
              "property uchar blue\nelement face "
           << info.triangles_displayed << "\nproperty list uchar int vertex_indices\nend_header\n";
    for (std::uint32_t n = 0; n < info.nodes; ++n) {
        stl2stp_scene_node node{};
        stl2stp_scene_mesh mesh{};
        stl2stp_scene_get_node(scene, n, &node);
        if (node.mesh < 0 || stl2stp_scene_get_mesh(scene, static_cast<std::uint32_t>(node.mesh), &mesh) != STL2STP_OK) { continue; }
        for (std::uint32_t r = 0; r < mesh.range_count; ++r) {
            const auto& range = mesh.ranges[r];
            for (std::uint32_t i = range.first_index; i < range.first_index + range.index_count; ++i) {
                const float* p = mesh.positions + std::size_t{mesh.indices[i]} * 3;
                for (std::size_t row = 0; row < 3; ++row) {
                    const double* m = node.transform + row * 4;
                    const float value = static_cast<float>(m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3]);
                    output.write(reinterpret_cast<const char*>(&value), 4);
                }
                output.write(reinterpret_cast<const char*>(range.use_node_color ? node.color : range.color), 3);
            }
        }
    }
    for (std::uint64_t i = 0; i < info.triangles_displayed; ++i) {
        const char count = 3;
        output.write(&count, 1);
        for (std::uint64_t k = 0; k < 3; ++k) {
            const auto index = static_cast<std::int32_t>(i * 3 + k);
            output.write(reinterpret_cast<const char*>(&index), 4);
        }
    }
}

// Exact size by OCCT's plain reader with its own repair, independent of the scene code.
void print_reference(const std::string& path) {
    STEPControl_Reader reader;
    if (reader.ReadFile(path.c_str()) != IFSelect_RetDone || reader.TransferRoots() <= 0) { return; }
    Bnd_Box box;
    BRepBndLib::AddOptimal(reader.OneShape(), box, false, false);
    if (box.IsVoid()) { return; }
    const gp_Pnt low = box.CornerMin(), high = box.CornerMax();
    std::cout << ",\"exact_mm\":[" << high.X() - low.X() << "," << high.Y() - low.Y() << "," << high.Z() - low.Z() << "]";
}

std::string hex(const std::uint8_t* color) {
    char text[8];
    std::snprintf(text, sizeof text, "#%02x%02x%02x", color[0], color[1], color[2]);
    return text;
}

// An STL to STEP conversion, optionally while the scene loads: neither may disturb the other.
void convert(const std::string& stl, const std::string& step) {
    stl2stp_handle* handle = stl2stp_create();
    auto options = stl2stp_default_export_options();
    options.timestamp = "2026-01-01T00:00:00Z";
    require(stl2stp_load_stl(handle, stl.c_str(), nullptr) >= STL2STP_OK &&
                stl2stp_export_step(handle, step.c_str(), &options, nullptr, nullptr) >= STL2STP_OK, "conversion during a load");
    stl2stp_destroy(handle);
}

} // namespace

int main(int argc, char** argv) {
    auto options = stl2stp_default_scene_options();
    std::string input, ply, stl, converted;
    bool tree = false, reference = false;
    double cancel_after = 0, abandon_after = 0;
    unsigned repeat = 1;
    for (int i = 1; i < argc; ++i) {
        const std::string argument = argv[i];
        const auto value = [&]() -> const char* { return i + 1 < argc ? argv[++i] : "0"; };
        if (argument == "--ply") { ply = value(); }
        else if (argument == "--reference") { reference = true; }
        else if (argument == "--tree") { tree = true; }
        else if (argument == "--threads") { options.threads = std::atoi(value()); }
        else if (argument == "--repeat") { repeat = static_cast<unsigned>(std::atoi(value())); }
        else if (argument == "--max-file-mb") { options.max_file_bytes = std::strtoull(value(), nullptr, 10) * 1000000; }
        else if (argument == "--max-memory-mb") { options.max_memory_bytes = std::strtoull(value(), nullptr, 10) * 1000000; }
        else if (argument == "--max-triangles") { options.max_triangles = std::strtoull(value(), nullptr, 10); }
        else if (argument == "--linear") { options.linear_deflection = std::strtod(value(), nullptr); }
        else if (argument == "--angular") { options.angular_deflection = std::strtod(value(), nullptr); }
        else if (argument == "--cancel-after") { cancel_after = std::strtod(value(), nullptr); }
        else if (argument == "--abandon-after") { abandon_after = std::strtod(value(), nullptr); }
        else if (argument == "--convert") { stl = value(); converted = value(); }
        else { input = argument; }
    }
    if (input.empty()) {
        std::cerr << "usage: stl2stp-step-probe [--ply out.ply] [--tree] [--reference] [--threads N] [--max-file-mb N]\n"
                     "  [--max-memory-mb N] [--max-triangles N] [--linear R] [--angular RAD] [--cancel-after S]\n"
                     "  [--abandon-after S] [--repeat N] [--convert in.stl out.step] file.step\n";
        return 2;
    }
    std::cout.precision(9);

    if (abandon_after > 0) { // the viewer was closed: destroy during the load
        stl2stp_scene* scene = stl2stp_scene_create();
        std::atomic<bool> started{false};
        stl2stp_status status = STL2STP_OK;
        std::thread loader([&] { started = true; status = stl2stp_scene_load(scene, input.c_str(), &options); });
        while (!started) { std::this_thread::yield(); }
        std::this_thread::sleep_for(std::chrono::duration<double>(abandon_after));
        const auto start = Clock::now();
        stl2stp_scene_destroy(scene);
        const double destroy_seconds = since(start);
        loader.join();
        std::cout << "{\"status\":" << quoted(status_name(status)) << ",\"destroy_s\":" << destroy_seconds
                  << ",\"seconds\":" << since(start) << "}\n";
        return 0;
    }

    stl2stp_scene* scene = nullptr;
    stl2stp_status status = STL2STP_OK;
    int early = 0;
    std::uint64_t first_peak = 0;
    double seconds = 0;
    for (unsigned i = 0; i < std::max(1u, repeat); ++i) {
        stl2stp_scene_destroy(scene);
        scene = stl2stp_scene_create();
        Watcher watcher(scene);
        std::thread canceller, converter;
        if (!stl.empty()) {
            converter = std::thread([&] { for (int k = 0; k < 5; ++k) { convert(stl, converted); } });
        }
        const auto start = Clock::now();
        std::atomic<bool> finished{false};
        if (cancel_after > 0) {
            canceller = std::thread([&] {
                while (!finished && since(start) < cancel_after) { std::this_thread::sleep_for(std::chrono::milliseconds(2)); }
                stl2stp_scene_cancel(scene);
            });
        }
        status = stl2stp_scene_load(scene, input.c_str(), &options);
        seconds = since(start);
        finished = true;
        if (canceller.joinable()) { canceller.join(); }
        if (converter.joinable()) { converter.join(); }
        watcher.finish();
        early = watcher.early;
        require(stl2stp_scene_load(scene, input.c_str(), &options) == STL2STP_ERROR_ARGUMENT, "a scene loads one file");
        if (i == 0) {
            stl2stp_scene_info info{};
            stl2stp_scene_get_info(scene, &info);
            first_peak = info.peak_memory_bytes;
        }
    }
    stl2stp_scene_info info{};
    stl2stp_scene_get_info(scene, &info);
    require(info.stage == STL2STP_SCENE_FINISHED, "finished");
    require((status == STL2STP_OK) == (*stl2stp_scene_error(scene) == 0), "every problem has a text");
    rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
    std::cout << "{\"status\":" << quoted(status_name(status)) << ",\"message\":" << quoted(stl2stp_scene_error(scene))
              << ",\"seconds\":" << seconds << ",\"peak_mb\":" << static_cast<double>(usage.ru_maxrss) * 1024 / 1e6
              << ",\"sampled_peak_mb\":" << static_cast<double>(info.peak_memory_bytes) / 1e6
              << ",\"first_peak_mb\":" << static_cast<double>(first_peak) / 1e6;
    if (status < STL2STP_OK) {
        std::cout << "}\n";
        stl2stp_scene_destroy(scene);
        return 1;
    }
    std::uint32_t assemblies = 0;
    std::set<std::string> colors;
    std::uint64_t edges = 0;
    double volume = 0; // signed: positive only if the triangles face outwards
    std::vector<stl2stp_scene_mesh> meshes(info.meshes);
    for (std::uint32_t i = 0; i < info.meshes; ++i) {
        stl2stp_scene_get_mesh(scene, i, &meshes[i]);
        edges += meshes[i].edge_vertex_count / 2;
    }
    for (std::uint32_t i = 0; i < info.nodes; ++i) {
        stl2stp_scene_node node{};
        stl2stp_scene_get_node(scene, i, &node);
        if (node.mesh < 0) { ++assemblies; continue; }
        const auto& mesh = meshes[static_cast<std::size_t>(node.mesh)];
        for (std::uint32_t r = 0; r < mesh.range_count; ++r) {
            if (!mesh.ranges[r].use_node_color) { colors.insert(hex(mesh.ranges[r].color)); }
            else if (node.has_color) { colors.insert(hex(node.color)); }
        }
        for (std::uint32_t k = 0; k < mesh.index_count; k += 3) {
            const float* a = mesh.positions + std::size_t{mesh.indices[k]} * 3;
            const float* b = mesh.positions + std::size_t{mesh.indices[k + 1]} * 3;
            const float* c = mesh.positions + std::size_t{mesh.indices[k + 2]} * 3;
            volume += (double{a[0]} * (double{b[1]} * c[2] - double{b[2]} * c[1]) - double{a[1]} * (double{b[0]} * c[2] - double{b[2]} * c[0]) +
                       double{a[2]} * (double{b[0]} * c[1] - double{b[1]} * c[0])) / 6;
        }
    }
    std::cout << ",\"schema\":" << quoted(info.schema) << ",\"unit\":" << quoted(info.length_unit) << ",\"check_s\":" << info.seconds_check
              << ",\"read_s\":" << info.seconds_read << ",\"convert_s\":" << info.seconds_convert << ",\"mesh_s\":" << info.seconds_mesh
              << ",\"most_s\":" << info.seconds_most << ",\"early\":" << early << ",\"triangles\":" << info.triangles_displayed
              << ",\"unique_triangles\":" << info.triangles << ",\"faces\":" << info.faces << ",\"faces_missing\":" << info.faces_missing
              << ",\"parts\":" << info.parts << ",\"parts_ready\":" << info.parts_ready << ",\"parts_failed\":" << info.parts_failed
              << ",\"parts_without_surfaces\":" << info.parts_without_surfaces << ",\"external_files_missing\":" << info.external_files_missing
              << ",\"meshes\":" << info.meshes << ",\"assemblies\":" << assemblies << ",\"annotations\":" << info.has_annotations
              << ",\"colors_missing\":" << info.colors_missing << ",\"curved\":" << info.has_curved_faces << ",\"edge_lines\":" << edges
              << ",\"volume\":" << volume << ",\"colors\":[";
    const char* separator = "";
    for (const auto& color : colors) { std::cout << separator << quoted(color); separator = ","; }
    std::cout << "],\"minimum\":[" << info.minimum[0] << "," << info.minimum[1] << "," << info.minimum[2] << "],\"size_mm\":["
              << info.maximum[0] - info.minimum[0] << "," << info.maximum[1] - info.minimum[1] << "," << info.maximum[2] - info.minimum[2] << "]";
    if (tree) {
        std::cout << ",\"tree\":[";
        for (std::uint32_t i = 0; i < info.nodes; ++i) {
            stl2stp_scene_node node{};
            stl2stp_scene_get_node(scene, i, &node);
            std::cout << (i ? "," : "") << "{\"name\":" << quoted(node.name) << ",\"parent\":" << node.parent << ",\"mesh\":" << node.mesh
                      << ",\"at\":[" << node.transform[3] << "," << node.transform[7] << "," << node.transform[11] << "],\"color\":"
                      << (node.has_color ? quoted(hex(node.color)) : "null") << "}";
        }
        std::cout << "]";
    }
    if (reference) { print_reference(input); }
    std::cout << "}\n";
    if (!ply.empty()) { write_ply(scene, info, ply); }
    stl2stp_scene_destroy(scene);
    return 0;
}
