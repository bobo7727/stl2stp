#include "step_scene.hpp"

#include "step_check.hpp"

#include <BRepBndLib.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <Geom_Line.hxx>
#include <Geom_Plane.hxx>
#include <Geom_Surface.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <Message.hxx>
#include <Message_Messenger.hxx>
#include <Message_ProgressIndicator.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <Poly_Triangulation.hxx>
#include <Quantity_ColorRGBA.hxx>
#include <STEPCAFControl_Reader.hxx>
#include <Precision.hxx>
#include <STEPCAFControl_ExternFile.hxx>
#include <STEPControl_Reader.hxx>
#include <ShapeAnalysis_ShapeTolerance.hxx>
#include <ShapeBuild_ReShape.hxx>
#include <ShapeFix_Face.hxx>
#include <ShapeFix_Shape.hxx>
#include <ShapeFix_Wire.hxx>
#include <Standard_Failure.hxx>
#include <NCollection_DataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_Sequence.hxx>
#include <TDataStd_Name.hxx>
#include <TDocStd_Document.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <fstream>
#include <streambuf>
#include <thread>
#include <unordered_map>
#include <unordered_set>

#ifdef __APPLE__
#include <mach/mach.h>
#else
#include <unistd.h>
#endif

namespace step_scene {

const char* status_name(Status status) {
    switch (status) {
    case Status::ok: return "ok";
    case Status::argument: return "argument";
    case Status::io: return "io";
    case Status::format: return "not_step_or_corrupt";
    case Status::truncated: return "truncated";
    case Status::empty: return "no_geometry";
    case Status::too_large: return "too_large";
    case Status::memory: return "out_of_memory_budget";
    case Status::cancelled: return "cancelled";
    case Status::geometry: return "geometry";
    }
    return "unknown";
}

std::uint64_t resident_bytes() {
#ifdef __APPLE__
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) != KERN_SUCCESS) {
        return 0;
    }
    return info.phys_footprint;
#else
    std::ifstream input("/proc/self/statm");
    std::uint64_t total = 0, resident = 0;
    input >> total >> resident;
    return resident * static_cast<std::uint64_t>(sysconf(_SC_PAGESIZE));
#endif
}

