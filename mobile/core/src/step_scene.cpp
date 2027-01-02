#include "step_scene.hpp"

#include "internal.hpp"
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
#include <STEPControl_Reader.hxx>
#include <ShapeAnalysis_ShapeTolerance.hxx>
#include <ShapeBuild_ReShape.hxx>
#include <ShapeFix_Face.hxx>
#include <ShapeFix_Shape.hxx>
#include <ShapeFix_Wire.hxx>
#include <Standard_OutOfMemory.hxx>
#include <Standard_Failure.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_Sequence.hxx>
#include <TDataStd_Name.hxx>
#include <TDocStd_Document.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TransferBRep.hxx>
#include <Transfer_TransientProcess.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>
#include <XSControl_TransferReader.hxx>
#include <XSControl_WorkSession.hxx>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cmath>
#include <fstream>
#include <filesystem>
#include <functional>
#include <map>
#include <mutex>
#include <numeric>
#include <streambuf>
#include <thread>
#include <unordered_map>
#include <unordered_set>

#include <pthread.h>

#ifdef __APPLE__
#include <TargetConditionals.h>
#include <mach/mach.h>
#if TARGET_OS_IPHONE
#include <os/proc.h>
#endif
#else
#include <unistd.h>
#endif

namespace step_scene {

using stl2stp::Error;
using Options = stl2stp_scene_options;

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

// One stop reason shared by all threads: the first one wins.
class Stop {
public:
    bool stopped() const { return reason_.load() != STL2STP_OK; }
    void set(stl2stp_status status) {
        stl2stp_status expected = STL2STP_OK;
        reason_.compare_exchange_strong(expected, status);
    }
    void check() const {
        switch (reason_.load()) {
        case STL2STP_OK: return;
        case STL2STP_ERROR_MEMORY: throw Error(STL2STP_ERROR_MEMORY, "The model needs more memory than this device allows");
        case STL2STP_ERROR_TOO_LARGE: throw Error(STL2STP_ERROR_TOO_LARGE, "The model needs more triangles than the limit");
        default: throw Error(reason_.load(), "Cancelled");
        }
    }
    void alive() { ++activity_; }
    std::uint64_t activity() const { return activity_.load(); }
private:
    std::atomic<stl2stp_status> reason_{STL2STP_OK};
    std::atomic<std::uint64_t> activity_{0};
};

Scene::Scene() : stop(new Stop) { info.stage = STL2STP_SCENE_WAITING; }
Scene::~Scene() = default;
void Scene::cancel() { stop->set(STL2STP_ERROR_CANCELLED); }

// The memory use at which loading stops; 0 = no limit.
static std::uint64_t memory_limit(const Options& options) {
    if (options.max_memory_bytes) { return options.max_memory_bytes; }
#if defined(__APPLE__) && TARGET_OS_IPHONE
    const std::uint64_t available = os_proc_available_memory();
    if (available) { return resident_bytes() + available / 10 * 7; }
#endif
    return 0;
}

namespace {

using Clock = std::chrono::steady_clock;
double since(Clock::time_point start) { return std::chrono::duration<double>(Clock::now() - start).count(); }

// OCCT recurses deeply, and iOS gives a secondary thread only 512 KB of stack.
class BigStackThread {
public:
    explicit BigStackThread(std::function<void()> work) : work_(new std::function<void()>(std::move(work))) {
        pthread_attr_t attributes;
        pthread_attr_init(&attributes);
        pthread_attr_setstacksize(&attributes, 8 << 20);
        started_ = pthread_create(&thread_, &attributes, &BigStackThread::run, work_.get()) == 0;
        pthread_attr_destroy(&attributes);
    }
    ~BigStackThread() { join(); }
    BigStackThread(const BigStackThread&) = delete;
    BigStackThread& operator=(const BigStackThread&) = delete;
    bool started() const { return started_; }
    void join() {
        if (started_ && !joined_) { pthread_join(thread_, nullptr); }
        joined_ = true;
    }
private:
    static void* run(void* work) {
        (*static_cast<std::function<void()>*>(work))();
        return nullptr;
    }
    std::unique_ptr<std::function<void()>> work_;
    pthread_t thread_{};
    bool started_ = false, joined_ = false;
};

// Lets OCCT stop at its own safe points. Every thread has its own indicator.
class Guard : public Message_ProgressIndicator {
public:
    explicit Guard(Stop& stop, std::function<void(double)> report = {}) : stop_(stop), report_(std::move(report)) {}
    bool UserBreak() override {
        stop_.alive();
        return stop_.stopped();
    }
    void Show(const Message_ProgressScope&, const bool) override {
        if (report_) { report_(GetPosition()); }
    }
private:
    Stop& stop_;
    std::function<void(double)> report_;
};

// Writes STEP text in a form that leaves OCCT's scanner nothing to guess, one block after the other.
// Its rules for texts and comments are not those of STEP: it ends a text at the first apostrophe before
// a comma or bracket, also at one that is part of a name. What it then takes for data would never have
// been checked. Here a comment becomes a space and an apostrophe inside a text \X\27, which OCCT turns
// back into an apostrophe. Everything else in a text stays as it is.
class Cleaner {
public:
    void add(const char* p, const char* const end, std::string& out) {
        while (p != end) {
            if (state_ == State::plain || (state_ == State::text && directive_.empty() && !shifted_)) {
                const char* const start = p; // most of the file: nothing to do
                if (state_ == State::plain) {
                    while (p != end && *p != '\'' && *p != '/' && *p != '\t') { ++p; }
                } else {
                    while (p != end && *p != '\'' && *p != '\\') { ++p; }
                }
                out.append(start, p);
                if (p == end) { return; }
            }
            one(*p++, out);
        }
    }
    bool outside() const { return state_ == State::plain; }

private:
    enum class State { plain, slash, comment, star, text, quote };

