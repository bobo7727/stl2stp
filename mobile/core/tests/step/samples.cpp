// Writes the STEP files that check_step_viewer.py needs, so none have to be stored.
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepPrimAPI_MakeTorus.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRep_Builder.hxx>
#include <GeomAPI_PointsToBSpline.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Interface_Static.hxx>
#include <NCollection_Array1.hxx>
#include <Quantity_Color.hxx>
#include <STEPCAFControl_Writer.hxx>
#include <STEPControl_Controller.hxx>
#include <TDataStd_Name.hxx>
#include <TDocStd_Document.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Shell.hxx>
#include <XCAFDoc_ColorTool.hxx>
#include <XCAFDoc_DocumentTool.hxx>
#include <XCAFDoc_ShapeTool.hxx>

#include <cmath>
#include <iostream>
#include <stdexcept>
#include <string>
#include <utility>

namespace {

using Handle_Document = occ::handle<TDocStd_Document>;

Handle_Document new_document() {
    Handle_Document document = new TDocStd_Document("BinXCAF");
    XCAFDoc_DocumentTool::Set(document->Main());
    return document;
}

void write(const Handle_Document& document, const std::string& path, const char* schema, const char* unit = "MM") {
    if (!Interface_Static::SetCVal("write.step.schema", schema) || !Interface_Static::SetCVal("write.step.unit", unit)) {
        throw std::runtime_error("cannot configure the writer");
    }
    STEPCAFControl_Writer writer;
    writer.SetColorMode(true);
    writer.SetNameMode(true);
    if (!writer.Transfer(document) || writer.Write(path.c_str()) != IFSelect_RetDone) {
        throw std::runtime_error("cannot write " + path);
    }
}

void write(const TopoDS_Shape& shape, const std::string& path, const char* unit = "MM", const char* schema = "AP214IS") {
    const auto document = new_document();
    XCAFDoc_DocumentTool::ShapeTool(document->Main())->AddShape(shape, false);
    write(document, path, schema, unit);
}

TopLoc_Location at(double x, double y, double z) {
    gp_Trsf move;
    move.SetTranslation(gp_Vec(x, y, z));
    return TopLoc_Location(move);
}

// Plate 100 x 60 x 10 with one hole and a red top; two bolt groups of two bolts, 20 mm high.
Handle_Document assembly() {
    const auto document = new_document();
    const auto shapes = XCAFDoc_DocumentTool::ShapeTool(document->Main());
    const auto colors = XCAFDoc_DocumentTool::ColorTool(document->Main());
    const auto named = [](const TDF_Label& label, const char16_t* name) { TDataStd_Name::Set(label, TCollection_ExtendedString(name)); };

    const TopoDS_Shape plate = BRepAlgoAPI_Cut(BRepPrimAPI_MakeBox(100, 60, 10).Shape(),
        BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(50, 30, -1), gp::DZ()), 8, 12).Shape()).Shape();
    const TDF_Label plate_label = shapes->AddShape(plate, false);
    named(plate_label, u"Plate");
    colors->SetColor(plate_label, Quantity_Color(0, 0, 1, Quantity_TOC_sRGB), XCAFDoc_ColorSurf);
    for (TopExp_Explorer it(plate, TopAbs_FACE); it.More(); it.Next()) {
        bool top = true;
        for (TopExp_Explorer v(it.Current(), TopAbs_VERTEX); v.More(); v.Next()) {
            top = top && std::abs(BRep_Tool::Pnt(TopoDS::Vertex(v.Current())).Z() - 10) < 1e-9;
        }
        if (top) { colors->SetColor(shapes->AddSubShape(plate_label, it.Current()), Quantity_Color(1, 0, 0, Quantity_TOC_sRGB), XCAFDoc_ColorSurf); }
    }
    const TDF_Label bolt = shapes->AddShape(BRepPrimAPI_MakeCylinder(3, 20).Shape(), false);
    named(bolt, u"螺栓 M6");
    colors->SetColor(bolt, Quantity_Color(0, 1, 0, Quantity_TOC_sRGB), XCAFDoc_ColorSurf);
    const TDF_Label group = shapes->NewShape();
    named(group, u"Bolts");
    shapes->AddComponent(group, bolt, at(0, 0, 0));
    shapes->AddComponent(group, bolt, at(0, 40, 0));
    const TDF_Label top = shapes->NewShape();
    named(top, u"Assembly");
    shapes->AddComponent(top, plate_label, at(0, 0, 0));
    shapes->AddComponent(top, group, at(10, 10, 10));
    shapes->AddComponent(top, group, at(90, 10, 10));
    shapes->UpdateAssemblies();
    return document;
}

