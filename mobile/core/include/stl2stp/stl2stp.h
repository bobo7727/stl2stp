#ifndef STL2STP_H
#define STL2STP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct stl2stp_handle stl2stp_handle;

typedef enum stl2stp_status {
    STL2STP_OK = 0,
    STL2STP_WARNING_PARTIAL = 1,
    STL2STP_WARNING_TARGET_NOT_REACHED = 2,
    /* Appended in core/fixes (values are stable; never renumber). */
    STL2STP_WARNING_NOT_SOLID = 3,          /* open/non-closable input: written as shell(s)/surfaces, no solid */
    STL2STP_WARNING_REPAIRED = 4,           /* output is valid but input was repaired (see stl2stp_last_error) */
    STL2STP_WARNING_METADATA_CHANGED = 5,   /* IGES metadata was not ASCII and was rewritten to ASCII */
    STL2STP_ERROR_ARGUMENT = -1,
    STL2STP_ERROR_IO = -2,
    STL2STP_ERROR_FORMAT = -3,
    STL2STP_ERROR_EMPTY = -4,
    STL2STP_ERROR_CANCELLED = -5,
    STL2STP_ERROR_OCCT = -6,
    STL2STP_ERROR_MEMORY = -7,
    STL2STP_ERROR_INTERNAL = -8,
    /* Appended for stl2stp_scene_*. */
    STL2STP_ERROR_TRUNCATED = -9,           /* the end of the file is missing */
    STL2STP_ERROR_TOO_LARGE = -10,          /* over max_file_bytes or max_triangles */
    STL2STP_ERROR_NOT_READY = -11,          /* ask again later: loading has not got that far */
    STL2STP_ERROR_BUSY = -12                /* a cancelled STEP load does not stop; only a new process helps */
} stl2stp_status;

typedef void (*stl2stp_progress_callback)(double fraction, void* user_data);
typedef int (*stl2stp_cancel_callback)(void* user_data);

typedef struct stl2stp_callbacks {
    stl2stp_progress_callback progress;
    stl2stp_cancel_callback cancelled;
    void* user_data;
} stl2stp_callbacks;

typedef struct stl2stp_mesh_stats {
    uint64_t vertices;
    uint64_t edges;
    uint64_t faces;
    double minimum[3];
    double maximum[3];
} stl2stp_mesh_stats;

typedef struct stl2stp_topology {
    uint64_t solids;
    uint64_t shells;
    uint64_t faces;
    uint64_t edges;
    uint64_t vertices;
} stl2stp_topology;

typedef enum stl2stp_mode
#ifdef __cplusplus
    : int32_t
#endif
{
    STL2STP_MODE_ORIGINAL = 0,
    STL2STP_MODE_SEWING = 1
} stl2stp_mode;

/* Always start from stl2stp_default_export_options() so fields appended in later versions get defaults. */
typedef struct stl2stp_export_options {
    double sewing_tolerance;
    int merge_coplanar;
    stl2stp_mode mode;
    const char* author;
    const char* organization;
    const char* product;
    const char* description;
    const char* timestamp;
    /* Appended in core/fixes. */
    double merge_angular_tolerance; /* radians, coplanar merge; default 1e-4, valid range (0, 0.1] */
    int strict_original;            /* 1 = legacy ORIGINAL output without validation/repair (may be invalid); default 0 */
    /* Appended in core/weld. ORIGINAL mode joins vertices closer than the weld tolerance (grid hash, O(n)),
       never joining two vertices of the same triangle. 0 = exact-coordinate joining as in the desktop
       original. Ignored when strict_original is set (legacy output is always exact). */
    int weld_vertices;              /* default 1 */
    double weld_tolerance;          /* model units; <= 0 = automatic: max(1e-6 x bbox diagonal, 2 x FLT_EPSILON x max|coordinate|) */
} stl2stp_export_options;

stl2stp_handle* stl2stp_create(void);
void stl2stp_destroy(stl2stp_handle* handle);
const char* stl2stp_last_error(const stl2stp_handle* handle);
stl2stp_export_options stl2stp_default_export_options(void);
stl2stp_status stl2stp_load_stl(stl2stp_handle* handle, const char* path,
                               const stl2stp_callbacks* callbacks);
stl2stp_status stl2stp_get_mesh_stats(stl2stp_handle* handle, stl2stp_mesh_stats* stats);
/* Joins near-coincident vertices of the loaded mesh in place (same rule and tolerance as the export weld;
   tolerance <= 0 = automatic). Call before stl2stp_simplify so QEM sees closed seams. Triangles that would
   collapse are never created; *merged (optional) receives the number of vertices joined. */
