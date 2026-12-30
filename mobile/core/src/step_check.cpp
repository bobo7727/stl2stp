#include "step_check.hpp"

#include <NCollection_HArray1.hxx>
#include <NCollection_HArray2.hxx>
#include <Standard_Transient.hxx>
#include <StepBasic_ConversionBasedUnit.hxx>
#include <StepBasic_NamedUnit.hxx>
#include <StepData_StepModel.hxx>
#include <StepDimTol_GeometricTolerance.hxx>
#include <StepGeom_Axis1Placement.hxx>
#include <StepGeom_Axis2Placement2d.hxx>
#include <StepGeom_Axis2Placement3d.hxx>
#include <StepGeom_BSplineCurveWithKnots.hxx>
#include <StepGeom_BSplineCurveWithKnotsAndRationalBSplineCurve.hxx>
#include <StepGeom_BSplineSurfaceWithKnots.hxx>
#include <StepGeom_BSplineSurfaceWithKnotsAndRationalBSplineSurface.hxx>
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
#include <StepGeom_RectangularTrimmedSurface.hxx>
#include <StepGeom_SeamCurve.hxx>
#include <StepGeom_SphericalSurface.hxx>
#include <StepGeom_SurfaceCurve.hxx>
#include <StepGeom_SurfaceOfLinearExtrusion.hxx>
#include <StepGeom_SurfaceOfRevolution.hxx>
#include <StepGeom_SurfaceReplica.hxx>
#include <StepGeom_ToroidalSurface.hxx>
#include <StepGeom_TrimmedCurve.hxx>
#include <StepGeom_Vector.hxx>
#include <StepRepr_DefinitionalRepresentation.hxx>
#include <StepRepr_GlobalUnitAssignedContext.hxx>
#include <StepRepr_ItemDefinedTransformation.hxx>
#include <StepRepr_ShapeRepresentationRelationship.hxx>
#include <StepShape_BrepWithVoids.hxx>
#include <StepShape_ConnectedFaceSet.hxx>
#include <StepShape_EdgeCurve.hxx>
#include <StepShape_EdgeLoop.hxx>
#include <StepShape_FaceBound.hxx>
#include <StepShape_FaceSurface.hxx>
#include <StepShape_GeometricSet.hxx>
#include <StepShape_GeometricSetSelect.hxx>
#include <StepShape_ManifoldSolidBrep.hxx>
#include <StepShape_OrientedClosedShell.hxx>
#include <StepShape_OrientedEdge.hxx>
#include <StepShape_OrientedFace.hxx>
#include <StepShape_PolyLoop.hxx>
#include <StepShape_ShapeRepresentation.hxx>
#include <StepShape_Shell.hxx>
#include <StepShape_ShellBasedSurfaceModel.hxx>
#include <StepShape_VertexLoop.hxx>
#include <StepShape_VertexPoint.hxx>
#include <StepVisual_AnnotationOccurrence.hxx>
#include <StepVisual_DraughtingCallout.hxx>
#include <StepVisual_Invisibility.hxx>
#include <StepVisual_PresentationStyleAssignment.hxx>
#include <StepVisual_StyledItem.hxx>
#include <StepVisual_SurfaceSideStyle.hxx>
#include <StepVisual_SurfaceStyleUsage.hxx>

#include <cmath>
#include <unordered_map>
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

    // Poles + degree + 1 = sum of multiplicities for open curves; periodic files may differ, so
    // only reject what makes OCCT read outside its arrays.
    static bool knots(const Handle<NCollection_HArray1<int>>& counts, const Handle<NCollection_HArray1<double>>& values,
                      int degree) {
        if (counts.IsNull() || values.IsNull() || counts->Length() != values->Length() || values->Length() < 2 ||
            degree < 1 || degree > 100) {
            return false;
        }
        for (int i = 1; i <= values->Length(); ++i) {
            const int count = counts->Value(counts->Lower() + i - 1);
            if (count < 1 || count > degree + 1 || !(std::abs(values->Value(values->Lower() + i - 1)) < 1e9)) { return false; }
        }
        return true;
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
            if (!all(spline->ControlPointsList()) || spline->NbControlPointsList() < 2) { return false; }
            const auto rational = as<StepGeom_BSplineCurveWithKnotsAndRationalBSplineCurve>(value);
            if (!rational.IsNull()) {
                const auto weights = rational->WeightsData();
                if (weights.IsNull()) { return false; }
                for (int i = weights->Lower(); i <= weights->Upper(); ++i) {
                    if (!weight(weights->Value(i))) { return false; }
                }
                return !rational->BSplineCurveWithKnots().IsNull() && !rational->RationalBSplineCurve().IsNull() &&
                       rational->NbWeightsData() == spline->NbControlPointsList() &&
                       knots(rational->KnotMultiplicities(), rational->Knots(), spline->Degree());
            }
            const auto plain = as<StepGeom_BSplineCurveWithKnots>(value);
            return plain.IsNull() || knots(plain->KnotMultiplicities(), plain->Knots(), spline->Degree());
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
            const auto poles = spline->ControlPointsList();
            if (poles.IsNull() || poles->ColLength() < 2 || poles->RowLength() < 2) { return false; }
            for (int i = poles->LowerRow(); i <= poles->UpperRow(); ++i) {
                for (int j = poles->LowerCol(); j <= poles->UpperCol(); ++j) {
                    if (!good(poles->Value(i, j))) { return false; }
                }
            }
            const auto rational = as<StepGeom_BSplineSurfaceWithKnotsAndRationalBSplineSurface>(value);
            if (!rational.IsNull()) {
                const auto weights = rational->WeightsData();
                if (weights.IsNull()) { return false; }
                for (int i = weights->LowerRow(); i <= weights->UpperRow(); ++i) {
                    for (int j = weights->LowerCol(); j <= weights->UpperCol(); ++j) {
                        if (!weight(weights->Value(i, j))) { return false; }
                    }
                }
                return !rational->BSplineSurfaceWithKnots().IsNull() && !rational->RationalBSplineSurface().IsNull() &&
                       weights->ColLength() == poles->ColLength() &&
                       weights->RowLength() == poles->RowLength() &&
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
            return corner(edge->EdgeStart()) && corner(edge->EdgeEnd()) &&
                   (with_curve.IsNull() || good(with_curve->EdgeGeometry()));
        }
        if (const auto vertex = as<StepShape_VertexPoint>(entity)) { return in_space(vertex->VertexGeometry()); }
        if (const auto loop = as<StepShape_VertexLoop>(entity)) { return corner(loop->LoopVertex()); }
        if (const auto loop = as<StepShape_PolyLoop>(entity)) { return all(loop->Polygon()); }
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

} // namespace

CheckResult check_model(const Handle<Interface_InterfaceModel>& model) {
    CheckResult result;
    const auto step = as<StepData_StepModel>(model);
    Checker checker(model);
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
            bool complete = !shape->Items().IsNull(); // no context: OCCT assumes millimetres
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
        } else if (const auto hidden = as<StepVisual_Invisibility>(entity)) {
            if (hidden->InvisibleItems().IsNull()) { result.colors_damaged = true; } // read together with the colours
        }
    }
    return result;
}

} // namespace step_scene
