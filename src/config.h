#ifndef VM_CONFIG_H
#define VM_CONFIG_H

#define VM_TARGET_BUNDLE          @"com.tencent.tmgp.codev"
#define VM_TARGET_BINARY          "CodeV"

// v1.26 __DATA writable section: 0x109872848 - 0x10a15c000 (image base 0x100000000)
// Hint = middle of that region. Scan uses ±delta around this.
#define VM_GENGINE_HINT           0x09c00000ULL
#define VM_GOBJECTS_HINT          0x09b00000ULL
#define VM_GNAMES_HINT            0x09a00000ULL

#define VM_OFF_UENGINE_GAMEVIEWPORT         0x07D8
#define VM_OFF_GAMEVIEWPORT_WORLD           0x70
#define VM_OFF_GAMEVIEWPORT_GAMEINSTANCE    0x78
#define VM_OFF_UWORLD_PERSISTENT_LEVEL      0x30
#define VM_OFF_UWORLD_OWNING_GAME_INSTANCE  0x220
#define VM_OFF_LEVEL_ACTORS                 0x98
#define VM_OFF_ACTOR_ROOT_COMPONENT         0x198
#define VM_OFF_PAWN_PLAYER_STATE            0x2E8
#define VM_OFF_CHARACTER_MESH               0x328
#define VM_OFF_ASG_BASEPAWN_CAMPID          0x6A0
#define VM_OFF_ASG_PLAYERSTATE_CAMPID       0x4C0
#define VM_OFF_PLAYERSTATE_NAME             0x3A0
#define VM_OFF_PC_PLAYER_CAMERA_MANAGER     0x360
#define VM_OFF_PC_ACKNOWLEDGED_PAWN         0x348
#define VM_OFF_CAMMGR_CAMERA_CACHE_PRIVATE  0x1BD0
#define VM_OFF_POV_LOCATION                 0x00
#define VM_OFF_POV_ROTATION                 0x18
#define VM_OFF_POV_FOV                      0x24
#define VM_OFF_GAMEINSTANCE_LOCAL_PLAYERS   0x38
#define VM_OFF_LOCALPLAYER_PLAYERCONTROLLER 0x30
#define VM_OFF_SCENECOMP_CTW                0x100
#define VM_OFF_SKELMESH_CST                 0x820
#define VM_OFF_SKELMESH_BST                 0x810
#define VM_OFF_ASG_ASC                      0x6E8
#define VM_OFF_ASC_ATTR_BASIC               0x20F8
#define VM_OFF_BASIC_HEALTH                 0xD8
#define VM_OFF_BASIC_HEALTH_MAX             0x170

#define VM_REFRESH_HZ         10
#define VM_MAX_PLAYERS        64
#define VM_MAX_BONES          16
#define VM_MAX_ACTORS         4096
#define VM_RADAR_RANGE        120.0f
#define VM_DYLIB_NAME_HINT    "valomenu"

#endif
