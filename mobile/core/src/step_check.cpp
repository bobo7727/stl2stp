#include "step_check.hpp"

#include <NCollection_HArray1.hxx>
#include <NCollection_HArray2.hxx>
#include <Standard_Transient.hxx>
#include <StepAP214_AppliedDocumentReference.hxx>
#include <StepAP214_AppliedExternalIdentificationAssignment.hxx>
#include <StepAP214_DocumentReferenceItem.hxx>
#include <StepBasic_ConversionBasedUnit.hxx>
#include <StepBasic_Document.hxx>
#include <StepBasic_DocumentFile.hxx>
#include <StepBasic_DocumentProductAssociation.hxx>
#include <StepBasic_NamedUnit.hxx>
#include <StepBasic_ProductDefinitionFormation.hxx>
#include <StepBasic_ProductOrFormationOrDefinition.hxx>
#include <StepBasic_ProductDefinition.hxx>
#include <StepBasic_ProductDefinitionRelationship.hxx>
#include <StepBasic_ProductDefinitionWithAssociatedDocuments.hxx>
#include <StepData_StepModel.hxx>
#include <StepDimTol_GeometricTolerance.hxx>
#include <StepGeom_Axis1Placement.hxx>
#include <StepGeom_Axis2Placement2d.hxx>
#include <StepGeom_Axis2Placement3d.hxx>
#include <StepGeom_BSplineCurveWithKnots.hxx>
#include <StepGeom_BSplineCurveWithKnotsAndRationalBSplineCurve.hxx>
#include <StepGeom_BSplineSurfaceWithKnots.hxx>
#include <StepGeom_BSplineSurfaceWithKnotsAndRationalBSplineSurface.hxx>
#include <StepGeom_BezierCurveAndRationalBSplineCurve.hxx>
#include <StepGeom_BezierSurfaceAndRationalBSplineSurface.hxx>
#include <StepGeom_CartesianPoint.hxx>
#include <StepGeom_CompositeCurve.hxx>
#include <StepGeom_CompositeCurveSegment.hxx>
#include <StepGeom_Circle.hxx>
#include <StepGeom_Conic.hxx>
#include <StepGeom_ConicalSurface.hxx>
#include <StepGeom_CurveBoundedSurface.hxx>
#include <StepGeom_CylindricalSurface.hxx>
#include <StepGeom_Ellipse.hxx>
#include <StepGeom_CurveReplica.hxx>
#include <StepGeom_Direction.hxx>
#include <StepGeom_ElementarySurface.hxx>
#include <StepGeom_GeomRepContextAndGlobUnitAssCtxAndGlobUncertaintyAssCtx.hxx>
#include <StepGeom_GeometricRepresentationContextAndGlobalUnitAssignedContext.hxx>
#include <StepGeom_Line.hxx>
#include <StepGeom_OffsetCurve3d.hxx>
#include <StepGeom_OffsetSurface.hxx>
#include <StepGeom_Pcurve.hxx>
#include <StepGeom_Polyline.hxx>
#include <StepGeom_QuasiUniformCurveAndRationalBSplineCurve.hxx>
#include <StepGeom_QuasiUniformSurfaceAndRationalBSplineSurface.hxx>
#include <StepGeom_RationalBSplineCurve.hxx>
#include <StepGeom_RationalBSplineSurface.hxx>
#include <StepGeom_RectangularTrimmedSurface.hxx>
#include <StepGeom_SeamCurve.hxx>
#include <StepGeom_SphericalSurface.hxx>
#include <StepGeom_SurfaceCurve.hxx>
#include <StepGeom_SurfaceOfLinearExtrusion.hxx>
#include <StepGeom_SurfaceOfRevolution.hxx>
#include <StepGeom_SurfaceReplica.hxx>
#include <StepGeom_ToroidalSurface.hxx>
#include <StepGeom_TrimmedCurve.hxx>
#include <StepGeom_UniformCurveAndRationalBSplineCurve.hxx>
#include <StepGeom_UniformSurfaceAndRationalBSplineSurface.hxx>
#include <StepGeom_Vector.hxx>
#include <StepRepr_DefinitionalRepresentation.hxx>
#include <StepRepr_GlobalUnitAssignedContext.hxx>
#include <StepRepr_ItemDefinedTransformation.hxx>
#include <StepRepr_MappedItem.hxx>
#include <StepRepr_NextAssemblyUsageOccurrence.hxx>
#include <StepRepr_ProductDefinitionShape.hxx>
#include <StepRepr_RepresentationMap.hxx>
#include <StepRepr_ShapeRepresentationRelationship.hxx>
#include <StepRepr_ShapeRepresentationRelationshipWithTransformation.hxx>
#include <StepShape_BrepWithVoids.hxx>
#include <StepShape_ConnectedFaceSet.hxx>
#include <StepShape_EdgeCurve.hxx>
#include <StepShape_EdgeLoop.hxx>
#include <StepShape_FaceBasedSurfaceModel.hxx>
#include <StepShape_FaceBound.hxx>
#include <StepShape_FaceSurface.hxx>
#include <StepShape_GeometricSet.hxx>
#include <StepShape_GeometricSetSelect.hxx>
#include <StepShape_ManifoldSolidBrep.hxx>
#include <StepShape_OrientedClosedShell.hxx>
#include <StepShape_OrientedEdge.hxx>
#include <StepShape_OrientedFace.hxx>
#include <StepShape_PolyLoop.hxx>
#include <StepShape_ShapeDefinitionRepresentation.hxx>
#include <StepShape_ShapeRepresentation.hxx>
#include <StepShape_Shell.hxx>
#include <StepShape_ShellBasedSurfaceModel.hxx>
#include <StepShape_VertexLoop.hxx>
#include <StepShape_VertexPoint.hxx>
#include <StepVisual_AnnotationOccurrence.hxx>
#include <StepVisual_ComplexTriangulatedFace.hxx>
#include <StepVisual_ComplexTriangulatedSurfaceSet.hxx>
#include <StepVisual_CoordinatesList.hxx>
#include <StepVisual_DraughtingCallout.hxx>
#include <StepVisual_Invisibility.hxx>
#include <StepVisual_PresentationStyleAssignment.hxx>
#include <StepVisual_PreDefinedColour.hxx>
#include <StepVisual_PreDefinedItem.hxx>
#include <StepVisual_StyledItem.hxx>
#include <StepVisual_SurfaceSideStyle.hxx>
#include <StepVisual_SurfaceStyleUsage.hxx>
#include <StepVisual_TessellatedShell.hxx>
#include <StepVisual_TessellatedSolid.hxx>
#include <StepVisual_TriangulatedFace.hxx>
#include <StepVisual_TriangulatedSurfaceSet.hxx>
#include <gp_XYZ.hxx>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace step_scene {
namespace {

template <typename T>
using Handle = occ::handle<T>;

template <typename T>
Handle<T> as(const Handle<Standard_Transient>& entity) { return occ::down_cast<T>(entity); }

class Checker {
public:
    explicit Checker(const Handle<Interface_InterfaceModel>& model) : model_(model) {}