namespace {

using Clock = std::chrono::steady_clock;
double since(Clock::time_point start) { return std::chrono::duration<double>(Clock::now() - start).count(); }

// One stop reason shared by all threads: the first one wins.
class Stop {
public:
    explicit Stop(const Options& options) : options_(options) {}
    bool poll() {
        if (reason_.load() != Status::ok) { return true; }
        if (options_.cancelled && options_.cancelled()) { set(Status::cancelled); }
        else if (options_.max_memory_bytes && resident_bytes() > options_.max_memory_bytes) { set(Status::memory); }
        else if (options_.max_triangles && triangles.load() > options_.max_triangles) { set(Status::too_large); }
        return reason_.load() != Status::ok;
    }
    bool stopped() const { return reason_.load() != Status::ok; }
    void set(Status status) {
        Status expected = Status::ok;
        reason_.compare_exchange_strong(expected, status);
    }
    void check() {
        poll();
        switch (reason_.load()) {
        case Status::ok: return;
        case Status::memory: throw Error(Status::memory, "The model needs more memory than this device allows");
        case Status::too_large:
            throw Error(Status::too_large, "The model needs more than " + std::to_string(options_.max_triangles) + " triangles");
        default: throw Error(reason_.load(), "Cancelled");
        }
    }
    std::atomic<std::uint64_t> triangles{0};
private:
    const Options& options_;
    std::atomic<Status> reason_{Status::ok};
};

// Lets OCCT ask at its own safe points. Every thread has its own indicator.
class Guard : public Message_ProgressIndicator {
public:
    explicit Guard(Stop& stop) : stop_(stop) {}
    bool UserBreak() override { return (++calls_ % 16) == 1 ? stop_.poll() : stop_.stopped(); }
    void Show(const Message_ProgressScope&, const bool) override {}
private:
    Stop& stop_;
    unsigned calls_ = 0;
};

// OCCT's parser has no progress or cancel, but it reads a stream: end the stream to stop it.
class StepBuffer : public std::streambuf {
public:
    StepBuffer(const std::string& path, Stop& stop) : stop_(stop), block_(1 << 18) {
        file_.open(path, std::ios::in | std::ios::binary);
    }
    bool is_open() const { return file_.is_open(); }
protected:
    int_type underflow() override {
        if (stop_.poll()) { return traits_type::eof(); }
        const auto count = file_.sgetn(block_.data(), static_cast<std::streamsize>(block_.size()));
        if (count <= 0) { return traits_type::eof(); }
        setg(block_.data(), block_.data(), block_.data() + count);
        return traits_type::to_int_type(block_[0]);
    }
private:
    Stop& stop_;
    std::filebuf file_;
    std::vector<char> block_;
};

// Cheap checks before OCCT sees the file.
std::string precheck(const std::string& path, const Options& options) {
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    if (!input) { throw Error(Status::io, "Cannot open the file"); }
    const auto size = static_cast<std::uint64_t>(input.tellg());
    if (size == 0) { throw Error(Status::empty, "The file is empty"); }
    if (options.max_file_bytes && size > options.max_file_bytes) {
        throw Error(Status::too_large, "The file is " + std::to_string(size / 1000000) + " MB; the limit is " +
                                           std::to_string(options.max_file_bytes / 1000000) + " MB");
    }
    std::string head(std::min<std::uint64_t>(size, 65536), '\0');
    input.seekg(0);
    input.read(&head[0], static_cast<std::streamsize>(head.size()));
    if (head.substr(0, 2) == "PK") { throw Error(Status::format, "Compressed STEP (.stpZ/zip) is not supported yet"); }
    if (head.find("ISO-10303-21") == std::string::npos) { throw Error(Status::format, "This is not a STEP file"); }
    std::string tail(std::min<std::uint64_t>(size, 4096), '\0');
    input.seekg(static_cast<std::streamoff>(size - tail.size()));
    input.read(&tail[0], static_cast<std::streamsize>(tail.size()));
    if (!input) { throw Error(Status::io, "Cannot read the file"); }
    if (tail.find("END-ISO-10303-21") == std::string::npos) {
        throw Error(Status::truncated, "The file is incomplete: its end marker is missing");
    }
    const auto schema = head.find("FILE_SCHEMA");
    if (schema == std::string::npos) { return ""; }
    const auto first = head.find('\'', schema);
    const auto last = first == std::string::npos ? first : head.find('\'', first + 1);
    return last == std::string::npos ? "" : head.substr(first + 1, last - first - 1);
}

// OCCT's parser guesses its way through broken statements and can crash on what it guessed.
// Real files, however large, have well-formed statements: #1=NAME(...); with balanced brackets.
void check_syntax(const std::string& path, Stop& stop) {
    StepBuffer buffer(path, stop);
    std::istream input(&buffer);
    std::vector<char> block(1 << 18);
    int depth = 0;
    bool text = false, comment = false, data = false, equals = false;
    char before = 0;
    std::string word;
    while (input.read(block.data(), static_cast<std::streamsize>(block.size())), input.gcount() > 0) {
        const char* const end = block.data() + input.gcount();
        for (const char* p = block.data(); p != end; ++p) {
            const char c = *p, previous = before;
            before = c;
            if (comment) {
                comment = !(previous == '*' && c == '/');
            } else if (text) {
                text = c != '\'';
            } else if (c == '\'') {
                text = true;
            } else if (previous == '/' && c == '*') {
                comment = true;
            } else if (!data) { // header, up to the word DATA
                if (c == ';') {
                    data = word == "DATA";
                    word.clear();
                } else if (static_cast<unsigned char>(c) > ' ' && word.size() < 8) { word += c; }
            } else {
                bool good = true;
                if (previous == '#') { good = c >= '0' && c <= '9'; }
                if (c == '(') { ++depth; }
                else if (c == ')') { good = good && --depth >= 0; }
                else if (c == '=') {
                    good = good && depth == 0 && !equals;
                    equals = true;
                } else if (c == ';') {
                    good = good && depth == 0;
                    equals = false;
                    word.clear();
                } else if (!equals && word.size() < 24 && static_cast<unsigned char>(c) > ' ') { word += c; }
                if (!good) { throw Error(Status::format, "The STEP data is damaged near " + (word.empty() ? "the start" : word)); }
            }
        }
    }
    stop.check();
    if (text || comment) { throw Error(Status::format, "The STEP data is damaged: a text has no end"); }
}

Color to_color(const Quantity_ColorRGBA& value) {
    // OCCT stores linear RGB; the screen and the numbers in the STEP file are sRGB.
    double r = 0, g = 0, b = 0;
    value.GetRGB().Values(r, g, b, Quantity_TOC_sRGB);
    const auto byte = [](double v) { return static_cast<std::uint8_t>(std::lround(std::min(1.0, std::max(0.0, v)) * 255)); };
    // A fully transparent colour would look like a missing part.
    return {byte(r), byte(g), byte(b), std::max<std::uint8_t>(byte(value.Alpha()), 16)};
}

bool label_color(const TDF_Label& label, Color& color) {
    Quantity_ColorRGBA value;
    for (const auto type : {XCAFDoc_ColorSurf, XCAFDoc_ColorGen}) {
        if (XCAFDoc_ColorTool::GetColor(label, type, value)) {
            color = to_color(value);
            return true;
        }
    }
    return false;
}

std::string label_name(const TDF_Label& label) {
    occ::handle<TDataStd_Name> name;
    if (!label.FindAttribute(TDataStd_Name::GetID(), name)) { return ""; }
    const TCollection_ExtendedString& text = name->Get();
    std::string utf8(static_cast<std::size_t>(text.LengthOfCString()) + 1, '\0');
    char* data = &utf8[0];
    text.ToUTF8CString(data);
    utf8.resize(std::char_traits<char>::length(utf8.c_str()));
    return utf8;
}

void extend(Bounds& bounds, const gp_Pnt& point) {
    for (int axis = 0; axis < 3; ++axis) {
        const auto i = static_cast<std::size_t>(axis);
        bounds.minimum[i] = std::min(bounds.minimum[i], point.Coord(axis + 1));
        bounds.maximum[i] = std::max(bounds.maximum[i], point.Coord(axis + 1));
    }
}

using ShapeColors = std::unordered_map<TopoDS_Shape, Color, TopTools_ShapeMapHasher, TopTools_ShapeMapHasher>;

// One independent piece of a part. Pieces never share faces or edges, so threads do not meet.
struct Piece {
    std::size_t part = 0;
    TopoDS_Shape shape;
    double deflection = 0;
    int weight = 0;
    bool failed = false;
    std::uint64_t faces = 0, failed_faces = 0;
    Mesh mesh;
};

class Loader {
public:
    Loader(const Options& options, Scene& scene, Stop& stop) : options_(options), scene_(scene), stop_(stop) {}