    void one(char c, std::string& out) {
        switch (state_) {
        case State::plain:
            if (c == '/') {
                state_ = State::slash;
            } else {
                if (c == '\'') { state_ = State::text; }
                out += c == '\t' ? ' ' : c; // OCCT does not end a text before a tab
            }
            break;
        case State::slash:
            if (c == '*') {
                state_ = State::comment;
            } else if (after_text_) {
                after_text_ = false;
                go_on(out);
                text('/', out);
                one(c, out);
            } else { // was no comment
                out += '/';
                state_ = State::plain;
                one(c, out);
            }
            break;
        case State::comment:
            if (c == '*') { state_ = State::star; }
            break;
        case State::star:
            if (c == '/') {
                (after_text_ ? gap_ : out) += ' ';
                state_ = after_text_ ? State::quote : State::plain;
                after_text_ = false;
            } else if (c != '*') { state_ = State::comment; }
            break;
        case State::text:
            if (c == '\'') {
                state_ = State::quote;
            } else { text(c, out); }
            break;
        case State::quote: // an apostrophe: the end of the text, or part of it?
            if (c == '\'' && gap_.empty()) {
                state_ = State::text;
                apostrophe(out);
            } else if (c == ',' || c == ')') {
                state_ = State::plain;
                out += directive_;
                out += '\'';
                if (!gap_.empty()) { out += ' '; }
                out += c;
                directive_.clear();
                gap_.clear();
                shifted_ = false;
            } else if ((c == ' ' || c == '\t' || c == '\r' || c == '\n') && gap_.size() < 4096) {
                gap_ += c;
            } else if (c == '/') { // a comment before the comma?
                after_text_ = true;
                state_ = State::slash;
            } else {
                go_on(out);
                one(c, out);
            }
            break;
        }
    }

    // Some programs do not double an apostrophe: 'Bob's part'
    void go_on(std::string& out) {
        state_ = State::text;
        apostrophe(out);
        for (const char blank : gap_) { text(blank, out); }
        gap_.clear();
    }

    // Follows the codes that start with a backslash, because an apostrophe can be part of one.
    void text(char c, std::string& out) {
        if (shifted_) { // the character that \S\ is about
            shifted_ = false;
            out += c;
            return;
        }
        if (directive_.empty() && c != '\\') {
            out += c;
            return;
        }
        directive_ += c;
        const std::size_t size = directive_.size();
        const char kind = size > 1 ? directive_[1] : 0;
        const bool open = size == 1 || (size == 2 && (kind == 'S' || kind == 'N' || kind == 'T' || kind == 'X' || kind == 'P')) ||
                          (size == 3 && ((kind == 'P' && c != '\\') || (kind == 'X' && (c == '0' || c == '2' || c == '4'))));
        if (open) { return; }
        shifted_ = size == 3 && kind == 'S' && c == '\\';
        const bool complete = c == '\\' && (size == 2 || size == 4 || (size == 3 && kind != 'P'));
        if (complete || c != '\\') {
            out += directive_;
            directive_.clear();
        } else { // no code after all, but the last backslash may start one
            directive_.pop_back();
            out += directive_;
            directive_ = c;
        }
    }

    void apostrophe(std::string& out) {
        if (shifted_) { // \S\' is the character 0x27 + 0x80; OCCT sets that bit itself, so it may be set already
            shifted_ = false;
            out += "\xC2\xA7";
            return;
        }
        if (!directive_.empty()) { // a lone backslash: double it, or it would take the next one
            out += '\\';
            out += directive_;
            directive_.clear();
        }
        out += "\\X\\27";
    }

