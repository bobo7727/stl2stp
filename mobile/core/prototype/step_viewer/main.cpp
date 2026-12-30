// step-scene-probe: loads one STEP file, prints one JSON line, optionally writes a coloured PLY.
#include "step_scene.hpp"

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <set>
#include <sys/resource.h>

namespace {

std::string quoted(const std::string& text) {
    std::string result = "\"";
    for (const char c : text) {
        if (c == '"' || c == '\\') { result += '\\'; result += c; }
        else if (static_cast<unsigned char>(c) < 0x20) { result += ' '; }
        else { result += c; }
    }
    return result + "\"";
}

void print_bounds(const char* name, const step_scene::Bounds& bounds) {
    if (!bounds.valid()) { return; }
    std::cout << ",\"" << name << "\":[";
    for (std::size_t i = 0; i < 3; ++i) { std::cout << (i ? "," : "") << bounds.maximum[i] - bounds.minimum[i]; }
    std::cout << "]";
}

void write_ply(const step_scene::Scene& scene, const std::string& path) {
    std::ofstream output(path, std::ios::binary);
    output << "ply\nformat binary_little_endian 1.0\nelement vertex " << scene.instance_triangles * 3
           << "\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\n"
              "property uchar blue\nelement face "
           << scene.instance_triangles << "\nproperty list uchar int vertex_indices\nend_header\n";
    for (const auto& node : scene.nodes) {
        if (node.mesh < 0) { continue; }
        const auto& mesh = scene.meshes[static_cast<std::size_t>(node.mesh)];
        for (std::size_t i = 0; i < mesh.indices.size(); ++i) {
            const auto& own = mesh.colors[i / 3];
            const auto& color = own[3] ? own : node.color;
            const float* p = &mesh.positions[mesh.indices[i] * std::size_t{3}];
            for (std::size_t row = 0; row < 3; ++row) {
                const double* m = &node.transform[row * 4];
                const float value = static_cast<float>(m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3]);
                output.write(reinterpret_cast<const char*>(&value), 4);
            }
            output.write(reinterpret_cast<const char*>(color.data()), 3);
        }
    }
    for (std::uint64_t i = 0; i < scene.instance_triangles; ++i) {
        const char count = 3;
        output.write(&count, 1);
        for (int k = 0; k < 3; ++k) {
            const auto index = static_cast<std::int32_t>(i * 3 + static_cast<std::uint64_t>(k));
            output.write(reinterpret_cast<const char*>(&index), 4);
        }
    }
}

} // namespace

