// Writes the STEP files that check_step_viewer.py needs, so none have to be stored.
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepPrimAPI_MakeTorus.hxx>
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

void write(const TopoDS_Shape& shape, const std::string& path, const char* unit = "MM") {
    const auto document = new_document();
    XCAFDoc_DocumentTool::ShapeTool(document->Main())->AddShape(shape, false);
    write(document, path, "AP214IS", unit);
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

TopoDS_Shape vase(double size) { // spline profile turned around Z
    NCollection_Array1<gp_Pnt> points(1, 6);
    const double radius[] = {5, 9, 6, 4, 7, 8};
    for (int i = 1; i <= 6; ++i) { points(i) = gp_Pnt(radius[i - 1] * size, 0, (i - 1) * 6 * size); }
    const occ::handle<Geom_BSplineCurve> curve = GeomAPI_PointsToBSpline(points).Curve();
    return BRepPrimAPI_MakeRevol(BRepBuilderAPI_MakeEdge(curve).Shape(), gp::OZ()).Shape();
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