    void run(const occ::handle<TDocStd_Document>& document) {
        NCollection_Sequence<TDF_Label> roots;
        XCAFDoc_DocumentTool::ShapeTool(document->Main())->GetFreeShapes(roots);
        for (int i = 1; i <= roots.Length(); ++i) { visit(roots.Value(i), TopLoc_Location(), -1, Color{}, false, 0); }
        if (parts_.empty()) { throw Error(Status::empty, "The file has no surfaces to display"); }

        Bnd_Box box;
        for (const auto& part : parts_) { boxes_.push_back(rough_box(part)); }
        for (std::size_t i = 0; i < scene_.nodes.size(); ++i) {
            if (scene_.nodes[i].mesh >= 0) {
                box.Add(boxes_[static_cast<std::size_t>(scene_.nodes[i].mesh)].Transformed(locations_[i].Transformation()));
            }
        }
        const double diagonal = box.IsVoid() ? 0 : std::sqrt(box.SquareExtent());
        if (!std::isfinite(diagonal) || diagonal <= 0 || diagonal > 1e9) {
            throw Error(Status::geometry, "The model has no usable size");
        }
        split(diagonal * options_.linear_ratio);
        process();
        collect();
    }

private:
    void visit(const TDF_Label& label, const TopLoc_Location& parent_location, int parent, Color color, bool has_color,
               int depth) {
        if (depth > 200) { throw Error(Status::format, "The assembly is nested too deeply"); }
        stop_.check();
        TDF_Label definition = label;
        TopLoc_Location location = parent_location;
        const bool reference = XCAFDoc_ShapeTool::IsReference(label);
        if (reference) {
            XCAFDoc_ShapeTool::GetReferredShape(label, definition);
            location = parent_location * XCAFDoc_ShapeTool::GetLocation(label);
        }
        // A colour on the occurrence wins over the part's own; both win over the parent's.
        Color own{};
        if (label_color(label, own) || (reference && label_color(definition, own))) {
            color = own;
            has_color = true;
        }
        Node node;
        node.name = label_name(definition);
        if (node.name.empty()) { node.name = label_name(label); }
        node.parent = parent;
        node.has_color = has_color;
        if (has_color) { node.color = color; }

        if (XCAFDoc_ShapeTool::IsAssembly(definition)) {
            const int index = static_cast<int>(scene_.nodes.size());
            scene_.nodes.push_back(node);
            locations_.push_back(location);
            NCollection_Sequence<TDF_Label> children;
            XCAFDoc_ShapeTool::GetComponents(definition, children);
            for (int i = 1; i <= children.Length(); ++i) {
                visit(children.Value(i), location, index, color, has_color, depth + 1);
            }
            return;
        }
        const TopoDS_Shape shape = XCAFDoc_ShapeTool::GetShape(definition);
        if (shape.IsNull()) { return; }
        if (!TopExp_Explorer(shape, TopAbs_FACE).More()) { // curves, points or annotation only
            ++scene_.parts_without_faces;
            return;
        }
        const gp_Trsf transform = location.Transformation();
        for (int row = 0; row < 3; ++row) {
            for (int column = 0; column < 4; ++column) {
                node.transform[static_cast<std::size_t>(row * 4 + column)] = transform.Value(row + 1, column + 1);
            }
        }
        const auto found = known_.find(shape);
        if (found != known_.end()) {
            node.mesh = found->second;
        } else {
            node.mesh = static_cast<int>(parts_.size());
            known_.emplace(shape, node.mesh);
            parts_.push_back(shape);
            colors_.push_back(face_colors(definition));
        }
        scene_.nodes.push_back(node);
        locations_.push_back(location);
    }

