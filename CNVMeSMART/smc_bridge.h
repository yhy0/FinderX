#ifndef FX_SMC_BRIDGE_H
#define FX_SMC_BRIDGE_H

#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

#define FX_SMC_MAX_FANS 4

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved;
    uint16_t release;
} FXSMCKeyDataVers;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} FXSMCKeyDataPLimit;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} FXSMCKeyDataKeyInfo;

typedef struct {
    uint32_t key;
    FXSMCKeyDataVers vers;
    FXSMCKeyDataPLimit pLimitData;
    FXSMCKeyDataKeyInfo keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} FXSMCKeyData;

_Static_assert(sizeof(FXSMCKeyData) == 80, "FXSMCKeyData must be exactly 80 bytes for AppleSMC");

typedef struct {
    int32_t ok;
    double value;
    uint32_t dataType;
    uint32_t dataSize;
    int32_t ioReturn;
    uint8_t smcResult;
} FXSMCReadResult;

typedef struct {
    int32_t index;
    double actualRPM;
    double minRPM;
    double maxRPM;
    double targetRPM;
    int32_t mode; // 0 = auto, 1 = manual, 3 = system thermalmonitord, -1 = unknown
} FXSMCFanInfo;

typedef struct {
    int32_t connected;
    int32_t fanCount;
    FXSMCFanInfo fans[FX_SMC_MAX_FANS];
} FXSMCFanSnapshot;

static inline uint32_t fx_smc_fourcc(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) |
           ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8)  |
           ((uint32_t)(uint8_t)s[3]);
}

static inline io_connect_t fx_smc_open(void) {
    CFMutableDictionaryRef matching = IOServiceMatching("AppleSMC");
    if (!matching) return 0;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, matching);
    if (svc == 0) return 0;
    io_connect_t conn = 0;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self_, 0, &conn);
    IOObjectRelease(svc);
    if (kr != kIOReturnSuccess) return 0;
    return conn;
}

static inline void fx_smc_close(io_connect_t conn) {
    if (conn != 0) {
        IOServiceClose(conn);
    }
}

static inline int fx_smc_call(io_connect_t conn, FXSMCKeyData *input, FXSMCKeyData *output, int32_t *outKR) {
    size_t inSize = sizeof(FXSMCKeyData);
    size_t outSize = sizeof(FXSMCKeyData);
    memset(output, 0, sizeof(FXSMCKeyData));
    kern_return_t kr = IOConnectCallStructMethod(conn, 2, input, inSize, output, &outSize);
    if (outKR) *outKR = (int32_t)kr;
    return (kr == kIOReturnSuccess && output->result == 0) ? 1 : 0;
}

static inline int fx_smc_get_key_info(io_connect_t conn, const char *keyName, FXSMCKeyDataKeyInfo *info, int32_t *outKR, uint8_t *outRes) {
    FXSMCKeyData inp;
    FXSMCKeyData out;
    memset(&inp, 0, sizeof(inp));
    inp.key = fx_smc_fourcc(keyName);
    inp.data8 = 9; // kSMCGetKeyInfo
    int32_t kr = 0;
    int ok = fx_smc_call(conn, &inp, &out, &kr);
    if (outKR) *outKR = kr;
    if (outRes) *outRes = out.result;
    if (!ok || out.keyInfo.dataSize == 0 || out.keyInfo.dataSize > 32) return 0;
    *info = out.keyInfo;
    return 1;
}

static inline FXSMCReadResult fx_smc_read_key(io_connect_t conn, const char *keyName) {
    FXSMCReadResult res;
    memset(&res, 0, sizeof(res));
    if (conn == 0) {
        res.ioReturn = kIOReturnNotOpen;
        return res;
    }

    FXSMCKeyDataKeyInfo info;
    if (!fx_smc_get_key_info(conn, keyName, &info, &res.ioReturn, &res.smcResult)) {
        return res;
    }

    FXSMCKeyData inp;
    FXSMCKeyData out;
    memset(&inp, 0, sizeof(inp));
    inp.key = fx_smc_fourcc(keyName);
    inp.keyInfo.dataSize = info.dataSize;
    inp.data8 = 5; // kSMCReadKey
    if (!fx_smc_call(conn, &inp, &out, &res.ioReturn)) {
        res.smcResult = out.result;
        return res;
    }

    res.dataType = info.dataType;
    res.dataSize = info.dataSize;
    const uint8_t *b = out.bytes;

    if (info.dataType == fx_smc_fourcc("flt ") && info.dataSize >= 4) {
        float f = 0.0f;
        memcpy(&f, b, sizeof(float));
        res.value = (double)f;
        res.ok = 1;
    } else if (info.dataType == fx_smc_fourcc("sp78") && info.dataSize >= 2) {
        int16_t raw = (int16_t)(((uint16_t)b[0] << 8) | (uint16_t)b[1]);
        res.value = (double)raw / 256.0;
        res.ok = 1;
    } else if (info.dataType == fx_smc_fourcc("fpe2") && info.dataSize >= 2) {
        uint16_t raw = ((uint16_t)b[0] << 8) | (uint16_t)b[1];
        res.value = (double)raw / 4.0;
        res.ok = 1;
    } else if (info.dataType == fx_smc_fourcc("ui8 ") && info.dataSize >= 1) {
        res.value = (double)b[0];
        res.ok = 1;
    } else if (info.dataType == fx_smc_fourcc("ui16") && info.dataSize >= 2) {
        uint16_t raw = ((uint16_t)b[0] << 8) | (uint16_t)b[1];
        res.value = (double)raw;
        res.ok = 1;
    } else if (info.dataType == fx_smc_fourcc("ui32") && info.dataSize >= 4) {
        uint32_t raw = ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | (uint32_t)b[3];
        res.value = (double)raw;
        res.ok = 1;
    }
    return res;
}

