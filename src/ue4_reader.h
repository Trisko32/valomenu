#ifndef VM_UE4_READER_H
#define VM_UE4_READER_H

#import <Foundation/Foundation.h>
#include <stdint.h>

typedef struct { float x, y, z; } VMVec3;
typedef struct { float pitch, yaw, roll; } VMRot;

typedef struct {
    int valid;
    int onScreen;
    char name[33];
    float distance;
    float health;
    float maxHealth;
    VMVec3 world;
    float boxTopX, boxTopY;
    float boxBottomX, boxBottomY;
    float boneX[16];
    float boneY[16];
    uint8_t boneValid[16];
    int team;
} VMEntity;

typedef struct {
    VMVec3 location;
    VMRot rotation;
    float fov;
    int valid;
} VMCamera;

BOOL VMReaderInit(void);
BOOL VMReaderLocate(void);
int  VMReaderTick(void);

typedef struct {
    int totalActors;
    int passedPlayerState;
    int passedRoot;
    int passedOnScreen;
    uint64_t imageBase;
    uint64_t engineSlot;
} VMReaderStats;

VMReaderStats VMReaderLastStats(void);

// Writes a diagnostic memory dump of UEngine / UWorld / first actors to
// <app>/Documents/valomenu_dump.txt so we can extract the file via iMazing
// and reverse the real v1.26 offsets.
void VMReaderDumpToFile(void);

const VMEntity *VMReaderEntities(int *countOut);
VMCamera VMReaderCamera(void);

void VMReaderSetViewport(float w, float h);

#endif