TopoDS_Shape along_x(double x, double y, double z, double radius, double length) {
    return BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(x, y, z), gp::DX()), radius, length).Shape();
}

// Straight-sided prism along X. The outline goes round the X axis: radius and angle of each corner.
template <class Outline>
TopoDS_Shape prism_x(int corners, double thickness, Outline outline) {
    BRepBuilderAPI_MakePolygon polygon;
    for (int i = 0; i < corners; ++i) {
        const auto [radius, angle] = outline(i);
        polygon.Add(gp_Pnt(0, radius * std::cos(angle), radius * std::sin(angle)));
    }
    polygon.Close();
    return BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(polygon.Wire()).Face(), gp_Vec(thickness, 0, 0)).Shape();
}

TopoDS_Shape gear_wheel() { // 24 teeth, 72 mm across, 10 mm thick
    const double pi = std::acos(-1.0);
    TopoDS_Shape gear = prism_x(24 * 4, 10, [&](int i) {
        const double step = 2 * pi / 24, offset[] = {0, 0.18, 0.5, 0.68};
        return std::pair(i % 4 == 1 || i % 4 == 2 ? 36.0 : 29.0, (i / 4 + offset[i % 4]) * step);
    });
    gear = BRepAlgoAPI_Cut(gear, along_x(-1, 0, 0, 8, 12)).Shape();
    for (int i = 0; i < 6; ++i) {
        gear = BRepAlgoAPI_Cut(gear, along_x(-1, 19 * std::cos(i * pi / 3), 19 * std::sin(i * pi / 3), 5, 12)).Shape();
    }
    return gear;
}

