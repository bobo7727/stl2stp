#include "internal.hpp"

namespace {

stl2stp_status unavailable(stl2stp_handle* handle) {
    return stl2stp::protect(handle, []() -> stl2stp_status {
        throw stl2stp::Error(STL2STP_ERROR_OCCT, "This mesh-only build has no OCCT exchange support");
    });
}

}

extern "C" {

stl2stp_status stl2stp_export_step(stl2stp_handle* handle, const char*,
                                 const stl2stp_export_options*, const stl2stp_callbacks*, stl2stp_topology*) {
    return unavailable(handle);
}

stl2stp_status stl2stp_export_iges(stl2stp_handle* handle, const char*,
                                 const stl2stp_export_options*, const stl2stp_callbacks*, stl2stp_topology*) {
    return unavailable(handle);
}

stl2stp_status stl2stp_read_step(stl2stp_handle* handle, const char*, const stl2stp_callbacks*, stl2stp_topology*) {
    return unavailable(handle);
}

stl2stp_scene_options stl2stp_default_scene_options(void) { return {5e-4, 0.35, 0, 0, 0, 1}; }
stl2stp_scene* stl2stp_scene_create(void) { return nullptr; }
stl2stp_status stl2stp_scene_load(stl2stp_scene*, const char*, const stl2stp_scene_options*) { return STL2STP_ERROR_OCCT; }
void stl2stp_scene_cancel(stl2stp_scene*) {}
void stl2stp_scene_destroy(stl2stp_scene*) {}
const char* stl2stp_scene_error(const stl2stp_scene*) { return "This mesh-only build has no OCCT exchange support"; }
stl2stp_status stl2stp_scene_get_info(const stl2stp_scene*, stl2stp_scene_info*) { return STL2STP_ERROR_OCCT; }
stl2stp_status stl2stp_scene_get_node(const stl2stp_scene*, uint32_t, stl2stp_scene_node*) { return STL2STP_ERROR_OCCT; }
stl2stp_status stl2stp_scene_get_mesh(const stl2stp_scene*, uint32_t, stl2stp_scene_mesh*) { return STL2STP_ERROR_OCCT; }

}
