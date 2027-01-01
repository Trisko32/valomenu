// In-process UE4 reader for Valorant Mobile CN (CodeV).
// No cross-process memory calls — we're inside the target, we deref directly.
// Signal-handler guarded reads avoid crashing the game on stale pointers.

#import <Foundation/Foundation.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <pthread.h>
#include <math.h>
#include <string.h>
#include "config.h"
#include "ue4_reader.h"

static uint64_t g_imageBase = 0;
static uint64_t g_gengine_slot = 0;
static float g_vpW = 1920, g_vpH = 1080;

static VMEntity g_entities[VM_MAX_PLAYERS];
static int g_entityCount = 0;
static VMCamera g_camera = {0};
static VMReaderStats g_stats = {0};
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

VMReaderStats VMReaderLastStats(void) {
    pthread_mutex_lock(&g_lock);
    VMReaderStats s = g_stats;
    pthread_mutex_unlock(&g_lock);
    return s;
}

// Safe memory reads via Mach. Never crashes on bad pointer — returns failure.
// We DO NOT install signal handlers (would trample CrashSight/FanJi crash hooks
// and destabilize the process).
static inline int vm_safe_read(uint64_t addr, void *dst, size_t len) {
    if (!addr) return -1;
    vm_size_t out = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(),
                                          (vm_address_t)addr,
                                          (vm_size_t)len,
                                          (vm_address_t)(uintptr_t)dst,
                                          &out);
    return (kr == KERN_SUCCESS && out == len) ? 0 : -1;
}

static inline uint64_t vm_read64(uint64_t a) {
    uint64_t v = 0;
    if (vm_safe_read(a, &v, 8) != 0) return 0;
    return v;
}

static inline uint32_t vm_read32(uint64_t a) {
    uint32_t v = 0;
    if (vm_safe_read(a, &v, 4) != 0) return 0;
    return v;
}

static inline float vm_readf(uint64_t a) {
    uint32_t u = vm_read32(a);
    float f; memcpy(&f, &u, 4); return f;
}

static inline void vm_read_bytes(uint64_t a, void *dst, size_t n) {
    if (vm_safe_read(a, dst, n) != 0) memset(dst, 0, n);
}

static inline VMVec3 vm_read_vec3(uint64_t a) {
    VMVec3 v = {0};
    vm_safe_read(a, &v, 12);
    return v;
}

static inline VMRot vm_read_rot(uint64_t a) {
    VMRot r = {0};
    vm_safe_read(a, &r, 12);
    return r;
}

