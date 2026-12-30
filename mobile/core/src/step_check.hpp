// OCCT 8.0.1 converts STEP entities without checking for missing references or wrong numbers, and either
// can kill the process. This checks, after parsing, the fields that the conversion will follow.
#ifndef STL2STP_STEP_CHECK_HPP
#define STL2STP_STEP_CHECK_HPP

#include <Interface_InterfaceModel.hxx>

#include <cstdint>
#include <string>
#include <vector>

namespace step_scene {

struct CheckResult {
    std::uint64_t faces = 0;          // CAD faces in the file
    std::uint64_t dropped_faces = 0;  // taken out of their body because their data is damaged
    bool annotations = false;         // dimensions, tolerances or notes
    bool styles_dropped = false;      // some colours are damaged and were taken out
    bool colors_damaged = false;      // reading colours would not be safe
    std::uint32_t external_files = 0; // other files this one refers to for parts; they are never opened
    int assembly_depth = 0;           // levels, more than 200 for an assembly that contains itself
    double assembly_uses = 0;         // parts and sub-assemblies, every use counted
    std::string structure;            // not empty: damage that cannot be worked around
};

CheckResult check_model(const occ::handle<Interface_InterfaceModel>& model);

// The faces of one product that OCCT should have converted. Every face is listed once.
struct PartFaces {
    occ::handle<Standard_Transient> product; // null in a file without product data
    std::vector<occ::handle<Standard_Transient>> faces;
};
std::vector<PartFaces> expected_faces(const occ::handle<Interface_InterfaceModel>& model);

} // namespace step_scene
#endif