    // Unknown classes are fine: OCCT skips what it does not know. Null never is.
    bool good(const Handle<Standard_Transient>& entity) {
        if (entity.IsNull()) { return false; }
        const auto known = known_.find(entity.get());
        if (known != known_.end()) { return known->second; }
        if (depth_ > 100) { return false; } // an entity that contains itself
        known_[entity.get()] = false;
        ++depth_;
        // An entity that could not be read completely has fields that were never set.
        const int number = model_->Number(entity);
        const bool result = !(number > 0 && model_->IsErrorEntity(number)) && inspect(entity);
        --depth_;
        known_[entity.get()] = result;
        return result;
    }

private:
    template <typename T>
    bool all(const Handle<NCollection_HArray1<Handle<T>>>& list) {
        if (list.IsNull() || list->Length() == 0) { return false; }
        for (int i = list->Lower(); i <= list->Upper(); ++i) {
            if (!good(list->Value(i))) { return false; }
        }
        return true;
    }

    // Absurd values make the mesher loop for hours without looking at the cancel flag.
    static bool sane(const std::array<double, 3>& values) {
        return std::abs(values[0]) < 1e9 && std::abs(values[1]) < 1e9 && std::abs(values[2]) < 1e9;
    }

    static bool radius(double value) { return value > 1e-9 && value < 1e9; }

    // A weight of almost zero puts a corner almost at infinity.
    static bool weight(double value) { return value > 1e-9 && value < 1e9; }

    // OCCT builds nothing from a flat point here and then uses that nothing.
    bool in_space(const Handle<StepGeom_Point>& point) {
        const auto cartesian = as<StepGeom_CartesianPoint>(point);
        return good(point) && (cartesian.IsNull() || cartesian->NbCoordinates() == 3);
    }

    // OCCT computes the number of knots of the other kinds of splines from these two.
    static bool poles(int degree, int count) { return degree >= 1 && degree <= 25 && count > degree; }

    // Weights of all rational splines; every class stores them the same way.
    template <typename Rational, typename Part>
    static bool curve_weights(const Handle<StepGeom_BSplineCurve>& value, Handle<Part> (Rational::*part)() const) {
        const auto rational = as<Rational>(value);
        if (rational.IsNull()) { return true; }
        if (part && ((*rational).*part)().IsNull()) { return false; }
        const auto weights = rational->WeightsData();
        if (weights.IsNull() || weights->Length() != value->NbControlPointsList()) { return false; }
        for (int i = weights->Lower(); i <= weights->Upper(); ++i) {
            if (!weight(weights->Value(i))) { return false; }
        }
        return true;
    }

    template <typename Rational, typename Part>
    static bool surface_weights(const Handle<StepGeom_BSplineSurface>& value, Handle<Part> (Rational::*part)() const) {
        const auto rational = as<Rational>(value);
        if (rational.IsNull()) { return true; }
        if (part && ((*rational).*part)().IsNull()) { return false; }
        const auto weights = rational->WeightsData();
        const auto points = value->ControlPointsList();
        if (weights.IsNull() || weights->ColLength() != points->ColLength() || weights->RowLength() != points->RowLength()) {
            return false;
        }
        for (int i = weights->LowerRow(); i <= weights->UpperRow(); ++i) {
            for (int j = weights->LowerCol(); j <= weights->UpperCol(); ++j) {
                if (!weight(weights->Value(i, j))) { return false; }
            }
        }
        return true;
    }

    // Poles + degree + 1 = sum of multiplicities for open curves; periodic files may differ, so
    // only reject what makes OCCT read outside its arrays.
    // For curves `points` is given: there OCCT gives up the whole part if the sum is wrong.
    static bool knots(const Handle<NCollection_HArray1<int>>& counts, const Handle<NCollection_HArray1<double>>& values,
                      int degree, int points = 0) {
        if (counts.IsNull() || values.IsNull() || counts->Length() != values->Length() || values->Length() < 2 ||
            degree < 1) {
            return false;
        }
        std::int64_t sum = 0;
        bool different = true;
        for (int i = 1; i <= values->Length(); ++i) {
            const int count = counts->Value(counts->Lower() + i - 1);
            if (count < 1 || count > degree + 1 || !(std::abs(values->Value(values->Lower() + i - 1)) < 1e9)) { return false; }
            sum += count;
            different = different && (i == 1 || values->Value(values->Lower() + i - 1) > values->Value(values->Lower() + i - 2));
        }
        const int first = counts->First();
        const bool fits = sum == std::int64_t{points} + degree + 1 || (first == counts->Last() && sum - first == points);
        return !points || fits || !different; // OCCT joins equal knots, which can make them fit
    }

    bool placement(const Handle<StepGeom_Placement>& value) {
        if (value.IsNull() || !good(value->Location())) { return false; }
        if (const auto axis = as<StepGeom_Axis1Placement>(value)) { return !axis->HasAxis() || good(axis->Axis()); }
        if (const auto flat = as<StepGeom_Axis2Placement2d>(value)) {
            return !flat->HasRefDirection() || good(flat->RefDirection());
        }
        if (const auto space = as<StepGeom_Axis2Placement3d>(value)) {
            return in_space(space->Location()) && (!space->HasAxis() || good(space->Axis())) && (!space->HasRefDirection() || good(space->RefDirection()));
        }
        return true;
    }