int main(int argc, char** argv) {
    step_scene::Options options;
    std::string input, ply;
    bool tree = false;
    double cancel_after = 0;
    unsigned repeat = 1;
    for (int i = 1; i < argc; ++i) {
        const std::string argument = argv[i];
        const auto value = [&]() -> const char* { return i + 1 < argc ? argv[++i] : "0"; };
        if (argument == "--ply") { ply = value(); }
        else if (argument == "--measure") { options.measure = true; }
        else if (argument == "--threads") { options.threads = static_cast<unsigned>(std::strtoul(value(), nullptr, 10)); }
        else if (argument == "--library-healing") { options.library_healing = true; }
        else if (argument == "--repeat") { repeat = static_cast<unsigned>(std::strtoul(value(), nullptr, 10)); }
        else if (argument == "--tree") { tree = true; }
        else if (argument == "--max-file-mb") { options.max_file_bytes = std::strtoull(value(), nullptr, 10) * 1000000; }
        else if (argument == "--max-memory-mb") { options.max_memory_bytes = std::strtoull(value(), nullptr, 10) * 1000000; }
        else if (argument == "--max-triangles") { options.max_triangles = std::strtoull(value(), nullptr, 10); }
        else if (argument == "--linear") { options.linear_ratio = std::strtod(value(), nullptr); }
        else if (argument == "--angular") { options.angular = std::strtod(value(), nullptr); }
        else if (argument == "--cancel-after") { cancel_after = std::strtod(value(), nullptr); }
        else { input = argument; }
    }
    if (input.empty()) {
        std::cerr << "usage: step-scene-probe [--ply out.ply] [--tree] [--threads N] [--library-healing] [--measure] [--max-file-mb N]\n"
                     "  [--max-memory-mb N] [--max-triangles N] [--linear R] [--angular RAD] [--cancel-after S] [--repeat N] file.step\n";
        return static_cast<int>(step_scene::Status::argument);
    }
    const auto start = std::chrono::steady_clock::now();
    const auto elapsed = [&] { return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count(); };
    if (cancel_after > 0) { options.cancelled = [&] { return elapsed() > cancel_after; }; }

    auto status = step_scene::Status::ok;
    std::string message;
    step_scene::Scene scene;
    try {
        scene = step_scene::load(input, options);
        const auto first = step_scene::resident_bytes();
        for (unsigned i = 1; i < repeat; ++i) { scene = step_scene::load(input, options); }
        if (repeat > 1) {
            std::cerr << "resident MB after 1: " << first / 1000000 << ", after " << repeat << ": "
                      << step_scene::resident_bytes() / 1000000 << "\n";
        }
    } catch (const step_scene::Error& error) {
        status = error.status;
        message = error.what();
    }
    const double seconds = elapsed();
    rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
    std::cout.precision(9);
    std::cout << "{\"status\":" << quoted(step_scene::status_name(status)) << ",\"seconds\":" << seconds
              << ",\"cpu_seconds\":" << static_cast<double>(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) +
                     static_cast<double>(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
              << ",\"peak_mb\":" << static_cast<double>(usage.ru_maxrss) / 1000.0 * 1.024;
    if (status != step_scene::Status::ok) {
        std::cout << ",\"message\":" << quoted(message) << "}\n";
        return static_cast<int>(status);
    }
    int parts = 0, assemblies = 0, depth = 0;
    std::set<step_scene::Color> colors;
    std::size_t edges = 0;
    for (std::size_t i = 0; i < scene.nodes.size(); ++i) {
        const auto& node = scene.nodes[i];
        int level = 1;
        for (int parent = node.parent; parent >= 0; parent = scene.nodes[static_cast<std::size_t>(parent)].parent) { ++level; }
        depth = std::max(depth, level);
        if (node.mesh < 0) { assemblies += node.failed ? 0 : 1; continue; }
        ++parts;
        bool uses_instance = false;
        for (const auto& color : scene.meshes[static_cast<std::size_t>(node.mesh)].colors) {
            if (color[3]) { colors.insert(color); } else { uses_instance = true; }
        }
        if (uses_instance && node.has_color) { colors.insert(node.color); }
    }
    for (const auto& mesh : scene.meshes) { edges += mesh.edges.size() / 6; }
    std::cout << ",\"schema\":" << quoted(scene.schema) << ",\"unit\":" << quoted(scene.length_unit)
              << ",\"parse_s\":" << scene.seconds_parse << ",\"transfer_s\":" << scene.seconds_transfer
              << ",\"mesh_s\":" << scene.seconds_mesh << ",\"most_s\":" << seconds - scene.seconds_mesh + scene.seconds_most << ",\"triangles\":" << scene.instance_triangles
              << ",\"unique_triangles\":" << scene.unique_triangles << ",\"faces\":" << scene.faces
              << ",\"source_faces\":" << scene.source_faces << ",\"dropped_faces\":" << scene.dropped_faces << ",\"failed_faces\":" << scene.failed_faces
              << ",\"failed_parts\":" << scene.failed_parts << ",\"parts_without_faces\":" << scene.parts_without_faces
              << ",\"missing_files\":" << scene.missing_files.size() << ",\"parts\":" << parts
              << ",\"unique_parts\":" << scene.meshes.size() << ",\"assemblies\":" << assemblies
              << ",\"depth\":" << depth << ",\"colors\":" << colors.size() << ",\"edge_segments\":" << edges;
    print_bounds("size_mm", scene.mesh_bounds);
    print_bounds("exact_mm", scene.exact_bounds);
    std::cout << "}\n";
    if (tree) {
        for (const auto& node : scene.nodes) {
            int level = 0;
            for (int parent = node.parent; parent >= 0; parent = scene.nodes[static_cast<std::size_t>(parent)].parent) { ++level; }
            std::cout << std::string(static_cast<std::size_t>(level) * 2, ' ') << (node.mesh < 0 ? "[+] " : "- ") << node.name;
            if (node.has_color) { std::cout << " #" << std::hex << std::setfill('0') << std::setw(6) << (node.color[0] << 16 | node.color[1] << 8 | node.color[2]) << std::dec; }
            std::cout << "\n";
        }
    }
    if (!ply.empty()) { write_ply(scene, ply); }
    return 0;
}