stl2stp_status stl2stp_weld_vertices(stl2stp_handle* handle, double tolerance, uint64_t* merged);
stl2stp_status stl2stp_simplify(stl2stp_handle* handle, uint64_t target_faces,
                               const stl2stp_callbacks* callbacks);
stl2stp_status stl2stp_save_stl(stl2stp_handle* handle, const char* path,
                               const stl2stp_callbacks* callbacks);
stl2stp_status stl2stp_export_step(stl2stp_handle* handle, const char* path,
                                 const stl2stp_export_options* options,
                                 const stl2stp_callbacks* callbacks,
                                 stl2stp_topology* topology);
stl2stp_status stl2stp_export_iges(stl2stp_handle* handle, const char* path,
                                 const stl2stp_export_options* options,
                                 const stl2stp_callbacks* callbacks,
                                 stl2stp_topology* topology);
stl2stp_status stl2stp_read_step(stl2stp_handle* handle, const char* path,
                               const stl2stp_callbacks* callbacks,
                               stl2stp_topology* topology);

/* ---- Viewing STEP files -------------------------------------------------------------------

   scene = create(); load() on a background thread; meanwhile get_info/get_node/get_mesh on any
   other thread to show progress and draw parts as they become ready; destroy().

   Threads. stl2stp_scene_load blocks until it has finished, and starts its own worker threads.
   Every other function returns at once and may be called from any thread, also during the load.
   A scene loads one file, once. STEP reading and STL conversion take turns: a load waits while
   another load or an export is using OCCT. OCCT cannot always be stopped: when a cancelled load has
   not let go after 20 seconds, both give up with STL2STP_ERROR_BUSY instead of waiting for ever.

   Memory. The scene owns everything it returns. Strings and arrays stay valid and unchanged until
   stl2stp_scene_destroy; do not free or modify them.

   Cancel. stl2stp_scene_cancel makes the load return STL2STP_ERROR_CANCELLED, usually within a
   second but only when OCCT reaches a point where it can stop. An app that must react at once
   calls stl2stp_scene_destroy: it is allowed during a load, cancels it, and the memory is freed when
   the load returns. "During" starts when get_info shows a stage after WAITING: a load that is still
   on its way to a background thread would use a destroyed scene, so wait for that or for the load to
   return. After destroy the other functions must not be called with that scene, and
   returned pointers are invalid.

   Results of a load. STL2STP_OK; STL2STP_WARNING_PARTIAL: usable, but faces, parts, colours or
   external files are missing (counted in stl2stp_scene_info); or an error, with a text in
   stl2stp_scene_error:
     ARGUMENT   null or empty argument, or the scene was already used
     IO         the file cannot be opened or read
     TRUNCATED  the file stops before its end marker
     FORMAT     not STEP, or damaged beyond use
     EMPTY      no surfaces to display; external_files_missing > 0 = they are in other files
     TOO_LARGE  over max_file_bytes or max_triangles, or an assembly of more than 200,000 parts
     BUSY       see Threads
     MEMORY     over max_memory_bytes, or out of memory
     CANCELLED  stl2stp_scene_cancel or stl2stp_scene_destroy
     OCCT       the geometry cannot be processed, or this build has no OCCT
   After an error, meshes that were already ready stay readable and the others are FAILED.

   Other files are never opened, even if this one refers to them.

   A damaged file can still crash or stall OCCT. Files are checked first and damaged faces are left
   out, but an app should remember which file it is opening, and offer to give up when `activity`
   in stl2stp_scene_info stops changing. */
typedef struct stl2stp_scene stl2stp_scene;

/* Always start from stl2stp_default_scene_options(). For the limits, 0 means none unless noted. */
typedef struct stl2stp_scene_options {
    double linear_deflection;  /* largest distance to the true surface, as a share of the model diagonal; default 5e-4 */
    double angular_deflection; /* radians; default 0.35 */
    uint64_t max_file_bytes;   /* default 0 */
    uint64_t max_memory_bytes; /* whole process; checked every 50 ms, so it can be exceeded briefly. Default 0:
                                  on iOS, current use plus 70% of what the system still allows; elsewhere none */
    uint64_t max_triangles;    /* triangles in memory, where repeated parts count once; default 0 */
    int32_t threads;           /* 1 to 16; default 4 or fewer, depending on the processor */
} stl2stp_scene_options;

typedef enum stl2stp_scene_stage {
    STL2STP_SCENE_WAITING = 0,
    STL2STP_SCENE_CHECKING = 1,
    STL2STP_SCENE_READING = 2,
    STL2STP_SCENE_CONVERTING = 3,
    STL2STP_SCENE_MESHING = 4, /* nodes are complete; meshes become ready one by one, in any order */
    STL2STP_SCENE_FINISHED = 5 /* also after an error */
} stl2stp_scene_stage;