    bool curve(const Handle<StepGeom_Curve>& value) {
        if (const auto line = as<StepGeom_Line>(value)) { return good(line->Pnt()) && good(line->Dir()); }
        if (const auto conic = as<StepGeom_Conic>(value)) {
            const auto circle = as<StepGeom_Circle>(value);
            const auto ellipse = as<StepGeom_Ellipse>(value);
            return good(conic->Position().Value()) && (circle.IsNull() || radius(circle->Radius())) &&
                   (ellipse.IsNull() || (radius(ellipse->SemiAxis1()) && radius(ellipse->SemiAxis2())));
        }
        if (const auto polyline = as<StepGeom_Polyline>(value)) { return all(polyline->Points()); }
        if (const auto spline = as<StepGeom_BSplineCurve>(value)) {
            if (!all(spline->ControlPointsList()) || !poles(spline->Degree(), spline->NbControlPointsList())) { return false; }
            using WithKnots = StepGeom_BSplineCurveWithKnotsAndRationalBSplineCurve;
            using Bezier = StepGeom_BezierCurveAndRationalBSplineCurve;
            using Uniform = StepGeom_UniformCurveAndRationalBSplineCurve;
            using Quasi = StepGeom_QuasiUniformCurveAndRationalBSplineCurve;
            if (!curve_weights(spline, &WithKnots::RationalBSplineCurve) || !curve_weights(spline, &Bezier::RationalBSplineCurve) ||
                !curve_weights(spline, &Uniform::RationalBSplineCurve) || !curve_weights(spline, &Quasi::RationalBSplineCurve) ||
                !curve_weights<StepGeom_RationalBSplineCurve, StepGeom_RationalBSplineCurve>(spline, nullptr)) {
                return false;
            }
            const auto rational = as<WithKnots>(value);
            if (!rational.IsNull()) {
                return !rational->BSplineCurveWithKnots().IsNull() &&
                       knots(rational->KnotMultiplicities(), rational->Knots(), spline->Degree(), spline->NbControlPointsList());
            }
            const auto plain = as<StepGeom_BSplineCurveWithKnots>(value);
            return plain.IsNull() || knots(plain->KnotMultiplicities(), plain->Knots(), spline->Degree(), spline->NbControlPointsList());
        }
        if (const auto trimmed = as<StepGeom_TrimmedCurve>(value)) {
            return good(trimmed->BasisCurve()) && !trimmed->Trim1().IsNull() && !trimmed->Trim2().IsNull() &&
                   trimmed->NbTrim1() > 0 && trimmed->NbTrim2() > 0;
        }
        if (const auto composite = as<StepGeom_CompositeCurve>(value)) { return all(composite->Segments()); }
        if (const auto offset = as<StepGeom_OffsetCurve3d>(value)) {
            return good(offset->BasisCurve()) && good(offset->RefDirection());
        }
        if (const auto replica = as<StepGeom_CurveReplica>(value)) {
            return good(replica->ParentCurve()) && !replica->Transformation().IsNull();
        }
        if (const auto pcurve = as<StepGeom_Pcurve>(value)) {
            const auto definition = pcurve->ReferenceToCurve();
            return good(pcurve->BasisSurface()) && !definition.IsNull() && all(definition->Items()) &&
                   !as<StepGeom_Curve>(definition->ItemsValue(1)).IsNull();
        }
        if (const auto on_surface = as<StepGeom_SurfaceCurve>(value)) {
            // OCCT reads the first one, or both of a seam, without looking at the count.
            const int needed = value->IsKind(STANDARD_TYPE(StepGeom_SeamCurve)) ? 2 : 1;
            if (!good(on_surface->Curve3d()) || on_surface->AssociatedGeometry().IsNull() ||
                on_surface->NbAssociatedGeometry() < needed) {
                return false;
            }
            for (int i = 1; i <= on_surface->NbAssociatedGeometry(); ++i) {
                if (!good(on_surface->AssociatedGeometryValue(i).Value())) { return false; }
            }
        }
        return true;
    }

    bool surface(const Handle<StepGeom_Surface>& value) {
        if (const auto simple = as<StepGeom_ElementarySurface>(value)) {
            const auto cylinder = as<StepGeom_CylindricalSurface>(value);
            const auto cone = as<StepGeom_ConicalSurface>(value);
            const auto sphere = as<StepGeom_SphericalSurface>(value);
            const auto torus = as<StepGeom_ToroidalSurface>(value);
            return good(simple->Position()) && (cylinder.IsNull() || radius(cylinder->Radius())) &&
                   (cone.IsNull() || (cone->Radius() >= 0 && cone->Radius() < 1e9 && std::abs(cone->SemiAngle()) < 1e3)) &&
                   (sphere.IsNull() || radius(sphere->Radius())) &&
                   (torus.IsNull() || (radius(torus->MajorRadius()) && radius(torus->MinorRadius())));
        }
        if (const auto extrusion = as<StepGeom_SurfaceOfLinearExtrusion>(value)) {
            return good(extrusion->SweptCurve()) && good(extrusion->ExtrusionAxis());
        }
        if (const auto revolution = as<StepGeom_SurfaceOfRevolution>(value)) {
            return good(revolution->SweptCurve()) && good(revolution->AxisPosition());
        }
        if (const auto spline = as<StepGeom_BSplineSurface>(value)) {
            const auto points = spline->ControlPointsList();
            if (points.IsNull() || !poles(spline->UDegree(), points->ColLength()) || !poles(spline->VDegree(), points->RowLength())) {
                return false;
            }
            for (int i = points->LowerRow(); i <= points->UpperRow(); ++i) {
                for (int j = points->LowerCol(); j <= points->UpperCol(); ++j) {
                    if (!good(points->Value(i, j))) { return false; }
                }
            }
            using WithKnots = StepGeom_BSplineSurfaceWithKnotsAndRationalBSplineSurface;
            using Bezier = StepGeom_BezierSurfaceAndRationalBSplineSurface;
            using Uniform = StepGeom_UniformSurfaceAndRationalBSplineSurface;
            using Quasi = StepGeom_QuasiUniformSurfaceAndRationalBSplineSurface;
            if (!surface_weights(spline, &WithKnots::RationalBSplineSurface) || !surface_weights(spline, &Bezier::RationalBSplineSurface) ||
                !surface_weights(spline, &Uniform::RationalBSplineSurface) || !surface_weights(spline, &Quasi::RationalBSplineSurface) ||
                !surface_weights<StepGeom_RationalBSplineSurface, StepGeom_RationalBSplineSurface>(spline, nullptr)) {
                return false;
            }
            const auto rational = as<WithKnots>(value);
            if (!rational.IsNull()) {
                return !rational->BSplineSurfaceWithKnots().IsNull() &&
                       knots(rational->UMultiplicities(), rational->UKnots(), spline->UDegree()) &&
                       knots(rational->VMultiplicities(), rational->VKnots(), spline->VDegree());
            }
            const auto plain = as<StepGeom_BSplineSurfaceWithKnots>(value);
            return plain.IsNull() || (knots(plain->UMultiplicities(), plain->UKnots(), spline->UDegree()) &&
                                      knots(plain->VMultiplicities(), plain->VKnots(), spline->VDegree()));
        }
        if (const auto trimmed = as<StepGeom_RectangularTrimmedSurface>(value)) { return good(trimmed->BasisSurface()); }
        if (const auto bounded = as<StepGeom_CurveBoundedSurface>(value)) {
            return good(bounded->BasisSurface()) && !bounded->Boundaries().IsNull();
        }
        if (const auto offset = as<StepGeom_OffsetSurface>(value)) { return good(offset->BasisSurface()); }
        if (const auto replica = as<StepGeom_SurfaceReplica>(value)) {
            return good(replica->ParentSurface()) && !replica->Transformation().IsNull();
        }
        return true;
    }