    static ShapeColors face_colors(const TDF_Label& definition) {
        ShapeColors result;
        NCollection_Sequence<TDF_Label> parts;
        XCAFDoc_ShapeTool::GetSubShapes(definition, parts);
        // Bodies first, then faces, so a face colour replaces its body's colour.
        for (const bool faces : {false, true}) {
            for (int i = 1; i <= parts.Length(); ++i) {
                Color color{};
                const TopoDS_Shape sub = XCAFDoc_ShapeTool::GetShape(parts.Value(i));
                if (sub.IsNull() || (sub.ShapeType() == TopAbs_FACE) != faces || !label_color(parts.Value(i), color)) {
                    continue;
                }
                for (TopExp_Explorer face(sub, TopAbs_FACE); face.More(); face.Next()) { result[face.Current()] = color; }
            }
        }
        return result;
    }

    // Before repair a face can have an infinite box, but its edges are always finite curves.
    static Bnd_Box rough_box(const TopoDS_Shape& shape) {
        Bnd_Box box;
        for (TopExp_Explorer face(shape, TopAbs_FACE); face.More(); face.Next()) {
            Bnd_Box one;
            for (TopExp_Explorer edge(face.Current(), TopAbs_EDGE); edge.More(); edge.Next()) {
                BRepBndLib::Add(edge.Current(), one, false);
            }
            if (one.IsVoid()) { BRepBndLib::AddOptimal(face.Current(), one, true, false); } // tessellated or a full sphere
            if (!one.IsVoid() && !one.IsOpen()) { box.Add(one); }
        }
        return box;
    }

    // Solids, loose shells and loose faces, or the whole shape if any two of them share an edge or a vertex.
    static std::vector<TopoDS_Shape> independent_bodies(const TopoDS_Shape& shape) {
        std::vector<TopoDS_Shape> bodies;
        for (TopExp_Explorer it(shape, TopAbs_SOLID); it.More(); it.Next()) { bodies.push_back(it.Current()); }
        for (TopExp_Explorer it(shape, TopAbs_SHELL, TopAbs_SOLID); it.More(); it.Next()) { bodies.push_back(it.Current()); }
        for (TopExp_Explorer it(shape, TopAbs_FACE, TopAbs_SHELL); it.More(); it.Next()) { bodies.push_back(it.Current()); }
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> all, own;
        for (const auto& body : bodies) {
            own.Clear();
            TopExp::MapShapes(body, TopAbs_EDGE, own);
            TopExp::MapShapes(body, TopAbs_VERTEX, own);
            for (int i = 1; i <= own.Extent(); ++i) {
                // Compare without location: two placements of one body share its data.
                const int before = all.Extent();
                if (all.Add(own(i).Located(TopLoc_Location())) <= before) { return {shape}; }
            }
        }
        return bodies.size() < 2 ? std::vector<TopoDS_Shape>{shape} : bodies;
    }