static uint64_t vm_find_image_base(void) {
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *slash = strrchr(name, '/');
        const char *leaf = slash ? slash + 1 : name;
        if (strcmp(leaf, VM_TARGET_BINARY) == 0) {
            return (uint64_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

BOOL VMReaderInit(void) {
    g_imageBase = vm_find_image_base();
    return g_imageBase != 0;
}

// UObject heap on iOS arm64 typically starts at 0x200000000+.
// Pointers in image range (0x100...) are class metadata, not live UObjects.
static inline BOOL vm_ptr_valid(uint64_t p) {
    return p > 0x100000000ULL && p < 0x0000800000000000ULL;
}

static inline BOOL vm_ptr_is_uobject(uint64_t p) {
    return p > 0x200000000ULL && p < 0x0000800000000000ULL;
}

// UObject vtable pointer must live in the main image's __DATA_CONST / __TEXT.
static inline BOOL vm_vtable_in_image(uint64_t ptr) {
    uint64_t vt = vm_read64(ptr);
    return vt >= g_imageBase && vt < g_imageBase + 0x0c000000ULL;
}

static BOOL vm_verify_engine_chain(uint64_t enginePtr) {
    if (!vm_ptr_is_uobject(enginePtr)) return NO;
    if (!vm_vtable_in_image(enginePtr)) return NO;

    uint64_t viewport = vm_read64(enginePtr + VM_OFF_UENGINE_GAMEVIEWPORT);
    if (!vm_ptr_is_uobject(viewport)) return NO;
    if (!vm_vtable_in_image(viewport)) return NO;

    uint64_t world = vm_read64(viewport + VM_OFF_GAMEVIEWPORT_WORLD);
    if (!vm_ptr_is_uobject(world)) return NO;
    if (!vm_vtable_in_image(world)) return NO;

    uint64_t level = vm_read64(world + VM_OFF_UWORLD_PERSISTENT_LEVEL);
    if (!vm_ptr_is_uobject(level)) return NO;
    if (!vm_vtable_in_image(level)) return NO;

    uint64_t actorsData = vm_read64(level + VM_OFF_LEVEL_ACTORS);
    if (!vm_ptr_is_uobject(actorsData)) return NO;
    uint32_t actorsCount = vm_read32(level + VM_OFF_LEVEL_ACTORS + 8);
    // Real worlds have many actors — tighter bound rules out metadata tables.
    if (actorsCount < 5 || actorsCount > 200000) return NO;

    uint64_t gi = vm_read64(world + VM_OFF_UWORLD_OWNING_GAME_INSTANCE);
    if (vm_ptr_is_uobject(gi)) {
        if (!vm_vtable_in_image(gi)) return NO;
        uint32_t lpn = vm_read32(gi + VM_OFF_GAMEINSTANCE_LOCAL_PLAYERS + 8);
        if (lpn > 8) return NO;
    }
    return YES;
}

// Bulk scan: reads 256KB chunks and checks every 8-byte slot — >1000x faster
// than per-slot syscalls. Matches washou-esp's proven scan pattern.
static uint64_t vm_scan_engine_region(uint64_t start, uint64_t end) {
    static uint8_t buf[0x40000];  // 256KB
    int cands = 0;
    for (uint64_t a = start; a < end; ) {
        uint64_t chunk = end - a;
        if (chunk > sizeof(buf)) chunk = sizeof(buf);
        if (vm_safe_read(a, buf, (size_t)chunk) != 0) {
            // Page-by-page fallback for unmapped ranges
            for (uint64_t pg = a; pg < a + chunk; pg += 0x4000) {
                if (vm_safe_read(pg, buf, 0x4000) != 0) continue;
                for (size_t off = 0; off + 8 <= 0x4000; off += 8) {
                    uint64_t v; memcpy(&v, buf + off, 8);
                    if (!vm_ptr_valid(v)) continue;
                    if (++cands > 30000) return 0;
                    if (vm_verify_engine_chain(v)) return pg + off;
                }
            }
            a += chunk;
            continue;
        }
        for (size_t off = 0; off + 8 <= chunk; off += 8) {
            uint64_t v; memcpy(&v, buf + off, 8);
            if (!vm_ptr_valid(v)) continue;
            if (++cands > 30000) return 0;
            if (vm_verify_engine_chain(v)) return a + off;
        }
        a += chunk;
    }
    return 0;
}

BOOL VMReaderLocate(void) {
    if (!g_imageBase) g_imageBase = vm_find_image_base();
    if (!g_imageBase) return NO;

    // 1. v1.25 baseline hint
    uint64_t hintSlot = g_imageBase + VM_GENGINE_HINT;
    if (vm_verify_engine_chain(vm_read64(hintSlot))) {
        g_gengine_slot = hintSlot;
        return YES;
    }

    // 2. 64MB window in standard __DATA range
    uint64_t slot = vm_scan_engine_region(g_imageBase + 0x08000000ULL,
                                          g_imageBase + 0x0C000000ULL);
    // 3. 256MB window fallback
    if (!slot) {
        slot = vm_scan_engine_region(g_imageBase + 0x04000000ULL,
                                     g_imageBase + 0x14000000ULL);
    }
    if (!slot) return NO;
    g_gengine_slot = slot;
    return YES;
}

void VMReaderSetViewport(float w, float h) {
    g_vpW = w > 0 ? w : 1;
    g_vpH = h > 0 ? h : 1;
}

static inline void vm_name_from_fname(uint64_t fname_ptr, char *out, size_t cap) {
    out[0] = 0;
    (void)fname_ptr; (void)cap;
}

static BOOL vm_world_to_screen(VMVec3 world, VMCamera cam, float *sx, float *sy) {
    float cp = cosf(cam.rotation.pitch * (float)M_PI / 180.0f);
    float sp = sinf(cam.rotation.pitch * (float)M_PI / 180.0f);
    float cy = cosf(cam.rotation.yaw   * (float)M_PI / 180.0f);
    float sy_ = sinf(cam.rotation.yaw   * (float)M_PI / 180.0f);
    float cr = cosf(cam.rotation.roll  * (float)M_PI / 180.0f);
    float sr = sinf(cam.rotation.roll  * (float)M_PI / 180.0f);

    float fwd[3]   = {  cp * cy,          cp * sy_,          sp };
    float right[3] = { -sr*sp*cy - cr*sy_, -sr*sp*sy_ + cr*cy, sr*cp };
    float up[3]    = { -cr*sp*cy + sr*sy_, -cr*sp*sy_ - sr*cy, cr*cp };

    float d[3] = {
        world.x - cam.location.x,
        world.y - cam.location.y,
        world.z - cam.location.z
    };

    float vx = d[0]*fwd[0]   + d[1]*fwd[1]   + d[2]*fwd[2];
    float vy = d[0]*right[0] + d[1]*right[1] + d[2]*right[2];
    float vz = d[0]*up[0]    + d[1]*up[1]    + d[2]*up[2];

    if (vx < 1.0f) return NO;

    float fovScale = tanf((cam.fov * 0.5f) * (float)M_PI / 180.0f);
    float cx = g_vpW * 0.5f;
    float cy2 = g_vpH * 0.5f;
    *sx = cx + vy / (vx * fovScale) * cx;
    *sy = cy2 - vz / (vx * fovScale) * cx;
    return YES;
}

int VMReaderTick(void) {
    if (!g_gengine_slot && !VMReaderLocate()) return -1;

    uint64_t engine = vm_read64(g_gengine_slot);
    if (!engine) return -2;

    uint64_t viewport = vm_read64(engine + VM_OFF_UENGINE_GAMEVIEWPORT);
    if (!viewport) return -3;

    uint64_t world = vm_read64(viewport + VM_OFF_GAMEVIEWPORT_WORLD);
    if (!world) return -4;

    uint64_t gameInstance = vm_read64(world + VM_OFF_UWORLD_OWNING_GAME_INSTANCE);
    uint64_t localPlayers = gameInstance ? vm_read64(gameInstance + VM_OFF_GAMEINSTANCE_LOCAL_PLAYERS) : 0;
    uint64_t localPlayer  = localPlayers ? vm_read64(localPlayers) : 0;
    uint64_t pc           = localPlayer ? vm_read64(localPlayer + VM_OFF_LOCALPLAYER_PLAYERCONTROLLER) : 0;
    uint64_t camMgr       = pc ? vm_read64(pc + VM_OFF_PC_PLAYER_CAMERA_MANAGER) : 0;
    uint64_t myPawn       = pc ? vm_read64(pc + VM_OFF_PC_ACKNOWLEDGED_PAWN) : 0;
    uint64_t myPlayerState = myPawn ? vm_read64(myPawn + VM_OFF_PAWN_PLAYER_STATE) : 0;
    uint32_t myCamp = 0;
    if (myPlayerState) myCamp = vm_read32(myPlayerState + VM_OFF_ASG_PLAYERSTATE_CAMPID);

    VMCamera cam = {0};
    if (camMgr) {
        uint64_t cache = camMgr + VM_OFF_CAMMGR_CAMERA_CACHE_PRIVATE;
        uint64_t pov = cache + 0x10;
        cam.location = vm_read_vec3(pov + VM_OFF_POV_LOCATION);
        cam.rotation = vm_read_rot(pov + VM_OFF_POV_ROTATION);
        cam.fov = vm_readf(pov + VM_OFF_POV_FOV);
        if (cam.fov < 30.0f || cam.fov > 140.0f) cam.fov = 90.0f;
        cam.valid = 1;
    }

    uint64_t persistentLevel = vm_read64(world + VM_OFF_UWORLD_PERSISTENT_LEVEL);
    if (!persistentLevel) return -5;
    uint64_t actorsArr = persistentLevel + VM_OFF_LEVEL_ACTORS;
    uint64_t actorsData = vm_read64(actorsArr);
    uint32_t actorsCount = vm_read32(actorsArr + 8);
    if (actorsCount > VM_MAX_ACTORS) actorsCount = VM_MAX_ACTORS;

    VMEntity tmp[VM_MAX_PLAYERS];
    int out = 0;
    int cntPS = 0, cntRoot = 0, cntOS = 0;

    for (uint32_t i = 0; i < actorsCount && out < VM_MAX_PLAYERS; i++) {
        uint64_t actor = vm_read64(actorsData + i * 8);
        if (!actor || actor == myPawn) continue;

        uint64_t psptr = vm_read64(actor + VM_OFF_PAWN_PLAYER_STATE);
        if (!psptr) continue;  // non-pawn actor (props, etc.)
        cntPS++;

        uint32_t camp = vm_read32(psptr + VM_OFF_ASG_PLAYERSTATE_CAMPID);
        (void)myCamp; (void)camp;  // team filter disabled

        uint64_t root = vm_read64(actor + VM_OFF_ACTOR_ROOT_COMPONENT);
        if (!root) continue;
        cntRoot++;

        VMVec3 pos = vm_read_vec3(root + VM_OFF_SCENECOMP_CTW + 0x30);
        if (pos.x == 0 && pos.y == 0 && pos.z == 0) continue;

        uint64_t asc = vm_read64(actor + VM_OFF_ASG_ASC);
        float hp = 100, hpmax = 100;
        if (asc) {
            uint64_t basic = vm_read64(asc + VM_OFF_ASC_ATTR_BASIC);
            if (basic) {
                hp    = vm_readf(basic + VM_OFF_BASIC_HEALTH);
                hpmax = vm_readf(basic + VM_OFF_BASIC_HEALTH_MAX);
                if (hpmax <= 0) hpmax = 100;
                if (hp > hpmax) hp = hpmax;
                if (hp < 0) hp = 0;
            }
        }

        VMEntity *e = &tmp[out];
        memset(e, 0, sizeof(*e));
        e->valid = 1;
        e->team = (int)camp;
        e->world = pos;
        e->health = hp;
        e->maxHealth = hpmax;

        float dx = pos.x - cam.location.x;
        float dy = pos.y - cam.location.y;
        float dz = pos.z - cam.location.z;
        e->distance = sqrtf(dx*dx + dy*dy + dz*dz) / 100.0f;

        if (cam.valid) {
            float hx, hy;
            VMVec3 head = pos; head.z += 180.0f;
            VMVec3 feet = pos; feet.z -= 10.0f;
            float fx, fy;
            if (vm_world_to_screen(head, cam, &hx, &hy) &&
                vm_world_to_screen(feet, cam, &fx, &fy)) {
                e->onScreen = 1;
                cntOS++;
                float w = fabsf(fy - hy) * 0.35f;
                e->boxTopX = hx - w * 0.5f;
                e->boxTopY = hy;
                e->boxBottomX = fx + w * 0.5f;
                e->boxBottomY = fy;
            }
        }
        out++;
    }

    pthread_mutex_lock(&g_lock);
    memcpy(g_entities, tmp, sizeof(VMEntity) * out);
    g_entityCount = out;
    g_camera = cam;
    g_stats.totalActors = (int)actorsCount;
    g_stats.passedPlayerState = cntPS;
    g_stats.passedRoot = cntRoot;
    g_stats.passedOnScreen = cntOS;
    g_stats.imageBase = g_imageBase;
    g_stats.engineSlot = g_gengine_slot;
    pthread_mutex_unlock(&g_lock);
    // Drop the myPawn requirement (v1.26 PC offset seems to have moved).
    // Any time we have a valid GEngine chain, return out + 1 so Tweak treats it as in-session.
    return out + 1;
}

const VMEntity *VMReaderEntities(int *countOut) {
    pthread_mutex_lock(&g_lock);
    static VMEntity snap[VM_MAX_PLAYERS];
    int n = g_entityCount;
    memcpy(snap, g_entities, sizeof(VMEntity) * n);
    pthread_mutex_unlock(&g_lock);
    if (countOut) *countOut = n;
    return snap;
}

VMCamera VMReaderCamera(void) {
    pthread_mutex_lock(&g_lock);
    VMCamera c = g_camera;
    pthread_mutex_unlock(&g_lock);
    return c;
}

static void vm_write_dump(NSString *content) {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    // Unique name per dump: tag with state + elapsed seconds
    static NSDate *g_ctor_time = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g_ctor_time = [NSDate date]; });
    int elapsed = (int)[[NSDate date] timeIntervalSinceDate:g_ctor_time];

    const char *state;
    if (!g_gengine_slot) state = "orange";
    else if (g_stats.totalActors < 5) state = "blue";
    else if (g_stats.passedPlayerState == 0) state = "green_nopawns";
    else state = "locked";

    NSString *name = [NSString stringWithFormat:@"valomenu_dump_%ds_%s.txt", elapsed, state];
    NSString *path = [dirs.firstObject stringByAppendingPathComponent:name];
    [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSLog(@"[valomenu] dumped to %@", path);
}

static void vm_dump_struct(NSMutableString *out, const char *label, uint64_t base, size_t bytes) {
    [out appendFormat:@"\n== %s  base=0x%llx  size=0x%zx ==\n", label, base, bytes];
    uint8_t *buf = (uint8_t *)calloc(1, bytes);
    if (!buf) return;
    int ok = vm_safe_read(base, buf, bytes) == 0;
    [out appendFormat:@"read_ok=%d\n", ok];
    for (size_t off = 0; off < bytes; off += 16) {
        [out appendFormat:@"  +0x%04zx:", off];
        for (int i = 0; i < 16 && off + i < bytes; i++) {
            [out appendFormat:@" %02x", buf[off + i]];
        }
        // Also print as 2 uint64 (candidate pointers)
        if (off + 16 <= bytes) {
            uint64_t a, b;
            memcpy(&a, buf + off, 8);
            memcpy(&b, buf + off + 8, 8);
            [out appendFormat:@"   p0=0x%016llx p1=0x%016llx", a, b];
        }
        [out appendString:@"\n"];
    }
    free(buf);
}

void VMReaderDumpToFile(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"valomenu v1.26 dump  imageBase=0x%llx  gengineSlot=0x%llx  stats=(act=%d ps=%d rt=%d os=%d)\n",
        g_imageBase, g_gengine_slot,
        g_stats.totalActors, g_stats.passedPlayerState, g_stats.passedRoot, g_stats.passedOnScreen];

    if (!g_gengine_slot) {
        [out appendFormat:@"\n== NO GEngine locked. Scanning __DATA for candidate UObject pointers ==\n"];
        // Widely scan __DATA for any slot containing a valid UObject pointer
        // (heap range + vtable in image). Dump the top 20 candidates with their
        // surrounding context so we can analyze offsets offline.
        int found = 0;
        static uint8_t buf[0x40000];
        uint64_t scanLo = g_imageBase + 0x08000000ULL;
        uint64_t scanHi = g_imageBase + 0x0c000000ULL;
        for (uint64_t a = scanLo; a < scanHi && found < 20; ) {
            uint64_t chunk = scanHi - a;
            if (chunk > sizeof(buf)) chunk = sizeof(buf);
            if (vm_safe_read(a, buf, chunk) != 0) { a += chunk; continue; }
            for (size_t off = 0; off + 8 <= chunk && found < 20; off += 8) {
                uint64_t v; memcpy(&v, buf + off, 8);
                if (!vm_ptr_is_uobject(v)) continue;
                if (!vm_vtable_in_image(v)) continue;
                // Found a plausible UObject pointer — dump it + its first 0x800 bytes
                uint64_t slotVA = a + off;
                [out appendFormat:@"\n-- Candidate %d: slot=0x%llx (image+0x%llx) -> uobject=0x%llx --\n",
                    found, slotVA, slotVA - g_imageBase, v];
                vm_dump_struct(out, "candidate", v, 0x800);
                found++;
            }
            a += chunk;
        }
        [out appendFormat:@"\nTotal candidates dumped: %d\n", found];
        vm_write_dump(out);
        return;
    }

    uint64_t engine = vm_read64(g_gengine_slot);
    [out appendFormat:@"gengine=0x%llx\n", engine];
    if (engine) vm_dump_struct(out, "UEngine", engine, 0x2800);

    // Try to walk with CURRENT offsets to see what we hit
    uint64_t viewport = vm_read64(engine + VM_OFF_UENGINE_GAMEVIEWPORT);
    [out appendFormat:@"\nviewport (at engine+0x%x) = 0x%llx\n", VM_OFF_UENGINE_GAMEVIEWPORT, viewport];
    if (viewport) vm_dump_struct(out, "UGameViewport", viewport, 0x400);

    uint64_t world = viewport ? vm_read64(viewport + VM_OFF_GAMEVIEWPORT_WORLD) : 0;
    [out appendFormat:@"\nworld (at viewport+0x%x) = 0x%llx\n", VM_OFF_GAMEVIEWPORT_WORLD, world];
    if (world) vm_dump_struct(out, "UWorld", world, 0x600);

    uint64_t level = world ? vm_read64(world + VM_OFF_UWORLD_PERSISTENT_LEVEL) : 0;
    [out appendFormat:@"\nlevel (at world+0x%x) = 0x%llx\n", VM_OFF_UWORLD_PERSISTENT_LEVEL, level];
    if (level) vm_dump_struct(out, "ULevel", level, 0x200);

    vm_write_dump(out);
}