    // Points and point numbers of a triangulated face or surface; `count` = how many points it uses.
    template <typename Triangulated>
    bool triangle_points(const Handle<Triangulated>& value, int& count) {
        const auto list = value->Coordinates();
        if (!good(list)) { return false; }
        const int all_points = list->Points()->Length();
        const auto normals = value->Normals();
        if (!normals.IsNull() && normals->RowLength() != 3) { return false; }
        count = value->NbPnindex();
        for (int i = 1; i <= count; ++i) {
            const int point = value->PnindexValue(i);
            if (point < 1 || point > all_points) { return false; }
        }
        if (count == 0) { count = all_points; }
        return true;
    }

    template <typename Triangulated>
    bool triangles(const Handle<Triangulated>& value) {
        int count = 0;
        if (!triangle_points(value, count)) { return false; }
        const auto corners = value->Triangles();
        if (corners.IsNull()) { return value->NbTriangles() == 0; }
        if (corners->RowLength() != 3) { return false; }
        for (int i = corners->LowerRow(); i <= corners->UpperRow(); ++i) {
            for (int j = corners->LowerCol(); j <= corners->UpperCol(); ++j) {
                if (corners->Value(i, j) < 1 || corners->Value(i, j) > count) { return false; }
            }
        }
        return true;
    }

    template <typename Triangulated>
    bool strips(const Handle<Triangulated>& value) {
        int count = 0;
        if (!triangle_points(value, count)) { return false; }
        if (value->NbTriangleStrips() == 0 && value->NbTriangleFans() == 0) { return false; }
        for (const auto& lists : {value->TriangleStrips(), value->TriangleFans()}) {
            for (int i = 1; !lists.IsNull() && i <= lists->Length(); ++i) {
                const auto corners = as<NCollection_HArray1<int>>(lists->Value(lists->Lower() + i - 1));
                if (corners.IsNull() || corners->Length() < 3) { return false; }
                for (int k = corners->Lower(); k <= corners->Upper(); ++k) {
                    if (corners->Value(k) < 1 || corners->Value(k) > count) { return false; }
                }
            }
        }
        return true;
    }

    bool corner(const Handle<StepShape_Vertex>& vertex) { return !as<StepShape_VertexPoint>(vertex).IsNull() && good(vertex); }

    bool inspect(const Handle<Standard_Transient>& entity) {
        if (const auto point = as<StepGeom_CartesianPoint>(entity)) {
            return point->NbCoordinates() >= 2 && point->NbCoordinates() <= 3 && sane(point->Coordinates());
        }
        if (const auto direction = as<StepGeom_Direction>(entity)) {
            // Without a length it becomes "not a number", and OCCT then searches for a point for ever.
            const auto ratios = direction->DirectionRatios();
            const int count = direction->NbDirectionRatios();
            return count >= 2 && count <= 3 && sane(ratios) &&
                   std::hypot(ratios[0], ratios[1], count == 3 ? ratios[2] : 0.0) > 1e-12;
        }
        if (const auto vector = as<StepGeom_Vector>(entity)) {
            return good(vector->Orientation()) && std::abs(vector->Magnitude()) > 1e-12 && std::abs(vector->Magnitude()) < 1e9;
        }
        if (const auto value = as<StepGeom_Placement>(entity)) { return placement(value); }
        if (const auto value = as<StepGeom_Curve>(entity)) { return curve(value); }
        if (const auto segment = as<StepGeom_CompositeCurveSegment>(entity)) { return good(segment->ParentCurve()); }
        if (const auto value = as<StepGeom_Surface>(entity)) { return surface(value); }
        if (const auto oriented = as<StepShape_OrientedFace>(entity)) { return good(oriented->FaceElement()); }
        if (const auto face = as<StepShape_Face>(entity)) {
            const auto with_surface = as<StepShape_FaceSurface>(entity);
            return all(face->Bounds()) && (with_surface.IsNull() || good(with_surface->FaceGeometry()));
        }
        if (const auto bound = as<StepShape_FaceBound>(entity)) { return good(bound->Bound()); }
        if (const auto loop = as<StepShape_EdgeLoop>(entity)) { return all(loop->EdgeList()); }
        if (const auto oriented = as<StepShape_OrientedEdge>(entity)) { return good(oriented->EdgeElement()); }
        if (const auto edge = as<StepShape_Edge>(entity)) {
            const auto with_curve = as<StepShape_EdgeCurve>(entity);
            if (!corner(edge->EdgeStart()) || !corner(edge->EdgeEnd())) { return false; }
            if (with_curve.IsNull() || good(with_curve->EdgeGeometry())) { return true; }
            // The copies of the curve on its two faces are optional: a bad face must not take its neighbours along.
            const auto on_surface = as<StepGeom_SurfaceCurve>(with_curve->EdgeGeometry());
            if (on_surface.IsNull() || on_surface->IsKind(STANDARD_TYPE(StepGeom_SeamCurve)) || !good(on_surface->Curve3d())) { return false; }
            with_curve->SetEdgeGeometry(on_surface->Curve3d());
            return true;
        }
        if (const auto vertex = as<StepShape_VertexPoint>(entity)) { return in_space(vertex->VertexGeometry()); }
        if (const auto loop = as<StepShape_VertexLoop>(entity)) { return corner(loop->LoopVertex()); }
        if (const auto loop = as<StepShape_PolyLoop>(entity)) { return all(loop->Polygon()); }
        if (const auto list = as<StepVisual_CoordinatesList>(entity)) {
            const auto points = list->Points();
            if (points.IsNull() || points->Length() == 0) { return false; }
            for (int i = points->Lower(); i <= points->Upper(); ++i) {
                const gp_XYZ& point = points->Value(i);
                if (!sane({point.X(), point.Y(), point.Z()})) { return false; }
            }
        }
        if (const auto mesh = as<StepVisual_TriangulatedFace>(entity)) { return triangles(mesh); }
        if (const auto mesh = as<StepVisual_TriangulatedSurfaceSet>(entity)) { return triangles(mesh); }
        if (const auto mesh = as<StepVisual_ComplexTriangulatedFace>(entity)) { return strips(mesh); }
        if (const auto mesh = as<StepVisual_ComplexTriangulatedSurfaceSet>(entity)) { return strips(mesh); }
        return true;
    }