    void split(double model_deflection) {
        for (std::size_t part = 0; part < parts_.size(); ++part) {
            const TopoDS_Shape& shape = parts_[part];
            const Bnd_Box& box = boxes_[part];
            const double size = box.IsVoid() ? 0 : std::sqrt(box.SquareExtent());
            // Small parts of a big assembly still get a sensible shape.
            const double deflection = std::max(1e-6, size > 0 ? std::min(model_deflection, size * 0.01) : model_deflection);
            for (const auto& solid : independent_bodies(shape)) {
                Piece piece;
                piece.part = part;
                piece.shape = solid;
                piece.deflection = deflection;
                for (TopExp_Explorer face(solid, TopAbs_FACE); face.More(); face.Next()) { ++piece.weight; }
                pieces_.push_back(std::move(piece));
            }
        }
        std::stable_sort(pieces_.begin(), pieces_.end(), [](const Piece& a, const Piece& b) { return a.weight > b.weight; });
    }

    void process() {
        std::atomic<std::size_t> next{0}, done{0};
        const auto start = Clock::now();
        const std::size_t most = (pieces_.size() * 9 + 9) / 10;
        const auto work = [&] {
            const occ::handle<Guard> guard = new Guard(stop_);
            for (std::size_t i = next++; i < pieces_.size() && !stop_.poll(); i = next++) {
                try {
                    process(pieces_[i], guard);
                } catch (const std::bad_alloc&) {
                    stop_.set(Status::memory);
                } catch (const std::exception&) { // keep the other parts, but say that this one is missing
                    pieces_[i].failed = true;
                    pieces_[i].mesh = Mesh();
                }
                pieces_[i].shape.Nullify();
                if (++done == most) { scene_.seconds_most = since(start); }
            }
        };
        const std::size_t count = std::min<std::size_t>(std::max(1u, options_.threads), pieces_.size());
        std::vector<std::thread> threads;
        for (std::size_t i = 1; i < count; ++i) { threads.emplace_back(work); }
        work();
        for (auto& thread : threads) { thread.join(); }
        stop_.check();
    }

    // Flat faces can be meshed as they are. That covers whole models exported from meshes.
    static bool all_flat(const TopoDS_Shape& shape) {
        for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
            TopLoc_Location location;
            const occ::handle<Geom_Surface>& surface = BRep_Tool::Surface(TopoDS::Face(it.Current()), location);
            if (surface.IsNull() || !surface->IsKind(STANDARD_TYPE(Geom_Plane))) { return false; }
        }
        return true;
    }

    // STEP files converted from meshes store every triangle as a CAD face: take the corners, skip the mesher.
    bool take_triangles(Piece& piece) const {
        Mesh mesh;
        std::uint64_t faces = 0;
        std::unordered_set<const TopoDS_TShape*> seen;
        const ShapeColors& colors = colors_[piece.part];
        for (TopExp_Explorer it(piece.shape, TopAbs_FACE); it.More(); it.Next()) {
            gp_Pnt corners[3];
            TopoDS_Vertex first, second;
            int count = 0;
            bool third = false;
            for (TopExp_Explorer edges(it.Current(), TopAbs_EDGE); edges.More(); edges.Next()) {
                if (++count > 3) { return false; }
                const TopoDS_Edge edge = TopoDS::Edge(edges.Current());
                double from = 0, to = 0;
                const occ::handle<Geom_Curve> curve = BRep_Tool::Curve(edge, from, to);
                if (curve.IsNull() || !curve->IsKind(STANDARD_TYPE(Geom_Line))) { return false; }
                const TopoDS_Vertex a = TopExp::FirstVertex(edge, true), b = TopExp::LastVertex(edge, true);
                if (a.IsNull() || b.IsNull()) { return false; }
                if (count == 1) {
                    first = a;
                    second = b;
                }
                for (const auto& vertex : {a, b}) {
                    if (count > 1 && !vertex.IsSame(first) && !vertex.IsSame(second)) {
                        const gp_Pnt point = BRep_Tool::Pnt(vertex);
                        if (third && point.Distance(corners[2]) > 1e-6) { return false; }
                        corners[2] = point;
                        third = true;
                    }
                }
                if (seen.insert(edge.TShape().get()).second) {
                    for (const auto& vertex : {a, b}) {
                        const gp_Pnt point = BRep_Tool::Pnt(vertex);
                        for (int axis = 1; axis <= 3; ++axis) { mesh.edges.push_back(static_cast<float>(point.Coord(axis))); }
                    }
                }
            }
            if (count != 3 || !third) { return false; }
            corners[0] = BRep_Tool::Pnt(first);
            corners[1] = BRep_Tool::Pnt(second);
            gp_Vec normal = gp_Vec(corners[0], corners[1]).Crossed(gp_Vec(corners[0], corners[2]));
            if (normal.Magnitude() > 0) { normal.Normalize(); }
            for (const auto& corner : corners) {
                mesh.indices.push_back(static_cast<std::uint32_t>(mesh.positions.size() / 3));
                for (int axis = 1; axis <= 3; ++axis) {
                    mesh.positions.push_back(static_cast<float>(corner.Coord(axis)));
                    mesh.normals.push_back(static_cast<float>(normal.Coord(axis)));
                }
            }
            const auto color = colors.find(it.Current());
            mesh.colors.push_back(color == colors.end() ? Color{0, 0, 0, 0} : color->second);
            ++faces;
        }
        piece.mesh = std::move(mesh);
        piece.faces = faces;
        return true;
    }