static inline int fx_smc_write_key(io_connect_t conn, const char *keyName, double value, int32_t *outKR, uint8_t *outRes) {
    if (conn == 0) {
        if (outKR) *outKR = kIOReturnNotOpen;
        return 0;
    }
    FXSMCKeyDataKeyInfo info;
    if (!fx_smc_get_key_info(conn, keyName, &info, outKR, outRes)) {
        return 0;
    }

    FXSMCKeyData inp;
    FXSMCKeyData out;
    memset(&inp, 0, sizeof(inp));
    inp.key = fx_smc_fourcc(keyName);
    inp.keyInfo.dataSize = info.dataSize;
    inp.data8 = 6; // kSMCWriteKey

    if (info.dataType == fx_smc_fourcc("flt ") && info.dataSize >= 4) {
        float f = (float)value;
        memcpy(inp.bytes, &f, sizeof(float));
    } else if (info.dataType == fx_smc_fourcc("fpe2") && info.dataSize >= 2) {
        uint16_t raw = (uint16_t)(value * 4.0);
        inp.bytes[0] = (uint8_t)((raw >> 8) & 0xFF);
        inp.bytes[1] = (uint8_t)(raw & 0xFF);
    } else if (info.dataType == fx_smc_fourcc("ui8 ") && info.dataSize >= 1) {
        inp.bytes[0] = (uint8_t)value;
    } else if (info.dataType == fx_smc_fourcc("ui16") && info.dataSize >= 2) {
        uint16_t raw = (uint16_t)value;
        inp.bytes[0] = (uint8_t)((raw >> 8) & 0xFF);
        inp.bytes[1] = (uint8_t)(raw & 0xFF);
    } else {
        if (outKR) *outKR = kIOReturnUnsupported;
        return 0;
    }

    int ok = fx_smc_call(conn, &inp, &out, outKR);
    if (outRes) *outRes = out.result;
    return ok;
}

static inline FXSMCFanSnapshot fx_smc_read_fans(io_connect_t conn) {
    FXSMCFanSnapshot snap;
    memset(&snap, 0, sizeof(snap));
    if (conn == 0) return snap;
    snap.connected = 1;

    FXSMCReadResult fNum = fx_smc_read_key(conn, "FNum");
    if (!fNum.ok || fNum.value < 1.0) {
        return snap;
    }

    int count = (int)fNum.value;
    if (count > FX_SMC_MAX_FANS) count = FX_SMC_MAX_FANS;
    snap.fanCount = count;

    for (int i = 0; i < count; i++) {
        char kAc[5] = { 'F', (char)('0' + i), 'A', 'c', 0 };
        char kMn[5] = { 'F', (char)('0' + i), 'M', 'n', 0 };
        char kMx[5] = { 'F', (char)('0' + i), 'M', 'x', 0 };
        char kTg[5] = { 'F', (char)('0' + i), 'T', 'g', 0 };
        char kMd[5] = { 'F', (char)('0' + i), 'M', 'd', 0 };

        FXSMCFanInfo *f = &snap.fans[i];
        f->index = i;
        FXSMCReadResult rAc = fx_smc_read_key(conn, kAc);
        FXSMCReadResult rMn = fx_smc_read_key(conn, kMn);
        FXSMCReadResult rMx = fx_smc_read_key(conn, kMx);
        FXSMCReadResult rTg = fx_smc_read_key(conn, kTg);
        FXSMCReadResult rMd = fx_smc_read_key(conn, kMd);

        f->actualRPM = rAc.ok ? rAc.value : -1.0;
        f->minRPM = rMn.ok ? rMn.value : 0.0;
        f->maxRPM = rMx.ok ? rMx.value : 0.0;
        f->targetRPM = rTg.ok ? rTg.value : -1.0;
        f->mode = rMd.ok ? (int32_t)rMd.value : -1;
    }
    return snap;
}