    const Handle<Interface_InterfaceModel>& model_;
    std::unordered_map<const Standard_Transient*, bool> known_;
    int depth_ = 0;
};

bool good_units(const Handle<StepRepr_GlobalUnitAssignedContext>& context) {
    if (context.IsNull() || context->Units().IsNull()) { return false; }
    for (int i = 1; i <= context->NbUnits(); ++i) {
        const auto unit = context->UnitsValue(i);
        if (unit.IsNull()) { return false; }
        if (const auto converted = as<StepBasic_ConversionBasedUnit>(unit)) {
            if (converted->ConversionFactor().IsNull() || converted->Name().IsNull()) { return false; }
        }
    }
    return true;
}

bool good_style(const Handle<StepVisual_StyledItem>& item) {
    if (item->Styles().IsNull()) { return false; }
    for (int i = 1; i <= item->NbStyles(); ++i) {
        const auto assignment = item->StylesValue(i);
        if (assignment.IsNull() || assignment->Styles().IsNull()) { return false; }
        for (int k = 1; k <= assignment->NbStyles(); ++k) {
            const auto usage = as<StepVisual_SurfaceStyleUsage>(assignment->StylesValue(k).Value());
            if (!usage.IsNull() && (usage->Style().IsNull() || usage->Style()->Styles().IsNull())) { return false; }
        }
    }
    return true;
}

// Takes the entries that are not good out of a list. Returns how many.
template <typename Item, typename Good>
std::uint64_t keep_good(Handle<NCollection_HArray1<Handle<Item>>>& list, const Good& good) {
    std::vector<Handle<Item>> kept;
    for (int i = list->Lower(); i <= list->Upper(); ++i) {
        if (good(list->Value(i))) { kept.push_back(list->Value(i)); }
    }
    const std::uint64_t dropped = static_cast<std::uint64_t>(list->Length()) - kept.size();
    if (kept.empty()) {
        list.Nullify();
    } else if (dropped) {
        list = new NCollection_HArray1<Handle<Item>>(1, static_cast<int>(kept.size()));
        for (std::size_t i = 0; i < kept.size(); ++i) { list->SetValue(static_cast<int>(i) + 1, kept[i]); }
    }
    return dropped;
}

// OCCT follows assemblies recursively and copies every use of every level. The number of uses can double
// with each level, so count before it starts. An assembly inside itself counts as too deep.
class UseCounter {
public:
    using Entity = const Standard_Transient*;
    void add(Entity parent, Entity child) { children_[parent].push_back(child); }
    // How often anything is used below and including this one.
    double uses(Entity entity) { return visit(entity, 0).uses; }
    double most() {
        double result = 0;
        for (const auto& parent : children_) { result = std::max(result, uses(parent.first)); }
        return result;
    }
    int deepest() {
        int result = 0;
        for (const auto& parent : children_) { result = std::max(result, visit(parent.first, 0).depth); }
        return result;
    }
    std::unordered_map<Entity, double> own; // more than one use for the entity itself

    static constexpr int max_depth = 200;

private:
    struct Total {
        double uses = 0;
        int depth = 0;
        bool open = false; // being counted: a second visit now means a loop
    };
    Total visit(Entity entity, int level) {
        const auto known = totals_.find(entity);
        if (known != totals_.end()) {
            return known->second.open ? Total{1, max_depth + 1, false} : known->second;
        }
        if (level > max_depth) { return {1, max_depth + 1, false}; }
        totals_[entity].open = true;
        Total total;
        const auto extra = own.find(entity);
        total.uses = extra == own.end() ? 1 : extra->second;
        const auto below = children_.find(entity);
        if (below != children_.end()) {
            for (const auto child : below->second) {
                const Total one = visit(child, level + 1);
                total.uses += one.uses;
                total.depth = std::max(total.depth, one.depth + 1);
            }
        }
        totals_[entity] = total;
        return total;
    }
    std::unordered_map<Entity, std::vector<Entity>> children_;
    std::unordered_map<Entity, Total> totals_;
};

void count_uses(const Handle<Interface_InterfaceModel>& model, CheckResult& result) {
    UseCounter products, mapped;
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const Handle<Standard_Transient> entity = model->Value(i);
        if (const auto use = as<StepRepr_NextAssemblyUsageOccurrence>(entity)) {
            const auto parent = use->RelatingProductDefinition(), child = use->RelatedProductDefinition();
            if (!parent.IsNull() && !child.IsNull()) { products.add(parent.get(), child.get()); }
        } else if (const auto shape = as<StepRepr_Representation>(entity)) {
            for (int k = 1; !shape->Items().IsNull() && k <= shape->NbItems(); ++k) {
                const auto item = as<StepRepr_MappedItem>(shape->ItemsValue(k));
                if (item.IsNull() || item->MappingSource().IsNull()) { continue; }
                const auto source = item->MappingSource()->MappedRepresentation();
                if (!source.IsNull()) { mapped.add(shape.get(), source.get()); }
            }
        } else if (const auto relation = as<StepRepr_ShapeRepresentationRelationship>(entity)) {
            // Either direction can be meant; the plain kind only ties two views of one part together.
            if (relation->IsKind(STANDARD_TYPE(StepRepr_ShapeRepresentationRelationshipWithTransformation)) &&
                !relation->Rep1().IsNull() && !relation->Rep2().IsNull()) {
                mapped.add(relation->Rep2().get(), relation->Rep1().get());
            }
        }
    }
    result.assembly_depth = std::max(products.deepest(), mapped.deepest());
    result.assembly_uses = std::max(products.most(), mapped.most());
}

