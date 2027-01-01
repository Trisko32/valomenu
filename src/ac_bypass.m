// Neutralize Tencent TssSDK exports from tersafe.framework.
// TssSDKGetReportData* families return the cheat-detection payload that
// tgpa_wrapper/tersafe collects. Returning zero-length empty buffers blocks
// the detection reports from reaching Tencent servers regardless of what
// the internal VM-protected bytecode in tgpa_wrapper/kgvmp_dy decides.
//
// Internal direct calls inside tersafe stay live (fishhook only patches
// import stubs), but the externally-called entry points used by the main
// game binary and backend reporter pipeline are flattened.

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <string.h>
#include "fishhook.h"
#include "ac_bypass.h"

typedef int (*TssSDKInit_t)(const char *, const char *);
typedef int (*TssSDKGetReportData_t)(void *, int *);
typedef void (*TssSdkReportError_t)(void);

static TssSDKInit_t           orig_TssSDKInit;
static TssSDKInit_t           orig_TssSDKInitEx;
static TssSDKGetReportData_t  orig_TssSDKGetReportData;
static TssSDKGetReportData_t  orig_TssSDKGetReportData2;
static TssSDKGetReportData_t  orig_TssSDKGetReportData3;
static TssSDKGetReportData_t  orig_TssSDKGetReportData4;
static TssSdkReportError_t    orig_sdt_report_error;

static int stub_TssSDKInit(const char *a, const char *b)   { (void)a; (void)b; return 0; }
static int stub_TssSDKInitEx(const char *a, const char *b) { (void)a; (void)b; return 0; }

static int stub_TssSDKGetReportData(void *buf, int *len) {
    if (len) *len = 0;
    if (buf && len && *len > 0) memset(buf, 0, (size_t)*len);
    return 0;
}

static void stub_sdt_report_error(void) { /* swallow */ }

void VMInstallACBypass(void) {
    struct rebinding r[] = {
        {"_TssSDKInit",             (void *)stub_TssSDKInit,            (void **)&orig_TssSDKInit},
        {"_TssSDKInitEx",           (void *)stub_TssSDKInitEx,          (void **)&orig_TssSDKInitEx},
        {"_TssSDKGetReportData",    (void *)stub_TssSDKGetReportData,   (void **)&orig_TssSDKGetReportData},
        {"_TssSDKGetReportData2",   (void *)stub_TssSDKGetReportData,   (void **)&orig_TssSDKGetReportData2},
        {"_TssSDKGetReportData3",   (void *)stub_TssSDKGetReportData,   (void **)&orig_TssSDKGetReportData3},
        {"_TssSDKGetReportData4",   (void *)stub_TssSDKGetReportData,   (void **)&orig_TssSDKGetReportData4},
        {"__ZN6TssSdk16sdt_report_errorEv", (void *)stub_sdt_report_error, (void **)&orig_sdt_report_error},
    };
    rebind_symbols(r, sizeof(r) / sizeof(r[0]));
}
