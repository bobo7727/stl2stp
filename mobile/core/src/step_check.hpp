// OCCT 8.0.1 converts STEP entities without checking for missing references, and a missing one
// kills the process. This checks, after parsing, every field that the conversion will follow.
#ifndef STL2STP_STEP_CHECK_HPP
#define STL2STP_STEP_CHECK_HPP

#include <Interface_InterfaceModel.hxx>

#include <cstdint>
#include <string>

namespace step_scene {

struct CheckResult {
    std::uint64_t faces = 0;          // CAD faces in the file
    std::uint64_t dropped_faces = 0;  // taken out of their body because their data is damaged
    bool annotations = false;         // dimensions, tolerances or notes
    bool styles_dropped = false;      // some colours are damaged and were taken out
    bool colors_damaged = false;      // reading colours would not be safe
    std::string structure;            // not empty: damage that cannot be worked around
};

CheckResult check_model(const occ::handle<Interface_InterfaceModel>& model);

} // namespace step_scene
#endif
