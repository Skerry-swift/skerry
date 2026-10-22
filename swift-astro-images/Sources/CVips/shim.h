// The few libvips calls swift-astro needs, as non-variadic functions Swift can call.
// libvips takes options as NULL-terminated variadic lists, which Swift cannot pass, so
// each call here fixes its options. Link flags come from pkg-config (`vips`).
#include <vips/vips.h>

#if VIPS_MAJOR_VERSION > 8 || (VIPS_MAJOR_VERSION == 8 && VIPS_MINOR_VERSION >= 15)
#define SA_VIPS_NO_METADATA "keep", VIPS_FOREIGN_KEEP_NONE
#else
#define SA_VIPS_NO_METADATA "strip", TRUE
#endif

/// Starts libvips once per process. swift-astro runs one image per task across cores, so
/// libvips' own thread pool is limited to one thread per image, and its operation cache,
/// which only helps repeated identical calls, is off.
static inline int sa_vips_init(void) {
    if (VIPS_INIT("swift-astro")) return -1;
    vips_concurrency_set(1);
    vips_cache_set_max(0);
    return 0;
}

static inline const char *sa_vips_version(void) { return vips_version_string(); }

/// Copies and clears libvips' error buffer.
static inline char *sa_vips_take_error(void) {
    char *message = g_strdup(vips_error_buffer());
    vips_error_clear();
    return message;
}

static inline void sa_vips_free(void *pointer) { g_free(pointer); }

/// Width and height after EXIF orientation, reading only the header.
static inline int sa_vips_dimensions(const char *path, int *width, int *height) {
    VipsImage *image = vips_image_new_from_file(path, NULL);
    if (!image) return -1;
    int w = vips_image_get_width(image), h = vips_image_get_height(image);
    int orientation = vips_image_get_orientation(image);
    if (orientation >= 5 && orientation <= 8) { int t = w; w = h; h = t; }
    *width = w;
    *height = h;
    g_object_unref(image);
    return 0;
}

/// Decodes `path` shrunk (never enlarged) to `width` pixels wide, auto-rotated, and held
/// in memory so several encodes reuse one decode.
static inline VipsImage *sa_vips_resize(const char *path, int width) {
    VipsImage *thumbnail = NULL;
    if (vips_thumbnail(path, &thumbnail, width, "height", VIPS_MAX_COORD, "size", VIPS_SIZE_DOWN, NULL)) return NULL;
    VipsImage *memory = vips_image_copy_memory(thumbnail);
    g_object_unref(thumbnail);
    return memory;
}

static inline void sa_vips_release(VipsImage *image) { g_object_unref(image); }

static inline int sa_vips_save_avif(VipsImage *image, const char *path, int quality, int effort) {
    return vips_heifsave(image, path, "Q", quality, "compression", VIPS_FOREIGN_HEIF_COMPRESSION_AV1,
                         "effort", effort, SA_VIPS_NO_METADATA, NULL);
}

static inline int sa_vips_save_webp(VipsImage *image, const char *path, int quality) {
    return vips_webpsave(image, path, "Q", quality, SA_VIPS_NO_METADATA, NULL);
}

/// Progressive, Huffman-optimized JPEG; transparency is flattened onto white.
static inline int sa_vips_save_jpeg(VipsImage *image, const char *path, int quality) {
    if (vips_image_hasalpha(image)) {
        VipsImage *flat = NULL;
        VipsArrayDouble *white = vips_array_double_newv(1, 255.0);
        int failed = vips_flatten(image, &flat, "background", white, NULL);
        vips_area_unref(VIPS_AREA(white));
        if (failed) return -1;
        int result = vips_jpegsave(flat, path, "Q", quality, "interlace", TRUE, "optimize_coding", TRUE, SA_VIPS_NO_METADATA, NULL);
        g_object_unref(flat);
        return result;
    }
    return vips_jpegsave(image, path, "Q", quality, "interlace", TRUE, "optimize_coding", TRUE, SA_VIPS_NO_METADATA, NULL);
}

static inline int sa_vips_save_png(VipsImage *image, const char *path) {
    return vips_pngsave(image, path, SA_VIPS_NO_METADATA, NULL);
}