    State state_ = State::plain;
    std::string gap_;       // blanks after the apostrophe
    bool after_text_ = false; // the comment, if it is one, follows an apostrophe
    std::string directive_; // the start of what may be a code, not written yet
    bool shifted_ = false;
};

// OCCT's parser has no progress or cancel, but it reads a stream: end the stream to stop it.
class StepBuffer : public std::streambuf {
public:
    StepBuffer(const std::string& path, Stop& stop, std::function<void(double)> report)
        : stop_(stop), report_(std::move(report)), block_(1 << 18) {
        const auto file = std::filesystem::u8path(path);
        std::error_code ignored;
        size_ = static_cast<double>(std::filesystem::file_size(file, ignored));
        file_.open(file, std::ios::in | std::ios::binary);
    }
    bool is_open() const { return file_.is_open(); }
    // False inside a text or comment, which is damage at the end of the file.
    bool between_texts() const { return cleaner_.outside(); }
protected:
    int_type underflow() override {
        stop_.alive();
        if (stop_.stopped()) { return traits_type::eof(); }
        do {
            const auto count = file_.sgetn(block_.data(), static_cast<std::streamsize>(block_.size()));
            if (count <= 0) { return traits_type::eof(); }
            read_ += static_cast<double>(count);
            report_(std::min(1.0, read_ / std::max(1.0, size_)));
            const char* const end = block_.data() + count;
            // Some programs start with a UTF-8 byte order mark, which OCCT takes for damage.
            const bool mark = read_ == static_cast<double>(count) && count >= 3 && std::equal(end - count, end - count + 3, "\xEF\xBB\xBF");
            clean_.clear();
            cleaner_.add(end - count + (mark ? 3 : 0), end, clean_);
        } while (clean_.empty()); // nothing but a comment
        setg(&clean_[0], &clean_[0], &clean_[0] + clean_.size());
        return traits_type::to_int_type(clean_[0]);
    }
private:
    Cleaner cleaner_;
    std::string clean_;
    Stop& stop_;
    std::function<void(double)> report_;
    std::filebuf file_;
    std::vector<char> block_;
    double size_ = 0, read_ = 0;
};

// Cheap checks before OCCT sees the file.
std::string precheck(const std::string& path, const Options& options) {
    std::ifstream input(std::filesystem::u8path(path), std::ios::binary | std::ios::ate);
    if (!input) { throw Error(STL2STP_ERROR_IO, "Cannot open the file"); }
    const auto size = static_cast<std::uint64_t>(input.tellg());
    if (size == 0) { throw Error(STL2STP_ERROR_EMPTY, "The file is empty"); }
    if (options.max_file_bytes && size > options.max_file_bytes) {
        throw Error(STL2STP_ERROR_TOO_LARGE, "The file is " + std::to_string(size / 1000000) + " MB; the limit is " +
                                           std::to_string(options.max_file_bytes / 1000000) + " MB");
    }
    std::string head(std::min<std::uint64_t>(size, 65536), '\0');
    input.seekg(0);
    input.read(&head[0], static_cast<std::streamsize>(head.size()));
    if (head.substr(0, 2) == "PK") { throw Error(STL2STP_ERROR_FORMAT, "Compressed STEP (.stpZ/zip) is not supported yet"); }
    if (head.find("ISO-10303-21") == std::string::npos) { throw Error(STL2STP_ERROR_FORMAT, "This is not a STEP file"); }
    std::string tail(std::min<std::uint64_t>(size, 4096), '\0');
    input.seekg(static_cast<std::streamoff>(size - tail.size()));
    input.read(&tail[0], static_cast<std::streamsize>(tail.size()));
    if (!input) { throw Error(STL2STP_ERROR_IO, "Cannot read the file"); }
    if (tail.find("END-ISO-10303-21") == std::string::npos) {
        throw Error(STL2STP_ERROR_TRUNCATED, "The file is incomplete: its end marker is missing");
    }
    const auto schema = head.find("FILE_SCHEMA");
    if (schema == std::string::npos) { return ""; }
    const auto first = head.find('\'', schema);
    const auto last = first == std::string::npos ? first : head.find('\'', first + 1);
    std::string name = last == std::string::npos ? "" : head.substr(first + 1, last - first - 1);
    for (char& c : name) { // STEP allows nothing else here, and the interface promises UTF-8
        if (c < ' ' || c > '~') { c = '?'; }
    }
    return name;
}

// OCCT's parser guesses its way through broken statements and can crash on what it guessed.
// Real files, however large, have well-formed statements: #1=NAME(...); with balanced brackets.
// It reads what OCCT will read (see Cleaner), so that no damage can hide in a text or comment.
void check_syntax(const std::string& path, Stop& stop, std::function<void(double)> report) {
    constexpr int max_depth = 100; // OCCT calls itself for each level; real files have less than ten
    StepBuffer buffer(path, stop, std::move(report));
    std::istream input(&buffer);
    std::vector<char> block(1 << 18);
    int depth = 0;
    bool text = false, data = false, equals = false;
    char last = 0;      // previous character that is not a space
    std::string word;   // the start of the statement, for messages
    unsigned tail = 0;  // the last four characters without a space between them, capital letters
    std::size_t end_step = 0; // how much of ENDSTEP has been read
    const auto damaged = [&] {
        throw Error(STL2STP_ERROR_FORMAT, "The STEP data is damaged near " + (word.empty() ? "the start" : word));
    };
    // One character outside texts.
    const auto take = [&](char c) {
        if (static_cast<unsigned char>(c) <= ' ') {
            if (data && last == '#') { damaged(); }
            tail = 0;
            end_step = 0;
            return;
        }
        const char previous = last;
        last = c;
        const char capital = c >= 'a' && c <= 'z' ? static_cast<char>(c - 'a' + 'A') : c;
        // OCCT skips the rest of the line after this word, and no file needs it.
        constexpr char forbidden[] = "ENDSTEP";
        end_step = capital == forbidden[end_step] ? end_step + 1 : (capital == 'E' ? 1 : 0);
        if (end_step == sizeof(forbidden) - 1) { damaged(); }
        if (data && previous == '#' && !(c >= '0' && c <= '9')) { damaged(); }
        if (c == '(') {
            if (previous == ')' || ++depth > max_depth) { damaged(); }
        } else if (c == ')') {
            if (--depth < 0) { damaged(); }
        } else if (c == '=' && data) {
            if (depth != 0 || equals) { damaged(); }
            equals = true;
        } else if (c == ';') {
            if (depth != 0) { damaged(); }
            data = data || tail == (unsigned('D') << 24 | unsigned('A') << 16 | unsigned('T') << 8 | unsigned('A'));
            equals = false;
            word.clear();
        } else if ((equals || !data) && depth == 0 && previous == ')') { damaged(); // something after the last bracket
        } else if (!equals && word.size() < 24) { word += c; }
        tail = tail << 8 | static_cast<unsigned char>(capital);
    };
    while (input.read(block.data(), static_cast<std::streamsize>(block.size())), input.gcount() > 0) {
        const char* const end = block.data() + input.gcount();
        for (const char* p = block.data(); p != end; ++p) {
            if (*p == '\'') {
                if (!text) { take(*p); }
                text = !text;
            } else if (!text) { take(*p); }
        }
    }
    stop.check();
    if (!buffer.between_texts()) { throw Error(STL2STP_ERROR_FORMAT, "The STEP data is damaged: a text or comment has no end"); }
    if (!data) { throw Error(STL2STP_ERROR_FORMAT, "The file has no STEP data"); }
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

// One piece of a part. Pieces that share faces, edges or vertices belong to one task.
struct Piece {
    std::size_t part = 0;
    TopoDS_Shape shape;
    double deflection = 0;
    int weight = 0;
    std::uint64_t faces = 0, failed_faces = 0;
    Mesh mesh;
    std::vector<Color> colors; // one per triangle; alpha 0 = use the instance colour
};

// More would keep OCCT busy for minutes without a chance to cancel.
constexpr std::size_t max_uses = 200000;
Error too_many_uses() {
    return Error(STL2STP_ERROR_TOO_LARGE, "The assembly has more than " + std::to_string(max_uses) + " parts");
}

class Loader {
public:
    Loader(const Options& options, Scene& scene, Clock::time_point start)
        : options_(options), scene_(scene), stop_(*scene.stop), start_(start) {}

    // Takes everything it needs out of the document.
    // `lost`: parts of which OCCT converted no face although they have some; null = one that has no shape at all.
    void read(const occ::handle<TDocStd_Document>& document, std::unordered_set<const TopoDS_TShape*> lost) {
        lost_ = std::move(lost);
        NCollection_Sequence<TDF_Label> roots;
        XCAFDoc_DocumentTool::ShapeTool(document->Main())->GetFreeShapes(roots);
        for (int i = 1; i <= roots.Length(); ++i) { visit(roots.Value(i), TopLoc_Location(), -1, Color{}, false, 0); }
        if (!drawable_) {
            throw Error(STL2STP_ERROR_EMPTY, scene_.info.external_files_missing ? "The parts are in other files, which are not opened"
                                                                                : "The file has no surfaces to display");
        }
    }

    void mesh() {
        Bnd_Box box;
        for (const auto& part : parts_) { boxes_.push_back(rough_box(part)); }
        for (std::size_t i = 0; i < nodes_.size(); ++i) {
            if (nodes_[i].mesh >= 0) {
                box.Add(boxes_[static_cast<std::size_t>(nodes_[i].mesh)].Transformed(locations_[i].Transformation()));
            }
        }
        const double diagonal = box.IsVoid() ? 0 : std::sqrt(box.SquareExtent());
        if (!std::isfinite(diagonal) || diagonal <= 0 || diagonal > 1e9) {
            throw Error(STL2STP_ERROR_OCCT, "The model has no usable size");
        }
        split(diagonal * options_.linear_deflection);
        publish(box);
        process();
        finish();
    }

private:
    void visit(const TDF_Label& label, const TopLoc_Location& parent_location, int parent, Color color, bool has_color,
               int depth) {
        if (depth > 200) { throw Error(STL2STP_ERROR_FORMAT, "The assembly is nested too deeply"); }
        if (nodes_.size() >= max_uses) { throw too_many_uses(); }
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
            const int index = static_cast<int>(nodes_.size());
            nodes_.push_back(node);
            locations_.push_back(location);
            NCollection_Sequence<TDF_Label> children;
            XCAFDoc_ShapeTool::GetComponents(definition, children);
            for (int i = 1; i <= children.Length(); ++i) {
                visit(children.Value(i), location, index, color, has_color, depth + 1);
            }
            return;
        }
        const TopoDS_Shape shape = XCAFDoc_ShapeTool::GetShape(definition);
        if (shape.IsNull() || !TopExp_Explorer(shape, TopAbs_FACE).More()) {
            if (!lost_.count(shape.IsNull() ? nullptr : shape.TShape().get())) { // curves, points or annotation only
                if (!shape.IsNull()) { ++parts_without_surfaces_; }
                return;
            }
        } else { drawable_ = true; }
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
        nodes_.push_back(node);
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
        group();
    }

    // Repair and meshing write into faces, edges and vertices, and even different parts can use the same
    // ones. Pieces that share any of them become one task, which one thread works through.
    void group() {
        std::vector<std::size_t> leader(pieces_.size());
        std::iota(leader.begin(), leader.end(), std::size_t{0});
        const auto find = [&](std::size_t i) {
            while (leader[i] != i) { i = leader[i] = leader[leader[i]]; }
            return i;
        };
        std::unordered_map<const TopoDS_TShape*, std::size_t> owner;
        for (std::size_t i = 0; i < pieces_.size(); ++i) {
            if (i % 64 == 0) { stop_.check(); }
            for (const auto type : {TopAbs_FACE, TopAbs_EDGE, TopAbs_VERTEX}) {
                for (TopExp_Explorer it(pieces_[i].shape, type); it.More(); it.Next()) {
                    const auto added = owner.emplace(it.Current().TShape().get(), i);
                    if (added.second || added.first->second == i) { continue; }
                    const std::size_t a = find(added.first->second), b = find(i);
                    leader[std::max(a, b)] = std::min(a, b); // keeps the heaviest first
                    added.first->second = i;
                }
            }
        }
        std::vector<std::size_t> task(pieces_.size());
        for (std::size_t i = 0; i < pieces_.size(); ++i) {
            const std::size_t first = find(i);
            if (first == i) {
                task[i] = tasks_.size();
                tasks_.emplace_back();
            }
            tasks_[task[first]].push_back(i);
        }
    }

    // From here on other threads can read the nodes.
    void publish(const Bnd_Box& box) {
        by_part_.resize(parts_.size());
        uses_.resize(parts_.size());
        waiting_ = std::vector<std::atomic<std::size_t>>(parts_.size());
        for (std::size_t i = 0; i < pieces_.size(); ++i) {
            by_part_[pieces_[i].part].push_back(i);
            ++waiting_[pieces_[i].part];
            weight_ += static_cast<std::uint64_t>(pieces_[i].weight);
            if (!curved_ && !all_flat(pieces_[i].shape)) { curved_ = true; }
        }
        for (const auto& node : nodes_) {
            if (node.mesh >= 0) { ++uses_[static_cast<std::size_t>(node.mesh)]; }
        }
        const std::lock_guard<std::mutex> lock(scene_.mutex);
        scene_.nodes = std::move(nodes_);
        scene_.meshes.resize(parts_.size());
        scene_.states.assign(parts_.size(), STL2STP_SCENE_PENDING);
        scene_.mesh_faces.resize(parts_.size());
        scene_.mesh_missing.resize(parts_.size());
        auto& info = scene_.info;
        info.stage = STL2STP_SCENE_MESHING;
        info.nodes = static_cast<std::uint32_t>(scene_.nodes.size());
        info.meshes = static_cast<std::uint32_t>(parts_.size());
        for (const auto count : uses_) { info.parts += count; }
        info.parts_without_surfaces = parts_without_surfaces_;
        info.has_curved_faces = curved_ ? 1 : 0;
        info.has_bounds = 1;
        const gp_Pnt low = box.CornerMin(), high = box.CornerMax();
        for (int axis = 0; axis < 3; ++axis) {
            info.minimum[axis] = low.Coord(axis + 1);
            info.maximum[axis] = high.Coord(axis + 1);
        }
    }

    // False = stop.
    bool process_one(Piece& piece, const occ::handle<Guard>& guard) {
        try {
            process(piece, guard);
        } catch (const std::bad_alloc&) {
            throw;
        } catch (const Standard_OutOfMemory&) {
            throw;
        } catch (const std::exception&) { // keep the other pieces, but count this one as missing
            piece.mesh = Mesh();
            piece.colors.clear();
            piece.faces = piece.failed_faces = static_cast<std::uint64_t>(piece.weight);
        }
        piece.shape.Nullify();
        if (stop_.stopped()) { return false; }
        triangles_ += piece.mesh.indices.size() / 3;
        if (options_.max_triangles && triangles_ > options_.max_triangles) {
            stop_.set(STL2STP_ERROR_TOO_LARGE);
            return false;
        }
        if (--waiting_[piece.part] == 0) { complete(piece.part); }
        done(piece);
        return true;
    }

    void process() {
        std::atomic<std::size_t> next{0};
        const auto work = [&] {
            try {
                const occ::handle<Guard> guard = new Guard(stop_);
                for (std::size_t t = next++; t < tasks_.size(); t = next++) {
                    for (const std::size_t i : tasks_[t]) {
                        if (stop_.stopped() || !process_one(pieces_[i], guard)) { return; }
                    }
                }
            } catch (...) { // only memory can run out here
                stop_.set(STL2STP_ERROR_MEMORY);
            }
        };
        const std::size_t count = std::min(static_cast<std::size_t>(options_.threads), tasks_.size());
        {
            std::vector<std::unique_ptr<BigStackThread>> threads; // joined at the end of this block
            for (std::size_t i = 1; i < count; ++i) { threads.emplace_back(new BigStackThread(work)); }
            work();
        }
        stop_.check();
    }

    void done(const Piece& piece) {
        const std::lock_guard<std::mutex> lock(scene_.mutex);
        weight_done_ += static_cast<std::uint64_t>(piece.weight);
        scene_.info.progress = 0.4 + 0.6 * static_cast<double>(weight_done_) / static_cast<double>(std::max<std::uint64_t>(1, weight_));
        if (++pieces_done_ == (pieces_.size() * 9 + 9) / 10) { scene_.info.seconds_most = since(start_); }
    }

    // All pieces of a part are there: join them and hand the part out.
    void complete(std::size_t part) {
        Mesh mesh;
        std::uint64_t faces = 0, missing = 0;
        std::map<Color, std::vector<std::uint32_t>> by_color;
        const auto append = [](auto& to, const auto& from) { to.insert(to.end(), from.begin(), from.end()); };
        for (const auto index : by_part_[part]) {
            Piece& piece = pieces_[index];
            faces += piece.faces;
            missing += piece.failed_faces;
            const auto base = static_cast<std::uint32_t>(mesh.positions.size() / 3);
            for (std::size_t i = 0; i < piece.colors.size(); ++i) {
                auto& indices = by_color[piece.colors[i]];
                for (std::size_t k = i * 3; k < i * 3 + 3; ++k) { indices.push_back(base + piece.mesh.indices[k]); }
            }
            append(mesh.positions, piece.mesh.positions);
            append(mesh.normals, piece.mesh.normals);
            append(mesh.edges, piece.mesh.edges);
            piece.mesh = Mesh();
            piece.colors = std::vector<Color>();
        }
        for (const auto& [color, indices] : by_color) {
            stl2stp_scene_range range{};
            std::copy(color.begin(), color.end(), range.color);
            range.use_node_color = color[3] == 0;
            range.first_index = static_cast<std::uint32_t>(mesh.indices.size());
            range.index_count = static_cast<std::uint32_t>(indices.size());
            mesh.ranges.push_back(range);
            append(mesh.indices, indices);
        }
        const std::uint64_t triangles = mesh.indices.size() / 3;
        const std::lock_guard<std::mutex> lock(scene_.mutex);
        auto& info = scene_.info;
        info.triangles += triangles;
        info.triangles_displayed += triangles * uses_[part];
        info.faces_missing += missing;
        (triangles ? info.parts_ready : info.parts_failed) += uses_[part];
        scene_.meshes[part] = std::move(mesh);
        scene_.mesh_faces[part] = faces;
        scene_.mesh_missing[part] = missing;
        scene_.states[part] = triangles ? STL2STP_SCENE_READY : STL2STP_SCENE_FAILED;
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

    // The first two triangles at an edge, and whether each runs along it.
    struct EdgeUse {
        std::uint32_t triangle[2] = {0, 0};
        std::uint32_t count = 0;
        bool forward[2] = {false, false};
    };

    // STEP files converted from meshes store every triangle as a CAD face: take the corners, skip the mesher.
    bool take_triangles(Piece& piece) const {
        Mesh mesh;
        std::vector<Color> triangle_colors;
        std::uint64_t faces = 0;
        std::unordered_map<const TopoDS_TShape*, EdgeUse> uses;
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
                EdgeUse& use = uses[edge.TShape().get()];
                if (use.count < 2) {
                    use.triangle[use.count] = static_cast<std::uint32_t>(faces);
                    use.forward[use.count] = edge.Orientation() != TopAbs_REVERSED;
                }
                if (++use.count == 1) {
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
            triangle_colors.push_back(color == colors.end() ? Color{0, 0, 0, 0} : color->second);
            ++faces;
        }
        turn_outwards(mesh, uses, piece.shape.ShapeType() == TopAbs_SOLID);
        piece.mesh = std::move(mesh);
        piece.colors = std::move(triangle_colors);
        piece.faces = faces;
        return true;
    }

    // Neighbours must run along their common edge in opposite directions. A file can have single faces the
    // wrong way round, or a whole solid; the shape repair that is skipped here would turn them.
    static void turn_outwards(Mesh& mesh, const std::unordered_map<const TopoDS_TShape*, EdgeUse>& uses, bool solid) {
        const std::size_t count = mesh.indices.size() / 3;
        std::vector<bool> turned(count, false);
        bool closed = solid, wrong = false;
        for (const auto& entry : uses) {
            const EdgeUse& use = entry.second;
            closed = closed && use.count == 2;
            wrong = wrong || (use.count == 2 && use.forward[0] == use.forward[1] && use.triangle[0] != use.triangle[1]);
        }
        if (wrong) {
            std::vector<std::vector<std::pair<std::uint32_t, bool>>> neighbours(count); // true = one of the two is wrong
            for (const auto& entry : uses) {
                const EdgeUse& use = entry.second;
                if (use.count != 2 || use.triangle[0] == use.triangle[1]) { continue; }
                const bool against = use.forward[0] == use.forward[1];
                neighbours[use.triangle[0]].emplace_back(use.triangle[1], against);
                neighbours[use.triangle[1]].emplace_back(use.triangle[0], against);
            }
            std::vector<bool> seen(count, false);
            for (std::size_t start = 0; start < count; ++start) {
                if (seen[start]) { continue; }
                std::vector<std::uint32_t> group{static_cast<std::uint32_t>(start)};
                seen[start] = true;
                std::size_t against = 0;
                for (std::size_t i = 0; i < group.size(); ++i) {
                    const std::uint32_t from = group[i];
                    against += turned[from];
                    for (const auto& next : neighbours[from]) {
                        if (seen[next.first]) { continue; }
                        seen[next.first] = true;
                        turned[next.first] = turned[from] != next.second;
                        group.push_back(next.first);
                    }
                }
                if (against * 2 > group.size()) { // the majority is right
                    for (const auto i : group) { turned[i] = !turned[i]; }
                }
            }
        }
        if (closed) {
            double volume = 0;
            const auto& p = mesh.positions;
            for (std::size_t i = 0; i < count; ++i) {
                const float* t = &p[i * 9];
                const gp_Vec a(t[0] - p[0], t[1] - p[1], t[2] - p[2]), b(t[3] - p[0], t[4] - p[1], t[5] - p[2]),
                    c(t[6] - p[0], t[7] - p[1], t[8] - p[2]);
                volume += (turned[i] ? -1 : 1) * a.Dot(b.Crossed(c));
            }
            if (volume < 0) { turned.flip(); }
        }
        for (std::size_t i = 0; i < count; ++i) {
            if (!turned[i]) { continue; }
            std::swap(mesh.indices[i * 3 + 1], mesh.indices[i * 3 + 2]);
            for (std::size_t k = i * 9; k < i * 9 + 9; ++k) { mesh.normals[k] = -mesh.normals[k]; }
        }
    }

    void process(Piece& piece, const occ::handle<Guard>& guard) {
        if (all_flat(piece.shape)) {
            if (!take_triangles(piece)) { process(piece, guard, false); }
            if (piece.failed_faces == 0 || stop_.stopped()) { return; }
            piece.mesh = Mesh();
            piece.colors.clear();
            piece.faces = piece.failed_faces = 0;
        }
        process(piece, guard, true);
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
            if (stop_.stopped()) { return; }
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
        parameters.Angle = options_.angular_deflection;
        parameters.InParallel = false;
        parameters.AllowQualityDecrease = true;
        BRepMesh_IncrementalMesh mesher(shape, parameters, guard->Start());
        if (stop_.stopped()) { return; }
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
        // Triangles can come straight from the file, and even ComputeNormals trusts their numbers.
        for (int i = 1; i <= source->NbTriangles(); ++i) {
            int a = 0, b = 0, c = 0;
            source->Triangle(i).Get(a, b, c);
            if (a == 0 && b == 0 && c == 0) { // OCCT leaves these behind when a fan has a corner twice
                source->SetTriangle(i, Poly_Triangle(1, 1, 1));
            } else if (std::min({a, b, c}) < 1 || std::max({a, b, c}) > source->NbNodes()) {
                ++piece.failed_faces;
                return;
            }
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
            if (a == b && b == c) { continue; }
            if (reversed) { std::swap(b, c); }
            for (const int node : {a, b, c}) { mesh.indices.push_back(base + static_cast<std::uint32_t>(node - 1)); }
            piece.colors.push_back(color);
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

    // The size of what is really displayed.
    void finish() {
        Bounds bounds;
        for (std::size_t i = 0; i < scene_.nodes.size(); ++i) {
            if (scene_.nodes[i].mesh < 0) { continue; }
            const gp_Trsf transform = locations_[i].Transformation();
            const auto& positions = scene_.meshes[static_cast<std::size_t>(scene_.nodes[i].mesh)].positions;
            for (std::size_t k = 0; k + 2 < positions.size(); k += 3) {
                extend(bounds, gp_Pnt(positions[k], positions[k + 1], positions[k + 2]).Transformed(transform));
            }
        }
        if (!bounds.valid()) { throw Error(STL2STP_ERROR_EMPTY, "No surface of this file could be displayed"); }
        const std::lock_guard<std::mutex> lock(scene_.mutex);
        std::copy(bounds.minimum.begin(), bounds.minimum.end(), scene_.info.minimum);
        std::copy(bounds.maximum.begin(), bounds.maximum.end(), scene_.info.maximum);
    }

    const Options& options_;
    Scene& scene_;
    Stop& stop_;
    Clock::time_point start_;
    std::vector<Node> nodes_;
    std::vector<TopoDS_Shape> parts_;
    std::vector<ShapeColors> colors_;
    std::vector<Bnd_Box> boxes_;
    std::vector<TopLoc_Location> locations_; // one per node
    std::unordered_map<TopoDS_Shape, int, TopTools_ShapeMapHasher, TopTools_ShapeMapHasher> known_;
    std::unordered_set<const TopoDS_TShape*> lost_;
    std::uint32_t parts_without_surfaces_ = 0;
    bool drawable_ = false; // at least one part has a face
    std::vector<Piece> pieces_;
    std::vector<std::vector<std::size_t>> tasks_; // pieces for one thread each
    std::vector<std::vector<std::size_t>> by_part_;
    std::vector<std::uint32_t> uses_;
    std::vector<std::atomic<std::size_t>> waiting_; // pieces of each part that are not ready
    std::atomic<std::uint64_t> triangles_{0};
    std::uint64_t weight_ = 0, weight_done_ = 0;
    std::size_t pieces_done_ = 0;
    bool curved_ = false;
};

// Must run between reading and any other use of the model, even asking for its units.
void remove_damage(STEPCAFControl_Reader& reader, Scene& scene) {
    const occ::handle<Interface_InterfaceModel> model = reader.ChangeReader().Model();
    if (model.IsNull()) { throw Error(STL2STP_ERROR_FORMAT, "The STEP data is damaged and cannot be read"); }
    const CheckResult result = check_model(model);
    if (!result.structure.empty()) { throw Error(STL2STP_ERROR_FORMAT, "The STEP data is damaged at " + result.structure); }
    if (result.assembly_uses > static_cast<double>(max_uses)) { throw too_many_uses(); }
    if (result.assembly_depth > 200) { throw Error(STL2STP_ERROR_FORMAT, "The assembly is nested too deeply"); }
    if (result.colors_damaged) { reader.SetColorMode(false); }
    const std::lock_guard<std::mutex> lock(scene.mutex);
    scene.info.colors_missing = result.colors_damaged || result.styles_dropped ? 1 : 0;
    scene.info.has_annotations = result.annotations ? 1 : 0;
    scene.info.faces = result.faces;
    scene.info.faces_missing = result.dropped_faces;
    scene.info.external_files_missing = result.external_files;
}

// Counts the faces that OCCT could not convert: it says nothing when it leaves one out. Returns the
// parts that lost all their faces, see Loader::read.
std::unordered_set<const TopoDS_TShape*> find_lost(STEPCAFControl_Reader& reader, Scene& scene) {
    const auto process = reader.ChangeReader().WS()->TransferReader()->TransientProcess();
    std::unordered_set<const TopoDS_TShape*> parts;
    std::uint64_t missing = 0;
    for (const auto& part : expected_faces(reader.ChangeReader().Model())) {
        std::size_t found = 0;
        for (const auto& face : part.faces) { found += !TransferBRep::ShapeResult(process, face).IsNull(); }
        missing += part.faces.size() - found;
        if (found || part.product.IsNull()) { continue; }
        const TopoDS_Shape shape = TransferBRep::ShapeResult(process, part.product);
        parts.insert(shape.IsNull() ? nullptr : shape.TShape().get());
    }
    const std::lock_guard<std::mutex> lock(scene.mutex);
    scene.info.faces_missing += missing;
    return parts;
}

// Knows whether the load that is using OCCT was told to stop, and since when.
class ExchangeHolder {
public:
    explicit ExchangeHolder(const Scene& scene) : scene_(&scene) { holder() = &scene; }
    ~ExchangeHolder() { release(); }
    ExchangeHolder(const ExchangeHolder&) = delete;
    ExchangeHolder& operator=(const ExchangeHolder&) = delete;
    // The second time, the mark may already belong to the next load.
    void release() const {
        const Scene* mine = scene_;
        if (holder().compare_exchange_strong(mine, nullptr)) { since() = 0; }
    }
    static void cancelled(const Scene& scene) {
        if (holder() != &scene) { return; }
        std::int64_t none = 0;
        if (since().compare_exchange_strong(none, now()) && holder() != &scene) { since() = 0; } // let go meanwhile
    }
    static bool stuck() {
        const std::int64_t start = since();
        return start != 0 && now() - start > 20000;
    }
private:
    const Scene* scene_;
    static std::int64_t now() {
        return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now().time_since_epoch()).count() + 1;
    }
    static std::atomic<const Scene*>& holder() {
        static std::atomic<const Scene*> value{nullptr};
        return value;
    }
    static std::atomic<std::int64_t>& since() {
        static std::atomic<std::int64_t> value{0};
        return value;
    }
};

void silence_occt() {
    auto& printers = Message::DefaultMessenger()->ChangePrinters();
    if (!printers.IsEmpty()) { printers.Clear(); }
}

// Runs on a thread with a big stack. Throws on failure.
void load_scene(Scene& scene, const std::string& path, const Options& options) {
    const auto start = Clock::now();
    auto stage_start = start;
    Stop& stop = *scene.stop;
    // Finishes a stage: notes its duration and starts the next one.
    const auto next = [&](stl2stp_scene_stage stage, double stl2stp_scene_info::*seconds) {
        stop.check();
        const std::lock_guard<std::mutex> lock(scene.mutex);
        if (seconds) { scene.info.*seconds = since(stage_start); }
        if (stage != STL2STP_SCENE_MESHING) { scene.info.stage = stage; } // Loader::publish does that
        stage_start = Clock::now();
    };
    const auto progress = [&](double from, double to) {
        return [&scene, from, to](double fraction) {
            const std::lock_guard<std::mutex> lock(scene.mutex);
            scene.info.progress = std::max(scene.info.progress, from + (to - from) * std::min(1.0, fraction));
        };
    };

    next(STL2STP_SCENE_CHECKING, nullptr);
    scene.schema = precheck(path, options);
    check_syntax(path, stop, progress(0, 0.05));

    std::unique_lock<std::timed_mutex> exchange(stl2stp::exchange_mutex, std::defer_lock);
    while (!exchange.try_lock_for(std::chrono::milliseconds(50))) {
        stop.alive();
        stop.check();
        stl2stp::check_exchange_stuck();
    }
    const ExchangeHolder holder(scene);
    silence_occt();
    Loader loader(options, scene, start);
    {
        occ::handle<TDocStd_Document> document = new TDocStd_Document("BinXCAF");
        XCAFDoc_DocumentTool::Set(document->Main());
        STEPCAFControl_Reader reader;
        reader.SetColorMode(true);
        reader.SetNameMode(true);
        reader.SetLayerMode(false);
        reader.SetPropsMode(false);
        reader.SetGDTMode(false);
        reader.SetMatMode(false);
        reader.SetViewMode(false);
        next(STL2STP_SCENE_READING, &stl2stp_scene_info::seconds_check);
        StepBuffer buffer(path, stop, progress(0.05, 0.3));
        if (!buffer.is_open()) { throw Error(STL2STP_ERROR_IO, "Cannot open the file"); }
        std::istream input(&buffer);
        const auto status = reader.ReadStream(path.c_str(), input);
        stop.check();
        if (status != IFSelect_RetDone) { throw Error(STL2STP_ERROR_FORMAT, "The STEP data is damaged and cannot be read"); }
        remove_damage(reader, scene);
        NCollection_Sequence<TCollection_AsciiString> lengths, angles, solid_angles;
        reader.ChangeReader().FileUnits(lengths, angles, solid_angles);
        for (int i = 1; i <= lengths.Length(); ++i) {
            std::string unit = lengths.Value(i).ToCString();
            for (char& c : unit) { c = c >= 'A' && c <= 'Z' ? static_cast<char>(c - 'A' + 'a') : c; }
            if (("+" + scene.length_unit + "+").find("+" + unit + "+") == std::string::npos) {
                scene.length_unit += (scene.length_unit.empty() ? "" : "+") + unit;
            }
        }
        // OCCT repairs every shape on one thread here, most of the total time. Skip it and repair
        // the parts in parallel later. Only works after reading: OCCT silently drops it before.
        reader.SetShapeProcessFlags(ShapeProcess::OperationsFlags());
        next(STL2STP_SCENE_CONVERTING, &stl2stp_scene_info::seconds_read);
        const occ::handle<Guard> guard = new Guard(stop, progress(0.3, 0.4));
        const bool transferred = reader.Transfer(document, guard->Start());
        stop.check();
        if (!transferred) { throw Error(STL2STP_ERROR_EMPTY, "The file has no shape that can be displayed"); }
        loader.read(document, find_lost(reader, scene));
    }
    holder.release();
    exchange.unlock();
    next(STL2STP_SCENE_MESHING, &stl2stp_scene_info::seconds_convert);
    loader.mesh();
    next(STL2STP_SCENE_MESHING, &stl2stp_scene_info::seconds_mesh);
}

} // namespace
} // namespace step_scene

void stl2stp::check_exchange_stuck() {
    if (step_scene::ExchangeHolder::stuck()) {
        throw Error(STL2STP_ERROR_BUSY, "A cancelled STEP file is still being read and cannot be stopped");
    }
}

namespace step_scene {

stl2stp_status Scene::load(const std::string& path, const Options& options) noexcept {
    stl2stp_status status = STL2STP_OK;
    std::string message;
    const auto attempt = [&](const auto& work) {
        try {
            try {
                work();
            } catch (const Error& failure) {
                status = failure.status;
                message = failure.what();
            } catch (const std::bad_alloc&) {
                status = STL2STP_ERROR_MEMORY;
                message = "Not enough memory for this model";
            } catch (const Standard_OutOfMemory&) {
                status = STL2STP_ERROR_MEMORY;
                message = "Not enough memory for this model";
            } catch (const std::exception& failure) { // includes OCCT's Standard_Failure
                status = STL2STP_ERROR_OCCT;
                message = std::string("The geometry cannot be processed: ") + failure.what();
            }
        } catch (...) { status = STL2STP_ERROR_MEMORY; } // no memory for the message
    };
    std::uint64_t peak = resident_bytes();
    attempt([&] {
        Options used_options = options;
        used_options.threads = std::clamp(options.threads, 1, 16);
        const std::uint64_t limit = memory_limit(options);
        std::mutex done_mutex;
        std::condition_variable done_signal;
        bool finished = false;
        BigStackThread thread([&] {
            attempt([&] { load_scene(*this, path, used_options); });
            const std::lock_guard<std::mutex> lock(done_mutex);
            finished = true;
            done_signal.notify_one();
        });
        if (!thread.started()) { throw std::bad_alloc(); }
        std::unique_lock<std::mutex> lock(done_mutex);
        while (!done_signal.wait_for(lock, std::chrono::milliseconds(50), [&] { return finished; })) {
            const std::uint64_t now = resident_bytes();
            peak = std::max(peak, now);
            if (limit && now > limit) { stop->set(STL2STP_ERROR_MEMORY); }
            if (stop->stopped()) { ExchangeHolder::cancelled(*this); }
        }
        lock.unlock();
        thread.join();
    });
    const std::lock_guard<std::mutex> lock(mutex);
    if (status == STL2STP_OK) {
        info.progress = 1;
        const auto add = [&](std::uint64_t count, const char* what) {
            if (count) { message += (message.empty() ? "Not displayed: " : ", ") + std::to_string(count) + what; }
        };
        try {
            add(info.faces_missing, " faces");
            add(info.parts_failed, " parts");
            add(info.external_files_missing, " external files");
            if (info.colors_missing) { message += message.empty() ? "Not displayed: some colours" : ", some colours"; }
        } catch (...) {}
        if (!message.empty()) { status = STL2STP_WARNING_PARTIAL; }
    }
    peak = std::max(peak, resident_bytes());
    info.peak_memory_bytes = peak;
    for (auto& state : states) { // nobody will finish these
        if (state == STL2STP_SCENE_PENDING) { state = STL2STP_SCENE_FAILED; }
    }
    error = std::move(message);
    info.stage = STL2STP_SCENE_FINISHED;
    return status;
}

} // namespace step_scene

extern "C" {

stl2stp_scene_options stl2stp_default_scene_options(void) {
    const unsigned processors = std::thread::hardware_concurrency();
    return {5e-4, 0.35, 0, 0, 0, static_cast<int32_t>(std::clamp(processors, 1u, 4u))};
}

stl2stp_scene* stl2stp_scene_create(void) {
    try {
        return new stl2stp_scene{std::make_shared<step_scene::Scene>()};
    } catch (...) { return nullptr; }
}

stl2stp_status stl2stp_scene_load(stl2stp_scene* scene, const char* path, const stl2stp_scene_options* options) {
    if (!scene || !path || !*path) { return STL2STP_ERROR_ARGUMENT; }
    const auto used = options ? *options : stl2stp_default_scene_options();
    if (!(used.linear_deflection > 0 && used.linear_deflection <= 0.1 && used.angular_deflection >= 0.01 &&
          used.angular_deflection <= 3.2)) {
        return STL2STP_ERROR_ARGUMENT;
    }
    const auto keep = scene->scene; // the caller may destroy its handle while this runs
    {
        const std::lock_guard<std::mutex> lock(keep->mutex);
        if (keep->used) { return STL2STP_ERROR_ARGUMENT; }
        keep->used = true;
    }
    try {
        return keep->load(path, used);
    } catch (...) { return STL2STP_ERROR_MEMORY; } // copying the path
}

void stl2stp_scene_cancel(stl2stp_scene* scene) {
    if (scene) { scene->scene->cancel(); }
}

void stl2stp_scene_destroy(stl2stp_scene* scene) {
    if (scene) { scene->scene->cancel(); }
    delete scene;
}

const char* stl2stp_scene_error(const stl2stp_scene* scene) {
    if (!scene) { return ""; }
    const std::lock_guard<std::mutex> lock(scene->scene->mutex);
    return scene->scene->info.stage == STL2STP_SCENE_FINISHED ? scene->scene->error.c_str() : "";
}

stl2stp_status stl2stp_scene_get_info(const stl2stp_scene* scene, stl2stp_scene_info* info) {
    if (!scene || !info) { return STL2STP_ERROR_ARGUMENT; }
    const auto& source = *scene->scene;
    const std::lock_guard<std::mutex> lock(source.mutex);
    *info = source.info;
    info->activity = source.stop->activity();
    // Before MESHING the loader still changes these strings.
    const bool ready = source.info.stage >= STL2STP_SCENE_MESHING;
    info->length_unit = ready ? source.length_unit.c_str() : "";
    info->schema = ready ? source.schema.c_str() : "";
    return STL2STP_OK;
}

stl2stp_status stl2stp_scene_get_node(const stl2stp_scene* scene, uint32_t index, stl2stp_scene_node* node) {
    if (!scene || !node) { return STL2STP_ERROR_ARGUMENT; }
    const auto& source = *scene->scene;
    const std::lock_guard<std::mutex> lock(source.mutex);
    if (source.info.stage < STL2STP_SCENE_MESHING) { return STL2STP_ERROR_NOT_READY; }
    if (index >= source.nodes.size()) { return STL2STP_ERROR_ARGUMENT; }
    const auto& from = source.nodes[index];
    *node = {};
    node->name = from.name.c_str();
    node->parent = from.parent;
    node->mesh = from.mesh;
    std::copy(from.transform.begin(), from.transform.end(), node->transform);
    std::copy(from.color.begin(), from.color.end(), node->color);
    node->has_color = from.has_color;
    node->state = from.mesh < 0 ? STL2STP_SCENE_READY : source.states[static_cast<std::size_t>(from.mesh)];
    return STL2STP_OK;
}

stl2stp_status stl2stp_scene_get_mesh(const stl2stp_scene* scene, uint32_t index, stl2stp_scene_mesh* mesh) {
    if (!scene || !mesh) { return STL2STP_ERROR_ARGUMENT; }
    const auto& source = *scene->scene;
    const std::lock_guard<std::mutex> lock(source.mutex);
    if (source.info.stage < STL2STP_SCENE_MESHING) { return STL2STP_ERROR_NOT_READY; }
    if (index >= source.meshes.size()) { return STL2STP_ERROR_ARGUMENT; }
    if (source.states[index] == STL2STP_SCENE_PENDING) { return STL2STP_ERROR_NOT_READY; }
    const auto& from = source.meshes[index];
    mesh->positions = from.positions.data();
    mesh->normals = from.normals.data();
    mesh->vertex_count = static_cast<uint32_t>(from.positions.size() / 3);
    mesh->indices = from.indices.data();
    mesh->index_count = static_cast<uint32_t>(from.indices.size());
    mesh->ranges = from.ranges.data();
    mesh->range_count = static_cast<uint32_t>(from.ranges.size());
    mesh->edge_positions = from.edges.data();
    mesh->edge_vertex_count = static_cast<uint32_t>(from.edges.size() / 3);
    mesh->faces = source.mesh_faces[index];
    mesh->faces_missing = source.mesh_missing[index];
    return STL2STP_OK;
}

}