using Shape = Handle<StepRepr_Representation>;

struct ShapeLinks {
    // Representations that belong together: a part and its bodies are often tied by a plain relation.
    std::unordered_map<const Standard_Transient*, std::vector<Shape>> tied;
    std::vector<std::pair<Handle<Standard_Transient>, Shape>> roots; // products with their representation
    std::vector<Shape> all;
};

ShapeLinks shape_links(const Handle<Interface_InterfaceModel>& model) {
    ShapeLinks result;
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const Handle<Standard_Transient> entity = model->Value(i);
        if (const auto shape = as<StepShape_ShapeRepresentation>(entity)) {
            result.all.push_back(shape);
        } else if (const auto relation = as<StepRepr_ShapeRepresentationRelationship>(entity)) {
            if (relation->IsKind(STANDARD_TYPE(StepRepr_ShapeRepresentationRelationshipWithTransformation))) { continue; }
            const auto first = relation->Rep1(), second = relation->Rep2();
            if (first.IsNull() || second.IsNull()) { continue; }
            result.tied[first.get()].push_back(second);
            result.tied[second.get()].push_back(first);
        } else if (const auto use = as<StepShape_ShapeDefinitionRepresentation>(entity)) {
            const auto definition = as<StepRepr_PropertyDefinition>(use->Definition().Value());
            if (definition.IsNull() || use->UsedRepresentation().IsNull()) { continue; }
            const auto product = as<StepBasic_ProductDefinition>(definition->Definition().Value());
            if (!product.IsNull()) { result.roots.emplace_back(product, use->UsedRepresentation()); }
        }
    }
    return result;
}

// Parts without a shape of their own in this file. A file that is named beside a complete part only
// documents it, whatever its name is.
std::unordered_set<const Standard_Transient*> empty_parts(const Handle<Interface_InterfaceModel>& model) {
    std::unordered_set<const Standard_Transient*> parts, filled;
    ShapeLinks links = shape_links(model);
    for (const auto& root : links.roots) {
        parts.insert(root.first.get());
        std::vector<Shape> open{root.second};
        std::unordered_set<const Standard_Transient*> seen{root.second.get()};
        while (!open.empty() && !filled.count(root.first.get())) {
            const Shape shape = open.back();
            open.pop_back();
            for (const auto& other : links.tied[shape.get()]) {
                if (seen.insert(other.get()).second) { open.push_back(other); }
            }
            for (int i = 1; !shape->Items().IsNull() && i <= shape->NbItems(); ++i) {
                const auto item = shape->ItemsValue(i);
                if (!item.IsNull() && !item->IsKind(STANDARD_TYPE(StepGeom_Placement))) { filled.insert(root.first.get()); }
            }
        }
    }
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const auto use = as<StepRepr_NextAssemblyUsageOccurrence>(model->Value(i));
        if (use.IsNull()) { continue; }
        if (!use->RelatedProductDefinition().IsNull()) { parts.insert(use->RelatedProductDefinition().get()); }
        if (!use->RelatingProductDefinition().IsNull()) { filled.insert(use->RelatingProductDefinition().get()); }
    }
    for (const auto part : filled) { parts.erase(part); }
    return parts;
}

// Files that only document the part do not belong in the picture.
bool may_hold_geometry(const Handle<TCollection_HAsciiString>& file) {
    if (file.IsNull() || file->IsEmpty()) { return false; }
    const std::string name = file->ToCString();
    const auto dot = name.rfind('.');
    if (dot == std::string::npos) { return true; }
    std::string ending = name.substr(dot + 1);
    for (char& c : ending) { c = static_cast<char>(std::tolower(static_cast<unsigned char>(c))); }
    static const std::set<std::string> documents{"pdf", "txt", "doc", "docx", "xls", "xlsx", "csv", "rtf", "htm", "html",
                                                 "jpg", "jpeg", "png", "gif", "tif", "tiff", "bmp", "svg", "xml"};
    return documents.count(ending) == 0;
}

// OCCT opens the files that a file names, without any of the checks here, and a file that names itself
// for ever. Without these links it has nothing to open. Returns the names of the files left out.
std::set<std::string> cut_external_files(const Handle<Interface_InterfaceModel>& model) {
    std::set<std::string> files;
    std::unordered_map<const Standard_Transient*, std::string> file_names; // AP214 keeps the name beside the file
    const auto add = [&](const Handle<StepBasic_Document>& document) {
        if (document.IsNull()) { return; }
        const auto better = file_names.find(document.get());
        if (better != file_names.end()) {
            files.insert(better->second);
            return;
        }
        for (const auto& name : {document->Name(), document->Id()}) {
            if (name.IsNull() || name->IsEmpty()) { continue; }
            if (may_hold_geometry(name)) { files.insert(name->ToCString()); }
            return;
        }
    };
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const auto named = as<StepAP214_AppliedExternalIdentificationAssignment>(model->Value(i));
        if (named.IsNull() || !may_hold_geometry(named->AssignedId())) { continue; }
        const auto items = named->Items();
        for (int k = 1; !items.IsNull() && k <= items->Length(); ++k) {
            const auto file = items->Value(k).Value();
            if (!file.IsNull()) { file_names[file.get()] = named->AssignedId()->ToCString(); }
        }
    }
    bool documents = false; // most files have none
    for (int i = 1; i <= model->NbEntities() && !documents; ++i) {
        const Handle<Standard_Transient> entity = model->Value(i);
        documents = !as<StepAP214_AppliedDocumentReference>(entity).IsNull() ||
                    !as<StepBasic_ProductDefinitionWithAssociatedDocuments>(entity).IsNull();
    }
    if (!documents) { return files; }
    const auto empty = empty_parts(model);
    // A file can hang on the part through a product of its own: reference, document, product, file.
    std::unordered_map<const Standard_Transient*, bool> wanted; // such a document: for an empty part?
    std::unordered_map<const Standard_Transient*, bool> wanted_product;
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const auto reference = as<StepAP214_AppliedDocumentReference>(model->Value(i));
        if (reference.IsNull() || reference->AssignedDocument().IsNull() || reference->Items().IsNull()) { continue; }
        bool& needed = wanted[reference->AssignedDocument().get()];
        for (int k = 1; k <= reference->NbItems(); ++k) { needed = needed || empty.count(reference->ItemsValue(k).Value().get()); }
    }
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const auto same = as<StepBasic_DocumentProductAssociation>(model->Value(i));
        const auto known = same.IsNull() ? wanted.end() : wanted.find(same->RelatingDocument().get());
        if (known == wanted.end() || same->RelatedProduct().Value().IsNull()) { continue; }
        bool& needed = wanted_product[same->RelatedProduct().Value().get()];
        needed = needed || known->second;
    }
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const Handle<Standard_Transient> entity = model->Value(i);
        if (const auto reference = as<StepAP214_AppliedDocumentReference>(entity)) {
            bool shape = false; // the reference stands for a part
            for (int k = 1; !reference->Items().IsNull() && k <= reference->NbItems(); ++k) {
                shape = shape || empty.count(reference->ItemsValue(k).Value().get()) != 0;
            }
            if (shape && !as<StepBasic_DocumentFile>(reference->AssignedDocument()).IsNull()) { add(reference->AssignedDocument()); }
            reference->SetAssignedDocument({});
            reference->SetItems({});
        } else if (const auto product = as<StepBasic_ProductDefinitionWithAssociatedDocuments>(entity)) {
            auto known = wanted_product.find(product.get());
            if (known == wanted_product.end()) { known = wanted_product.find(product->Formation().get()); }
            // Without a link nobody knows whose file it is; it matters only if something is missing.
            const bool needed = empty.count(product.get()) || (known == wanted_product.end() ? !empty.empty() : known->second);
            for (int k = 1; needed && k <= product->NbDocIds(); ++k) { add(product->DocIdsValue(k)); }
            product->SetDocIds({});
        }
    }
    return files;
}

} // namespace