typedef enum stl2stp_scene_state {
    STL2STP_SCENE_PENDING = 0,
    STL2STP_SCENE_READY = 1,
    STL2STP_SCENE_FAILED = 2 /* nothing of this part can be displayed */
} stl2stp_scene_state;

typedef struct stl2stp_scene_info {
    stl2stp_scene_stage stage;
    double progress;           /* 0 to 1, never goes back */
    uint64_t activity;         /* changes while OCCT is making progress */
    uint32_t nodes;            /* 0 before STL2STP_SCENE_MESHING */
    uint32_t meshes;
    uint32_t parts;            /* nodes that are parts, not assemblies */
    uint32_t parts_ready;
    uint32_t parts_failed;
    uint32_t parts_without_surfaces; /* only curves or points; not in the nodes, not counted as missing */
    uint32_t external_files_missing; /* other files with the shape of parts that have none here; never opened */
    uint64_t faces;            /* CAD faces in the file */
    uint64_t faces_missing;    /* damaged, or impossible to convert or mesh; repeated parts count once */
    uint64_t triangles;        /* in memory, repeated parts count once */
    uint64_t triangles_displayed;    /* repeated parts count every time */
    int32_t colors_missing;    /* 1 = some or all colours in the file are damaged and were not read */
    int32_t has_annotations;   /* 1 = the file has dimensions, tolerances or notes; they are not shown */
    int32_t has_curved_faces;  /* 1 = drawn with flat triangles, so the size below is approximate */
    int32_t has_bounds;
    double minimum[3];         /* mm; an estimate before STL2STP_SCENE_FINISHED */
    double maximum[3];
    const char* length_unit;   /* unit of the file in lower case, as OCCT names it: "millimetre", "inch", "metre"...;
                                  several are joined by "+"; "" = the file does not say, millimetres are assumed */
    const char* schema;        /* e.g. "AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }" */
    double seconds_check;      /* duration of each stage */
    double seconds_read;
    double seconds_convert;
    double seconds_mesh;
    double seconds_most;       /* from the start of the load until 90% of the bodies were meshed */
    uint64_t peak_memory_bytes; /* whole process during this load, sampled every 50 ms */
} stl2stp_scene_info;

typedef struct stl2stp_scene_node {
    const char* name;          /* UTF-8, may be empty */
    int32_t parent;            /* index of a node before this one, -1 = top level */
    int32_t mesh;              /* -1 = assembly */
    double transform[12];      /* 3 rows of 4: part coordinates to model coordinates, mm, parents included */
    uint8_t color[4];          /* RGBA, sRGB; neutral grey if has_color is 0 */
    int32_t has_color;
    stl2stp_scene_state state; /* READY for assemblies */
} stl2stp_scene_node;

typedef struct stl2stp_scene_range {
    uint8_t color[4];          /* RGBA, sRGB */
    int32_t use_node_color;    /* 1 = ignore color and use that of the node */
    uint32_t first_index;
    uint32_t index_count;
} stl2stp_scene_range;

typedef struct stl2stp_scene_mesh {
    const float* positions;    /* x y z per vertex, mm, part coordinates */
    const float* normals;
    uint32_t vertex_count;
    const uint32_t* indices;   /* 3 per triangle, counter-clockwise seen from outside */
    uint32_t index_count;
    const stl2stp_scene_range* ranges; /* cover all indices, one per colour */
    uint32_t range_count;
    const float* edge_positions; /* x y z per vertex, 2 vertices per line: edges of the CAD model */
    uint32_t edge_vertex_count;
    uint64_t faces;
    uint64_t faces_missing;
} stl2stp_scene_mesh;

stl2stp_scene_options stl2stp_default_scene_options(void);
stl2stp_scene* stl2stp_scene_create(void); /* NULL = out of memory, or a build without OCCT */
stl2stp_status stl2stp_scene_load(stl2stp_scene* scene, const char* path, const stl2stp_scene_options* options);
void stl2stp_scene_cancel(stl2stp_scene* scene);
void stl2stp_scene_destroy(stl2stp_scene* scene);
/* Text of the failed or partial load in English, "" before it returns. */
const char* stl2stp_scene_error(const stl2stp_scene* scene);
stl2stp_status stl2stp_scene_get_info(const stl2stp_scene* scene, stl2stp_scene_info* info);
/* NOT_READY before STL2STP_SCENE_MESHING. */
stl2stp_status stl2stp_scene_get_node(const stl2stp_scene* scene, uint32_t index, stl2stp_scene_node* node);
/* NOT_READY while pending. A failed part has no triangles. */
stl2stp_status stl2stp_scene_get_mesh(const stl2stp_scene* scene, uint32_t index, stl2stp_scene_mesh* mesh);

#ifdef __cplusplus
}
#endif

#endif