// A small hand winch: 12 parts, 8 of them different. Used by the app's tests and pictures, see data/README.md.
Handle_Document winch() {
    const auto document = new_document();
    const auto shapes = XCAFDoc_DocumentTool::ShapeTool(document->Main());
    const auto colors = XCAFDoc_DocumentTool::ColorTool(document->Main());
    const auto cut = [](const TopoDS_Shape& a, const TopoDS_Shape& b) { return BRepAlgoAPI_Cut(a, b).Shape(); };
    const auto fuse = [](const TopoDS_Shape& a, const TopoDS_Shape& b) { return BRepAlgoAPI_Fuse(a, b).Shape(); };
    const auto part = [&](const TopoDS_Shape& shape, const char* name, int rgb) {
        const TDF_Label label = shapes->AddShape(shape, false);
        TDataStd_Name::Set(label, name);
        colors->SetColor(label, Quantity_Color((rgb >> 16) / 255., (rgb >> 8 & 255) / 255., (rgb & 255) / 255., Quantity_TOC_sRGB),
            XCAFDoc_ColorSurf);
        return label;
    };
    const double pi = std::acos(-1.0);

    TopoDS_Shape base = BRepPrimAPI_MakeBox(160, 100, 10).Shape();
    for (const double x : {12., 148.}) {
        for (const double y : {12., 88.}) { base = cut(base, BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(x, y, -1), gp::DZ()), 4.5, 12).Shape()); }
    }
    TopoDS_Shape side = fuse(BRepPrimAPI_MakeBox(10, 70, 60).Shape(), along_x(0, 35, 60, 24, 10));
    side = cut(side, along_x(-1, 35, 60, 10, 12));
    side = cut(side, along_x(-1, 35, 22, 9, 12));
    TopoDS_Shape drum = fuse(along_x(0, 0, 0, 16, 74), fuse(along_x(0, 0, 0, 26, 5), along_x(69, 0, 0, 26, 5)));
    drum = cut(drum, along_x(-1, 0, 0, 8, 76));
    const TopoDS_Shape gear = gear_wheel();
    TopoDS_Shape arm = fuse(BRepPrimAPI_MakeBox(gp_Pnt(0, -7, 0), 8, 14, 55).Shape(), fuse(along_x(0, 0, 0, 12, 8), along_x(0, 0, 55, 9, 8)));
    arm = cut(arm, along_x(-1, 0, 0, 8, 10));
    const TopoDS_Shape handle = fuse(along_x(0, 0, 0, 7, 36), BRepPrimAPI_MakeSphere(gp_Pnt(36, 0, 0), 8.5).Shape());
    gp_Trsf upright;
    upright.SetRotation(gp_Ax1(gp::Origin(), gp::DY()), -pi / 2);
    const TopoDS_Shape bolt = fuse(BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(0, 0, -10), gp::DZ()), 4, 10).Shape(),
        prism_x(6, 6, [&](int i) { return std::pair(7.5, i * pi / 3); }).Moved(TopLoc_Location(upright)));

    const TDF_Label top = shapes->NewShape();
    TDataStd_Name::Set(top, "Hand winch");
    const auto add = [&](const TDF_Label& label, double x, double y, double z) { shapes->AddComponent(top, label, at(x, y, z)); };
    add(part(base, "Base plate", 0x5B6B7F), 0, 0, 0);
    const TDF_Label wall = part(side, "Side plate", 0x3F7FBF);
    add(wall, 30, 15, 10);
    add(wall, 120, 15, 10);
    add(part(along_x(0, 0, 0, 8, 174), "Shaft", 0xC4CAD2), -2, 50, 70);
    add(part(drum, "Drum", 0xE08A3C), 43, 50, 70);
    add(part(gear, "Gear, 24 teeth", 0xD9B44A), 134, 50, 70);
    add(part(arm, "Crank arm", 0x4E9F6E), 160, 50, 70);
    add(part(handle, "Handle", 0xB5483A), 168, 50, 125);
    const TDF_Label screw = part(bolt, "Bolt M8", 0x8A929C);
    for (const double x : {12., 148.}) {
        for (const double y : {12., 88.}) { add(screw, x, y, 10); }
    }
    shapes->UpdateAssemblies();
    return document;
}

TopoDS_Shape vase(double size) { // spline profile turned around Z
    NCollection_Array1<gp_Pnt> points(1, 6);
    const double radius[] = {5, 9, 6, 4, 7, 8};
    for (int i = 1; i <= 6; ++i) { points(i) = gp_Pnt(radius[i - 1] * size, 0, (i - 1) * 6 * size); }
    const occ::handle<Geom_BSplineCurve> curve = GeomAPI_PointsToBSpline(points).Curve();
    return BRepPrimAPI_MakeRevol(BRepBuilderAPI_MakeEdge(curve).Shape(), gp::OZ()).Shape();
}

Handle_Document external() { // two uses of a cube that is written to a file of its own
    const auto document = new_document();
    const auto shapes = XCAFDoc_DocumentTool::ShapeTool(document->Main());
    const TDF_Label cube = shapes->AddShape(BRepPrimAPI_MakeBox(10, 10, 10).Shape(), false), top = shapes->NewShape();
    TDataStd_Name::Set(cube, "cube");
    shapes->AddComponent(top, cube, at(0, 0, 0));
    shapes->AddComponent(top, cube, at(30, 0, 0));
    shapes->UpdateAssemblies();
    return document;
}