static inline int fx_smc_set_all_fans_manual_rpm(io_connect_t conn, double fraction, int32_t *outKR, uint8_t *outRes) {
    if (conn == 0) {
        if (outKR) *outKR = kIOReturnNotOpen;
        return 0;
    }
    FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
    if (snap.fanCount <= 0) {
        if (outKR) *outKR = kIOReturnNoDevice;
        return 0;
    }

    double clamped = fraction < 0.0 ? 0.0 : (fraction > 1.0 ? 1.0 : fraction);
    int32_t kr = 0;
    uint8_t smcRes = 0;

    // Intel Macs: FS! bitmask enables manual mode for all fans
    uint16_t mask = (uint16_t)((1 << snap.fanCount) - 1);
    fx_smc_write_key(conn, "FS! ", (double)mask, NULL, NULL);

    int anySuccess = 0;
    for (int i = 0; i < snap.fanCount; i++) {
        char kMd[5] = { 'F', (char)('0' + i), 'M', 'd', 0 };
        char kTg[5] = { 'F', (char)('0' + i), 'T', 'g', 0 };

        int modeOK = fx_smc_write_key(conn, kMd, 1.0, &kr, &smcRes);
        if (!modeOK && smcRes == 0x82) {
            // M3/M4/M5 thermalmonitord lock: write Ftst = 1 and wait briefly for thermal manager to yield
            if (fx_smc_write_key(conn, "Ftst", 1.0, &kr, &smcRes)) {
                for (int attempt = 0; attempt < 35; attempt++) {
                    usleep(100000); // 100ms
                    if (fx_smc_write_key(conn, kMd, 1.0, &kr, &smcRes)) {
                        modeOK = 1;
                        break;
                    }
                }
            }
        }

        double minR = snap.fans[i].minRPM > 0 ? snap.fans[i].minRPM : 1200.0;
        double maxR = snap.fans[i].maxRPM > minR ? snap.fans[i].maxRPM : 5500.0;
        double targetRPM = minR + (maxR - minR) * clamped;

        if (fx_smc_write_key(conn, kTg, targetRPM, &kr, &smcRes)) {
            anySuccess = 1;
        }
    }

    if (outKR) *outKR = kr;
    if (outRes) *outRes = smcRes;
    return anySuccess;
}

static inline int fx_smc_restore_all_fans_auto(io_connect_t conn, int32_t *outKR, uint8_t *outRes) {
    if (conn == 0) {
        if (outKR) *outKR = kIOReturnNotOpen;
        return 0;
    }
    FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
    int32_t kr = 0;
    uint8_t smcRes = 0;

    fx_smc_write_key(conn, "FS! ", 0.0, NULL, NULL);
    int anySuccess = 0;
    for (int i = 0; i < snap.fanCount; i++) {
        char kMd[5] = { 'F', (char)('0' + i), 'M', 'd', 0 };
        if (fx_smc_write_key(conn, kMd, 0.0, &kr, &smcRes)) {
            anySuccess = 1;
        }
    }
    int ftstOK = fx_smc_write_key(conn, "Ftst", 0.0, NULL, NULL);

    // On M3/M4/M5, if any fan is still reported in manual mode after clearing Ftst, re-write FnMd = 0 once.
    FXSMCFanSnapshot verify = fx_smc_read_fans(conn);
    for (int i = 0; i < verify.fanCount; i++) {
        if (verify.fans[i].mode == 1) {
            char kMd[5] = { 'F', (char)('0' + i), 'M', 'd', 0 };
            if (fx_smc_write_key(conn, kMd, 0.0, &kr, &smcRes)) {
                anySuccess = 1;
            }
        }
    }

    if (outKR) *outKR = kr;
    if (outRes) *outRes = smcRes;
    return anySuccess || ftstOK;
}

/// Inhibits or resumes battery charging via Apple Silicon SMC keys (CH0B / CH0C).
/// Returns 1 on success, 0 on failure.
static inline int fx_smc_set_charging_inhibited(io_connect_t conn, int inhibited, int32_t *outKR, uint8_t *outRes) {
    if (conn == 0) {
        if (outKR) *outKR = kIOReturnNotOpen;
        return 0;
    }
    double val = inhibited ? 1.0 : 0.0;
    int32_t kr = 0;
    uint8_t smcRes = 0;
    if (fx_smc_write_key(conn, "CH0B", val, &kr, &smcRes)) {
        if (outKR) *outKR = kr;
        if (outRes) *outRes = smcRes;
        return 1;
    }
    if (fx_smc_write_key(conn, "CH0C", val, &kr, &smcRes)) {
        if (outKR) *outKR = kr;
        if (outRes) *outRes = smcRes;
        return 1;
    }
    if (outKR) *outKR = kr;
    if (outRes) *outRes = smcRes;
    return 0;
}

/// Sets hardware battery charge limit (20..100) via Intel SMC key BCLM.
/// Returns 1 on success, 0 on failure.
static inline int fx_smc_set_bclm_limit(io_connect_t conn, int limit, int32_t *outKR, uint8_t *outRes) {
    if (conn == 0) {
        if (outKR) *outKR = kIOReturnNotOpen;
        return 0;
    }
    int clamped = limit < 20 ? 20 : (limit > 100 ? 100 : limit);
    return fx_smc_write_key(conn, "BCLM", (double)clamped, outKR, outRes);
}

#endif /* FX_SMC_BRIDGE_H */
