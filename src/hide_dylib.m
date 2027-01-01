// Hide dylib from _dyld_image_count / _dyld_get_image_name / _dyld_get_image_vmaddr_slide
// Defeats simple Vanguard Mobile userland module enumeration.

#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <string.h>
#include "fishhook.h"
#include "hide_dylib.h"

static uint32_t g_hidden_count = 0;
static uint32_t g_hidden_idx[16];

static uint32_t (*orig_image_count)(void) = NULL;
static const char *(*orig_get_image_name)(uint32_t) = NULL;
static const struct mach_header *(*orig_get_image_header)(uint32_t) = NULL;
static intptr_t (*orig_get_image_vmaddr_slide)(uint32_t) = NULL;

static inline uint32_t map_index(uint32_t idx)
{
    uint32_t real = idx;
    for (uint32_t i = 0; i < g_hidden_count; i++) {
        if (real >= g_hidden_idx[i]) real++;
    }
    return real;
}

static uint32_t hook_image_count(void)
{
    uint32_t real = orig_image_count ? orig_image_count() : _dyld_image_count();
    return real - g_hidden_count;
}

static const char *hook_get_image_name(uint32_t idx)
{
    uint32_t real = map_index(idx);
    return orig_get_image_name ? orig_get_image_name(real) : _dyld_get_image_name(real);
}

static const struct mach_header *hook_get_image_header(uint32_t idx)
{
    uint32_t real = map_index(idx);
    return orig_get_image_header ? orig_get_image_header(real) : _dyld_get_image_header(real);
}

static intptr_t hook_get_image_vmaddr_slide(uint32_t idx)
{
    uint32_t real = map_index(idx);
    return orig_get_image_vmaddr_slide ? orig_get_image_vmaddr_slide(real) : _dyld_get_image_vmaddr_slide(real);
}

void VMHideDylibFromDyld(const char *hint)
{
    if (!hint) return;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n && g_hidden_count < 16; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, hint)) {
            g_hidden_idx[g_hidden_count++] = i;
        }
    }
    if (g_hidden_count == 0) return;

    struct rebinding r[] = {
        {"_dyld_image_count",            (void *)hook_image_count,            (void **)&orig_image_count},
        {"_dyld_get_image_name",         (void *)hook_get_image_name,         (void **)&orig_get_image_name},
        {"_dyld_get_image_header",       (void *)hook_get_image_header,       (void **)&orig_get_image_header},
        {"_dyld_get_image_vmaddr_slide", (void *)hook_get_image_vmaddr_slide, (void **)&orig_get_image_vmaddr_slide},
    };
    rebind_symbols(r, sizeof(r) / sizeof(r[0]));
}