Handle_Document shared_body(int count) { // different parts that contain the same body
    const auto document = new_document();
    const auto shapes = XCAFDoc_DocumentTool::ShapeTool(document->Main());
    const TopoDS_Shape shared = vase(1);
    const TDF_Label top = shapes->NewShape();
    BRep_Builder builder;
    for (int i = 0; i < count; ++i) {
        TopoDS_Compound part;
        builder.MakeCompound(part);
        builder.Add(part, shared);
        builder.Add(part, BRepPrimAPI_MakeBox(gp_Pnt(20, 0, 0), 1 + i * 0.01, 1, 1).Shape());
        shapes->AddComponent(top, shapes->AddShape(part, false), at(i % 10 * 40, i / 10 * 40, 0));
    }
    shapes->UpdateAssemblies();
    return document;
}

} // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::cerr << "usage: stl2stp-step-samples DIR\n";
        return 2;
    }
    STEPControl_Controller::Init(); // creates the settings
    const std::string folder = std::string(argv[1]) + "/";
    try {
        write(assembly(), folder + "assembly_ap203.step", "AP203");
        write(assembly(), folder + "assembly_ap214.step", "AP214IS");
        write(assembly(), folder + "assembly_ap242.step", "AP242DIS");
        write(assembly(), folder + "assembly_inch.step", "AP214IS", "INCH");
        write(winch(), folder + "winch.step", "AP214IS");
        write(gear_wheel(), folder + "gear.step", "INCH");
        write(BRepPrimAPI_MakeBox(25.4, 25.4, 25.4).Shape(), folder + "one_inch.step", "INCH");

        BRep_Builder builder;
        TopoDS_Compound curved; // several bodies in one part; all sizes are known
        builder.MakeCompound(curved);
        builder.Add(curved, BRepPrimAPI_MakeSphere(10).Shape());
        builder.Add(curved, BRepPrimAPI_MakeTorus(gp_Ax2(gp_Pnt(60, 0, 0), gp::DZ()), 20, 5).Shape());
        builder.Add(curved, BRepPrimAPI_MakeCone(gp_Ax2(gp_Pnt(110, 0, -10), gp::DZ()), 10, 0, 20).Shape());
        write(curved, folder + "curved.step");

        TopoDS_Shell shell; // three sides of a box, not closed
        builder.MakeShell(shell);
        int count = 0;
        for (TopExp_Explorer it(BRepPrimAPI_MakeBox(10, 20, 30).Shape(), TopAbs_FACE); it.More() && count < 3; it.Next(), ++count) {
            builder.Add(shell, it.Current());
        }
        write(shell, folder + "open_shell.step");
        write(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Pnt(0, 0, 0), gp_Pnt(10, 0, 0)).Edge()).Shape(), folder + "curves_only.step");

        write(vase(1), folder + "spline.step");
        write(shared_body(60), folder + "shared_body.step", "AP214IS");
        STEPCAFControl_Writer parts_apart;
        parts_apart.SetNameMode(true);
        if (!parts_apart.Transfer(external(), STEPControl_AsIs, "external_") ||
            parts_apart.Write((folder + "external.step").c_str()) != IFSelect_RetDone) { throw std::runtime_error("cannot write external.step"); }
        const TopoDS_Shape box = BRepPrimAPI_MakeBox(10, 10, 10).Shape(); // exact faces and their triangles
        BRepMesh_IncrementalMesh(box, 0.1);
        Interface_Static::SetCVal("write.step.tessellated", "On");
        write(box, folder + "tessellated.step", "MM", "AP242DIS");
        Interface_Static::SetCVal("write.step.tessellated", "Off");

        // Enough different curved bodies to be busy for a while: limits, cancelling, progress.
        const auto heavy = new_document();
        const auto shapes = XCAFDoc_DocumentTool::ShapeTool(heavy->Main());
        const TDF_Label top = shapes->NewShape();
        for (int i = 0; i < 400; ++i) {
            shapes->AddComponent(top, shapes->AddShape(vase(1 + i * 0.001), false), at(i % 20 * 25, i / 20 * 25, 0));
        }
        shapes->UpdateAssemblies();
        write(heavy, folder + "heavy.step", "AP214IS");
    } catch (const std::exception& error) {
        std::cerr << error.what() << "\n";
        return 1;
    }
    return 0;
}
