#ifndef FX_NVME_SMART_BRIDGE_H
#define FX_NVME_SMART_BRIDGE_H

#include <stdint.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>

typedef struct {
    int32_t ok;
    int32_t failStep;   // 1: service not found, 2: CreatePlugIn, 3: QueryInterface, 4: SMARTReadData
    int32_t lastError;
    uint8_t criticalWarning;
    uint16_t temperatureKelvin;
    uint8_t availableSpare;
    uint8_t availableSpareThreshold;
    uint8_t percentageUsed;
    uint64_t dataUnitsReadLo;
    uint64_t dataUnitsWrittenLo;
    uint64_t powerCyclesLo;
    uint64_t powerOnHoursLo;
    uint64_t unsafeShutdownsLo;
    uint64_t mediaErrorsLo;
} FXNVMeSMARTResult;

static inline int fx_is_nvme_smart_capable(io_object_t obj) {
    CFTypeRef prop = IORegistryEntryCreateCFProperty(
        obj,
        CFSTR(kIOPropertyNVMeSMARTCapableKey),
        kCFAllocatorDefault,
        0
    );
    if (!prop) return 0;
    int capable = (CFGetTypeID(prop) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)prop)) ? 1 : 0;
    CFRelease(prop);
    return capable;
}

static inline io_service_t fx_find_nvme_smart_service(const char *bsdName) {
    // 1. Exact smartmontools Darwin path: start from BSD disk node (e.g. "disk0") and walk up to SMART-capable parent
    if (bsdName && bsdName[0] != '\0') {
        CFMutableDictionaryRef matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName);
        if (matching) {
            io_service_t disk = IOServiceGetMatchingService(kIOMainPortDefault, matching);
            while (disk != 0) {
                if (fx_is_nvme_smart_capable(disk)) {
                    return disk;
                }
                io_registry_entry_t parent = 0;
                kern_return_t kr = IORegistryEntryGetParentEntry(disk, kIOServicePlane, &parent);
                IOObjectRelease(disk);
                if (kr != kIOReturnSuccess || parent == 0) {
                    break;
                }
                disk = parent;
            }
        }
    }

    // 2. Fallback: scan IOBlockStorageDevice for any NVMe SMART Capable device
    io_iterator_t iter = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &iter) == kIOReturnSuccess) {
        io_service_t svc = 0;
        while ((svc = IOIteratorNext(iter)) != 0) {
            if (fx_is_nvme_smart_capable(svc)) {
                IOObjectRelease(iter);
                return svc;
            }
            IOObjectRelease(svc);
        }
        IOObjectRelease(iter);
    }
    return 0;
}

static inline FXNVMeSMARTResult fx_read_nvme_smart(const char *bsdName) {
    FXNVMeSMARTResult res;
    memset(&res, 0, sizeof(res));

    io_service_t svc = fx_find_nvme_smart_service(bsdName);
    if (svc == 0) {
        res.failStep = 1;
        res.lastError = kIOReturnNoDevice;
        return res;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(
        svc,
        kIONVMeSMARTUserClientTypeID,
        kIOCFPlugInInterfaceID,
        &plugIn,
        &score
    );
    IOObjectRelease(svc);

    if (kr != kIOReturnSuccess || plugIn == NULL) {
        res.failStep = 2;
        res.lastError = (int32_t)kr;
        return res;
    }

    IONVMeSMARTInterface **smartIf = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn,
        CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
        (LPVOID *)&smartIf
    );
    if (hr != S_OK || smartIf == NULL) {
        IODestroyPlugInInterface(plugIn);
        res.failStep = 3;
        res.lastError = (int32_t)hr;
        return res;
    }

    NVMeSMARTData data;
    memset(&data, 0, sizeof(data));
    kr = (*smartIf)->SMARTReadData(smartIf, &data);
    (*smartIf)->Release(smartIf);
    IODestroyPlugInInterface(plugIn);

    if (kr != kIOReturnSuccess) {
        res.failStep = 4;
        res.lastError = (int32_t)kr;
        return res;
    }

    res.ok = 1;
    res.criticalWarning = data.CRITICAL_WARNING;
    res.temperatureKelvin = data.TEMPERATURE;
    res.availableSpare = data.AVAILABLE_SPARE;
    res.availableSpareThreshold = data.AVAILABLE_SPARE_THRESHOLD;
    res.percentageUsed = data.PERCENTAGE_USED;
    res.dataUnitsReadLo = data.DATA_UNITS_READ[0];
    res.dataUnitsWrittenLo = data.DATA_UNITS_WRITTEN[0];
    res.powerCyclesLo = data.POWER_CYCLES[0];
    res.powerOnHoursLo = data.POWER_ON_HOURS[0];
    res.unsafeShutdownsLo = data.UNSAFE_SHUTDOWNS[0];
    res.mediaErrorsLo = data.MEDIA_ERRORS[0];
    return res;
}

#endif /* FX_NVME_SMART_BRIDGE_H */