CheckResult check_model(const Handle<Interface_InterfaceModel>& model) {
    CheckResult result;
    result.external_files = static_cast<std::uint32_t>(cut_external_files(model).size());
    count_uses(model, result);
    const auto step = as<StepData_StepModel>(model);
    Checker checker(model);
    // Exact shapes that are displayed: triangles tied to one of them are only a second description of it.
    std::set<const Standard_Transient*> exact;
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const auto shape = as<StepShape_ShapeRepresentation>(model->Value(i));
        for (int k = 1; !shape.IsNull() && !shape->Items().IsNull() && k <= shape->NbItems(); ++k) {
            exact.insert(shape->ItemsValue(k).get());
            const auto body = as<StepShape_ManifoldSolidBrep>(shape->ItemsValue(k));
            if (!body.IsNull()) { exact.insert(body->Outer().get()); }
        }
    }
    const auto broken = [&](const Handle<Standard_Transient>& entity) {
        if (!result.structure.empty()) { return; }
        result.structure = "#" + std::to_string(step.IsNull() ? 0 : step->IdentLabel(entity)) + " " + entity->DynamicType()->Name();
    };
    for (int i = 1; i <= model->NbEntities(); ++i) {
        const Handle<Standard_Transient> entity = model->Value(i);
        if (entity.IsNull()) { continue; }
        if (entity->IsKind(STANDARD_TYPE(StepShape_FaceSurface))) { ++result.faces; }
        if (entity->IsKind(STANDARD_TYPE(StepVisual_AnnotationOccurrence)) ||
            entity->IsKind(STANDARD_TYPE(StepVisual_DraughtingCallout)) ||
            entity->IsKind(STANDARD_TYPE(StepDimTol_GeometricTolerance))) {
            result.annotations = true;
        }
        if (const auto shell = as<StepShape_ConnectedFaceSet>(entity)) {
            if (const auto oriented = as<StepShape_OrientedClosedShell>(entity)) {
                if (oriented->ClosedShellElement().IsNull()) { broken(entity); }
                continue;
            }
            const auto faces = shell->CfsFaces();
            if (faces.IsNull()) {
                broken(entity);
                continue;
            }
            std::vector<Handle<StepShape_Face>> kept;
            for (int k = faces->Lower(); k <= faces->Upper(); ++k) {
                if (checker.good(faces->Value(k))) { kept.push_back(faces->Value(k)); }
            }
            if (static_cast<int>(kept.size()) == faces->Length()) { continue; }
            result.dropped_faces += static_cast<std::uint64_t>(faces->Length()) - kept.size();
            if (kept.empty()) {
                broken(entity);
                continue;
            }
            const Handle<NCollection_HArray1<Handle<StepShape_Face>>> replacement =
                new NCollection_HArray1<Handle<StepShape_Face>>(1, static_cast<int>(kept.size()));
            for (std::size_t k = 0; k < kept.size(); ++k) { replacement->SetValue(static_cast<int>(k) + 1, kept[k]); }
            shell->SetCfsFaces(replacement);
        } else if (const auto mesh = as<StepVisual_TessellatedShell>(entity)) {
            auto items = mesh->Items();
            if (items.IsNull()) { continue; }
            const auto dropped = keep_good(items, [&](const auto& item) { return checker.good(item); });
            if (dropped) { mesh->SetItems(items); }
            if (!mesh->HasTopologicalLink() || !exact.count(mesh->TopologicalLink().get())) { result.dropped_faces += dropped; }
        } else if (const auto mesh_body = as<StepVisual_TessellatedSolid>(entity)) {
            auto items = mesh_body->Items();
            if (items.IsNull()) { continue; }
            const auto dropped = keep_good(items, [&](const auto& item) { return checker.good(item); });
            if (dropped) { mesh_body->SetItems(items); }
            if (!mesh_body->HasGeometricLink() || !exact.count(mesh_body->GeometricLink().get())) { result.dropped_faces += dropped; }
        } else if (const auto body = as<StepShape_ManifoldSolidBrep>(entity)) {
            if (body->Outer().IsNull()) { broken(entity); }
            const auto hollow = as<StepShape_BrepWithVoids>(entity);
            if (hollow.IsNull()) { continue; }
            bool complete = !hollow->Voids().IsNull();
            for (int k = 1; complete && k <= hollow->NbVoids(); ++k) { complete = !hollow->VoidsValue(k).IsNull(); }
            if (!complete) { broken(entity); }
        } else if (const auto surfaces = as<StepShape_ShellBasedSurfaceModel>(entity)) {
            bool complete = !surfaces->SbsmBoundary().IsNull();
            for (int k = 1; complete && k <= surfaces->NbSbsmBoundary(); ++k) {
                complete = !surfaces->SbsmBoundaryValue(k).Value().IsNull();
            }
            if (!complete) { broken(entity); }
        } else if (const auto set = as<StepShape_GeometricSet>(entity)) {
            bool complete = !set->Elements().IsNull();
            for (int k = 1; complete && k <= set->NbElements(); ++k) { complete = checker.good(set->ElementsValue(k).Value()); }
            if (!complete) { broken(entity); }
        } else if (const auto move = as<StepRepr_ItemDefinedTransformation>(entity)) {
            if (!checker.good(move->TransformItem1()) || !checker.good(move->TransformItem2())) { broken(entity); }
        } else if (const auto relation = as<StepRepr_ShapeRepresentationRelationship>(entity)) {
            if (relation->Rep1().IsNull() || relation->Rep2().IsNull()) { broken(entity); }
        } else if (const auto units = as<StepGeom_GeometricRepresentationContextAndGlobalUnitAssignedContext>(entity)) {
            if (!good_units(units->GlobalUnitAssignedContext())) { broken(entity); }
        } else if (const auto tolerance = as<StepGeom_GeomRepContextAndGlobUnitAssCtxAndGlobUncertaintyAssCtx>(entity)) {
            if (!good_units(tolerance->GlobalUnitAssignedContext())) { broken(entity); }
        } else if (const auto shape = as<StepShape_ShapeRepresentation>(entity)) {
            auto items = shape->Items();
            const auto dropped = items.IsNull() ? 0 : keep_good(items, [&](const auto& item) {
                const bool triangles = !item.IsNull() && (item->IsKind(STANDARD_TYPE(StepVisual_TessellatedFace)) ||
                                                          item->IsKind(STANDARD_TYPE(StepVisual_TessellatedSurfaceSet)));
                return !triangles || checker.good(item);
            });
            if (dropped && !items.IsNull()) {
                shape->SetItems(items);
                result.dropped_faces += dropped;
            }
            bool complete = !items.IsNull(); // no context: OCCT assumes millimetres
            for (int k = 1; complete && k <= shape->NbItems(); ++k) {
                const auto item = shape->ItemsValue(k); // bodies are checked on their own
                complete = !item.IsNull() && (!item->IsKind(STANDARD_TYPE(StepGeom_Placement)) || checker.good(item));
            }
            if (!complete) { broken(entity); }
        } else if (const auto style = as<StepVisual_StyledItem>(entity)) {
            if (!good_style(style)) { // real files have such styles too: lose this one, keep the others
                style->SetStyles(new NCollection_HArray1<Handle<StepVisual_PresentationStyleAssignment>>());
                result.styles_dropped = true;
            }
        } else if (const auto color = as<StepVisual_PreDefinedColour>(entity)) {
            const auto item = color->GetPreDefinedItem(); // OCCT compares its name with red, green, ...
            if (item.IsNull() || item->Name().IsNull()) { result.colors_damaged = true; }
        } else if (const auto use = as<StepBasic_ProductDefinitionRelationship>(entity)) {
            if (use->HasDescription() && use->Description().IsNull()) { // OCCT names the part after it, unchecked
                use->SetDescription(new TCollection_HAsciiString(""));
            }
        } else if (const auto hidden = as<StepVisual_Invisibility>(entity)) {
            if (hidden->InvisibleItems().IsNull()) { result.colors_damaged = true; } // read together with the colours
        }
    }
    return result;
}