    void process(Piece& piece, const occ::handle<Guard>& guard) {
        if (!options_.library_healing && all_flat(piece.shape)) {
            if (!take_triangles(piece)) { process(piece, guard, false); }
            if (piece.failed_faces == 0 || stop_.stopped()) {
                stop_.triangles += piece.mesh.indices.size() / 3;
                return;
            }
            piece.mesh = Mesh();
            piece.faces = piece.failed_faces = 0;
        }
        process(piece, guard, !options_.library_healing);
        stop_.triangles += piece.mesh.indices.size() / 3;
    }

    void process(Piece& piece, const occ::handle<Guard>& guard, bool repair) {
        TopoDS_Shape shape = piece.shape;
        const ShapeColors& source_colors = colors_[piece.part];
        ShapeColors moved;
        const ShapeColors* colors = &source_colors;
        if (repair) {
            // STEP files rarely store edges in surface coordinates, and the mesher needs them.
            ShapeAnalysis_ShapeTolerance tolerance;
            const occ::handle<ShapeFix_Shape> fix = new ShapeFix_Shape(shape);
            fix->SetPrecision(std::min(1e-2, std::max(Precision::Confusion(), tolerance.Tolerance(shape, 0, TopAbs_VERTEX))));
            fix->SetMaxTolerance(1.0);
            const occ::handle<ShapeFix_Face> face = fix->FixFaceTool();
            face->FixIntersectingWiresMode() = 0;
            face->FixLoopWiresMode() = 0;
            face->FixSmallAreaWireMode() = 0;
            const occ::handle<ShapeFix_Wire> wire = fix->FixWireTool();
            wire->FixSelfIntersectionMode() = 0; // only matters for later CAD work, not for display
            fix->Perform(guard->Start());
            if (stop_.poll()) { return; }
            if (!fix->Shape().IsNull()) { shape = fix->Shape(); }
            for (TopExp_Explorer source(piece.shape, TopAbs_FACE); source.More() && !source_colors.empty(); source.Next()) {
                const auto color = source_colors.find(source.Current());
                if (color == source_colors.end()) { continue; }
                const TopoDS_Shape now = fix->Context()->Apply(source.Current());
                if (now.IsNull()) { continue; }
                for (TopExp_Explorer it(now, TopAbs_FACE); it.More(); it.Next()) { moved[it.Current()] = color->second; }
            }
            colors = &moved;
        }
        IMeshTools_Parameters parameters;
        parameters.Deflection = piece.deflection;
        parameters.Angle = options_.angular;
        parameters.InParallel = false;
        parameters.AllowQualityDecrease = true;
        BRepMesh_IncrementalMesh mesher(shape, parameters, guard->Start());
        if (stop_.poll()) { return; }
        for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
            const auto color = colors->find(it.Current());
            add_face(TopoDS::Face(it.Current()), color == colors->end() ? Color{0, 0, 0, 0} : color->second, piece);
        }
        add_edges(shape, piece.mesh);
        BRepTools::Clean(shape); // OCCT's copy of the triangles; ours is in the piece
    }

    static void add_face(const TopoDS_Face& face, Color color, Piece& piece) {
        Mesh& mesh = piece.mesh;
        ++piece.faces;
        TopLoc_Location location;
        const occ::handle<Poly_Triangulation> source = BRep_Tool::Triangulation(face, location);
        if (source.IsNull() || source->NbTriangles() == 0) {
            ++piece.failed_faces;
            return;
        }
        const gp_Trsf transform = location.Transformation();
        const bool reversed = (face.Orientation() == TopAbs_REVERSED) != transform.IsNegative();
        const auto base = static_cast<std::uint32_t>(mesh.positions.size() / 3);
        source->ComputeNormals();
        for (int i = 1; i <= source->NbNodes(); ++i) {
            const gp_Pnt point = source->Node(i).Transformed(transform);
            gp_Dir normal = source->Normal(i).Transformed(transform);
            if (reversed) { normal.Reverse(); }
            for (int axis = 1; axis <= 3; ++axis) {
                mesh.positions.push_back(static_cast<float>(point.Coord(axis)));
                mesh.normals.push_back(static_cast<float>(normal.Coord(axis)));
            }
        }
        for (int i = 1; i <= source->NbTriangles(); ++i) {
            int a = 0, b = 0, c = 0;
            source->Triangle(i).Get(a, b, c);
            if (reversed) { std::swap(b, c); }
            for (const int node : {a, b, c}) { mesh.indices.push_back(base + static_cast<std::uint32_t>(node - 1)); }
            mesh.colors.push_back(color);
        }
    }

    static void add_edges(const TopoDS_Shape& shape, Mesh& mesh) {
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> edges;
        TopExp::MapShapes(shape, TopAbs_EDGE, edges);
        for (int i = 1; i <= edges.Extent(); ++i) {
            occ::handle<Poly_PolygonOnTriangulation> polygon;
            occ::handle<Poly_Triangulation> source;
            TopLoc_Location location;
            BRep_Tool::PolygonOnTriangulation(TopoDS::Edge(edges(i)), polygon, source, location);
            if (polygon.IsNull() || source.IsNull()) { continue; }
            for (int k = 1; k < polygon->NbNodes(); ++k) {
                for (const int node : {polygon->Node(k), polygon->Node(k + 1)}) {
                    const gp_Pnt point = source->Node(node).Transformed(location.Transformation());
                    for (int axis = 1; axis <= 3; ++axis) { mesh.edges.push_back(static_cast<float>(point.Coord(axis))); }
                }
            }
        }
    }

    void collect() {
        std::vector<bool> failed(parts_.size(), false);
        scene_.meshes.resize(parts_.size());
        for (auto& piece : pieces_) {
            Mesh& mesh = scene_.meshes[piece.part];
            if (piece.failed) { failed[piece.part] = true; }
            scene_.faces += piece.faces;
            scene_.failed_faces += piece.failed_faces;
            scene_.unique_triangles += piece.mesh.indices.size() / 3;
            const auto base = static_cast<std::uint32_t>(mesh.positions.size() / 3);
            const auto append = [](auto& to, const auto& from) { to.insert(to.end(), from.begin(), from.end()); };
            for (auto& index : piece.mesh.indices) { index += base; }
            append(mesh.positions, piece.mesh.positions);
            append(mesh.normals, piece.mesh.normals);
            append(mesh.indices, piece.mesh.indices);
            append(mesh.colors, piece.mesh.colors);
            append(mesh.edges, piece.mesh.edges);
            piece.mesh = Mesh();
        }
        scene_.failed_parts = static_cast<int>(std::count(failed.begin(), failed.end(), true));
        for (std::size_t i = 0; i < scene_.nodes.size(); ++i) {
            Node& node = scene_.nodes[i];
            if (node.mesh < 0) { continue; }
            const auto part = static_cast<std::size_t>(node.mesh);
            node.failed = failed[part];
            const gp_Trsf transform = locations_[i].Transformation();
            const auto& positions = scene_.meshes[part].positions;
            scene_.instance_triangles += scene_.meshes[part].indices.size() / 3;
            for (std::size_t k = 0; k + 2 < positions.size(); k += 3) {
                extend(scene_.mesh_bounds, gp_Pnt(positions[k], positions[k + 1], positions[k + 2]).Transformed(transform));
            }
            if (options_.measure) {
                Bnd_Box exact;
                BRepBndLib::AddOptimal(parts_[part].Moved(locations_[i]), exact, false, false);
                if (!exact.IsVoid()) {
                    extend(scene_.exact_bounds, exact.CornerMin());
                    extend(scene_.exact_bounds, exact.CornerMax());
                }
            }
        }
        if (scene_.instance_triangles == 0) { throw Error(Status::empty, "No surface of this file could be displayed"); }
    }

    const Options& options_;
    Scene& scene_;
    Stop& stop_;
    std::vector<TopoDS_Shape> parts_;
    std::vector<ShapeColors> colors_;
    std::vector<Bnd_Box> boxes_;
    std::vector<TopLoc_Location> locations_; // parallel to scene_.nodes
    std::vector<Piece> pieces_;
    std::unordered_map<TopoDS_Shape, int, TopTools_ShapeMapHasher, TopTools_ShapeMapHasher> known_;
};