std::vector<PartFaces> expected_faces(const Handle<Interface_InterfaceModel>& model) {
    ShapeLinks links = shape_links(model);
    auto& tied = links.tied;
    auto& roots = links.roots;
    if (roots.empty()) { // a bare model without product data
        for (const auto& shape : links.all) { roots.emplace_back(Handle<Standard_Transient>(), shape); }
    }
    std::vector<PartFaces> result;
    std::set<const Standard_Transient*> counted; // faces used by two parts count once
    for (const auto& root : roots) {
        PartFaces part;
        part.product = root.first;
        std::vector<Shape> open{root.second};
        std::set<const Standard_Transient*> seen{root.second.get()};
        const auto shell = [&](const Handle<StepShape_ConnectedFaceSet>& value) {
            const auto oriented = as<StepShape_OrientedClosedShell>(value);
            const auto faces = oriented.IsNull() ? value : Handle<StepShape_ConnectedFaceSet>(oriented->ClosedShellElement());
            if (faces.IsNull() || faces->CfsFaces().IsNull()) { return; }
            for (int i = 1; i <= faces->NbCfsFaces(); ++i) {
                const auto face = faces->CfsFacesValue(i);
                if (!face.IsNull() && counted.insert(face.get()).second) { part.faces.push_back(face); }
            }
        };
        while (!open.empty()) {
            const Shape shape = open.back();
            open.pop_back();
            for (const auto& other : tied[shape.get()]) {
                if (seen.insert(other.get()).second) { open.push_back(other); }
            }
            for (int i = 1; !shape->Items().IsNull() && i <= shape->NbItems(); ++i) {
                const auto item = shape->ItemsValue(i);
                if (const auto mapped = as<StepRepr_MappedItem>(item)) {
                    const auto source = mapped->MappingSource().IsNull() ? Shape() : mapped->MappingSource()->MappedRepresentation();
                    if (!source.IsNull() && seen.insert(source.get()).second) { open.push_back(source); }
                } else if (const auto body = as<StepShape_ManifoldSolidBrep>(item)) {
                    shell(body->Outer());
                    const auto hollow = as<StepShape_BrepWithVoids>(item);
                    for (int k = 1; !hollow.IsNull() && k <= hollow->NbVoids(); ++k) { shell(hollow->VoidsValue(k)); }
                } else if (const auto shells = as<StepShape_ShellBasedSurfaceModel>(item)) {
                    for (int k = 1; k <= shells->NbSbsmBoundary(); ++k) {
                        shell(as<StepShape_ConnectedFaceSet>(shells->SbsmBoundaryValue(k).Value()));
                    }
                } else if (const auto sets = as<StepShape_FaceBasedSurfaceModel>(item)) {
                    const auto list = sets->FbsmFaces();
                    for (int k = 1; !list.IsNull() && k <= list->Length(); ++k) { shell(list->Value(k)); }
                }
            }
        }
        if (!part.faces.empty()) { result.push_back(std::move(part)); }
    }
    return result;
}

} // namespace step_scene