// Must run between reading and any other use of the model, even asking for its units.
void remove_damage(STEPCAFControl_Reader& reader, Scene& scene) {
    const occ::handle<Interface_InterfaceModel> model = reader.ChangeReader().Model();
    if (model.IsNull()) { throw Error(Status::format, "The STEP data is damaged and cannot be read"); }
    const CheckResult result = check_model(model);
    if (!result.structure.empty()) { throw Error(Status::format, "The STEP data is damaged at " + result.structure); }
    if (result.colors_damaged) { reader.SetColorMode(false); }
    scene.colors_damaged = result.colors_damaged;
    scene.source_faces = result.faces;
    scene.dropped_faces = result.dropped_faces;
}

Scene load_unprotected(const std::string& path, const Options& options) {
    Scene scene;
    scene.schema = precheck(path, options);
    Message::DefaultMessenger()->ChangePrinters().Clear();
    Stop stop(options);
    stop.check();
    check_syntax(path, stop);

    occ::handle<TDocStd_Document> document = new TDocStd_Document("BinXCAF");
    XCAFDoc_DocumentTool::Set(document->Main());
    {
        STEPCAFControl_Reader reader;
        reader.SetColorMode(true);
        reader.SetNameMode(true);
        reader.SetLayerMode(false);
        reader.SetPropsMode(false);
        reader.SetGDTMode(false);
        reader.SetMatMode(false);
        reader.SetViewMode(false);
        auto start = Clock::now();
        StepBuffer buffer(path, stop);
        if (!buffer.is_open()) { throw Error(Status::io, "Cannot open the file"); }
        std::istream input(&buffer);
        const auto status = reader.ReadStream(path.c_str(), input);
        stop.check();
        if (status != IFSelect_RetDone) { throw Error(Status::format, "The STEP data is damaged and cannot be read"); }
        scene.seconds_parse = since(start);
        remove_damage(reader, scene);
        NCollection_Sequence<TCollection_AsciiString> lengths, angles, solid_angles;
        reader.ChangeReader().FileUnits(lengths, angles, solid_angles);
        for (int i = 1; i <= lengths.Length(); ++i) {
            const std::string unit = lengths.Value(i).ToCString();
            if (scene.length_unit.find(unit) == std::string::npos) {
                scene.length_unit += (scene.length_unit.empty() ? "" : "+") + unit;
            }
        }
        // OCCT repairs every shape on one thread here, most of the total time. Skip it and repair
        // the parts in parallel later. Only works after reading: OCCT silently drops it before.
        if (!options.library_healing) { reader.SetShapeProcessFlags(ShapeProcess::OperationsFlags()); }
        start = Clock::now();
        const occ::handle<Guard> guard = new Guard(stop);
        const bool transferred = reader.Transfer(document, guard->Start());
        stop.check();
        if (!transferred) { throw Error(Status::empty, "The file has no shape that can be displayed"); }
        scene.seconds_transfer = since(start);
        for (NCollection_DataMap<TCollection_AsciiString, occ::handle<STEPCAFControl_ExternFile>>::Iterator file(
                 reader.ExternFiles()); file.More(); file.Next()) {
            if (file.Value()->GetLoadStatus() != IFSelect_RetDone) {
                scene.missing_files.push_back(file.Key().ToCString());
            }
        }
    }
    const auto start = Clock::now();
    Loader(options, scene, stop).run(document);
    scene.seconds_mesh = since(start);
    return scene;
}

} // namespace

Scene load(const std::string& path, const Options& options) {
    try {
        return load_unprotected(path, options);
    } catch (const Error&) {
        throw;
    } catch (const std::bad_alloc&) {
        throw Error(Status::memory, "Not enough memory for this model");
    } catch (const Standard_Failure& failure) {
        throw Error(Status::geometry, std::string("The geometry cannot be processed: ") + failure.what());
    } catch (const std::exception& failure) {
        throw Error(Status::geometry, std::string("The geometry cannot be processed: ") + failure.what());
    }
}

} // namespace step_scene
