/*
 * ddc_ci.c — DDC/CI bridge implementation for macOS
 *
 * Controls external monitor brightness via VESA DDC/CI protocol over I2C.
 * Uses IOKit to discover displays and communicate with their DDC/CI interfaces.
 *
 * DDC/CI Protocol (VESA standard):
 *   I2C Address: 0x37 (7-bit) / 0x6E (8-bit)
 *   Host Address: 0x51
 *   Command: 0x01=GetVCP, 0x02=Reply, 0x03=SetVCP
 *   VCP Opcode 0x10 = Luminance (brightness)
 *
 * Architecture (macOS):
 *   This layer → IOKit/I2C → GPU framebuffer → Display DDC/CI bus
 *   Discovery via IOServiceGetMatchingServices("IODisplayConnect")
 *   Communication via IOI2CInterface on GPU's I2C controller
 */

#include "ddc_ci.h"

#include <IOKit/IOKitLib.h>
#include <IOKit/graphics/IOGraphicsLib.h>
#include <IOKit/graphics/IOGraphicsTypes.h>
#include <IOKit/i2c/IOI2CInterface.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// CGDisplay functions used directly (soft-linked via public headers)
#include <CoreGraphics/CGDisplayConfiguration.h>
#include <CoreGraphics/CGDirectDisplay.h>

/* ── DDC/CI protocol constants ────────────────────────────────────────── */

#define DDC_I2C_ADDR       0x37
#define DDC_HOST_ADDR      0x51
#define DDC_CMD_GET_VCP    0x01
#define DDC_CMD_GET_REPLY  0x02
#define DDC_CMD_SET_VCP    0x03
#define VCP_BRIGHTNESS     0x10
#define DDC_REPLY_DELAY_US 50000   // 50ms

/* ── DDC/CI checksum ──────────────────────────────────────────────────── */

static uint8_t ddc_checksum(const uint8_t *data, size_t len) {
    uint8_t csum = 0;
    for (size_t i = 0; i < len; i++) {
        csum ^= data[i];
    }
    return csum;
}

/* ── DDC/CI packet builders ───────────────────────────────────────────── */

static int ddc_build_getvcp(uint8_t *buf, uint8_t vcp_opcode) {
    buf[0] = DDC_HOST_ADDR;    // Source address (host)
    buf[1] = 0x02;              // Length (following bytes excluding checksum)
    buf[2] = DDC_CMD_GET_VCP;  // Get VCP Feature command
    buf[3] = vcp_opcode;       // VCP opcode
    buf[4] = ddc_checksum(buf, 5);
    return 5;
}

static int ddc_build_setvcp(uint8_t *buf, uint8_t vcp_opcode, uint16_t value) {
    buf[0] = DDC_HOST_ADDR;
    buf[1] = 0x03;
    buf[2] = DDC_CMD_SET_VCP;
    buf[3] = vcp_opcode;
    buf[4] = (value >> 8) & 0xFF;
    buf[5] = ddc_checksum(buf, 6);
    return 6;
}

/* ── I2C DDC/CI transaction on IOI2CInterface ─────────────────────────── */

static int i2c_ddc_transaction(io_service_t i2c_service,
                                const uint8_t *req, size_t req_len,
                                uint8_t *reply, size_t reply_len,
                                size_t *out_reply_len) {
    io_connect_t i2c_connect = MACH_PORT_NULL;
    kern_return_t kr;
    int ret = DDC_ERR_IO;

    kr = IOServiceOpen(i2c_service, mach_task_self(), 0, &i2c_connect);
    if (kr != kIOReturnSuccess) return DDC_ERR_IO;

    IOI2CRequest request;
    memset(&request, 0, sizeof(request));

    request.sendTransactionType = kIOI2CSimpleTransactionType;
    request.replyTransactionType = kIOI2CDDCciReplyTransactionType;
    request.sendAddress  = DDC_I2C_ADDR;
    request.replyAddress = DDC_I2C_ADDR;
    request.sendSubAddress  = 0x51;
    request.replySubAddress = 0x6E;
    request.sendBytes  = (uint32_t)req_len;
    request.replyBytes = (uint32_t)reply_len;
    request.sendBuffer  = (vm_address_t)req;
    request.replyBuffer = (vm_address_t)reply;

    kr = IOI2CSendRequest((IOI2CConnectRef)(uintptr_t)i2c_connect, 0, &request);
    IOServiceClose(i2c_connect);

    if (kr == kIOReturnSuccess) {
        if (out_reply_len) *out_reply_len = request.replyBytes;
        ret = DDC_OK;
    }
    return ret;
}

/* ── DDC/CI GetVCP ───────────────────────────────────────────────────── */

static int ddc_get_vcp(io_service_t i2c_service, uint8_t vcp_opcode,
                        uint32_t *out_current, uint32_t *out_max) {
    uint8_t req[8];
    int req_len = ddc_build_getvcp(req, vcp_opcode);

    uint8_t reply[64];
    size_t reply_len = 0;
    int ret = i2c_ddc_transaction(i2c_service, req, (size_t)req_len,
                                  reply, sizeof(reply), &reply_len);
    if (ret != DDC_OK) return ret;

    // DDC/CI reply format:
    // [src(0x6E), len, cmd(0x02), result, opcode, type,
    //  max_hi, max_lo, cur_hi, cur_lo, checksum]
    if (reply_len < 11) return DDC_ERR_PROTOCOL;
    if (reply[2] != DDC_CMD_GET_REPLY) return DDC_ERR_PROTOCOL;

    uint8_t csum = ddc_checksum(reply, 11);
    if (csum != reply[10]) return DDC_ERR_PROTOCOL;
    if (reply[3] != 0x00) return DDC_ERR_PROTOCOL;  // result must be success

    *out_max     = ((uint32_t)reply[6] << 8) | reply[7];
    *out_current = ((uint32_t)reply[8] << 8) | reply[9];
    return DDC_OK;
}

/* ── DDC/CI SetVCP ───────────────────────────────────────────────────── */

static int ddc_set_vcp(io_service_t i2c_service, uint8_t vcp_opcode,
                        uint16_t value) {
    uint8_t req[8];
    int req_len = ddc_build_setvcp(req, vcp_opcode, value);

    uint8_t reply[64];
    int ret = i2c_ddc_transaction(i2c_service, req, (size_t)req_len,
                                  reply, sizeof(reply), NULL);
    // Expect no error from the I2C layer; some displays don't ACK writes
    (void)reply;
    return ret;
}

/* ── IORegistry helpers ───────────────────────────────────────────────── */

// Iterate IORegistry to find IOI2CInterface children of a node.
// Returns retained io_service_t if found, MACH_PORT_NULL otherwise.
static io_service_t find_i2c_child(io_service_t parent) {
    io_iterator_t iter;
    kern_return_t kr = IORegistryEntryGetChildIterator(
        parent, kIOServicePlane, &iter);
    if (kr != kIOReturnSuccess) return MACH_PORT_NULL;

    io_service_t found = MACH_PORT_NULL;
    io_service_t child;
    while ((child = IOIteratorNext(iter)) != MACH_PORT_NULL) {
        io_name_t cname;
        if (IOObjectGetClass(child, cname) == kIOReturnSuccess) {
            if (strcmp(cname, "IOI2CInterface") == 0 ||
                strcmp(cname, "IOI2CDevice") == 0) {
                if (found == MACH_PORT_NULL) {
                    found = child;
                } else {
                    IOObjectRelease(child);
                }
                break;
            }
        }
        IOObjectRelease(child);
    }
    IOObjectRelease(iter);
    return found;
}

// Walk up the IORegistry to the GPU/framebuffer node, then find I2C.
// Returns retained io_service_t for the I2C interface.
static io_service_t find_i2c_for_display_connect(io_service_t display_service) {
    // Walk up to IOFramebuffer (Intel/AMD) or GPU class (Apple Silicon)
    io_service_t gpu = MACH_PORT_NULL;
    io_service_t current = display_service;
    io_name_t cname;

    // Iterate parents up to 4 levels deep
    for (int depth = 0; depth < 4; depth++) {
        if (IOObjectGetClass(current, cname) != kIOReturnSuccess) break;

        if (strcmp(cname, "IOFramebuffer") == 0 ||
            strcmp(cname, "AppleParavirtGPU") == 0 ||
            strcmp(cname, "AGXAccelerator") == 0 ||
            strstr(cname, "Framebuffer") != NULL) {
            gpu = current;
            break;
        }

        io_service_t parent;
        kern_return_t pkr = IORegistryEntryGetParentEntry(
            current, kIOServicePlane, &parent);
        if (current != display_service) IOObjectRelease(current);
        if (pkr != kIOReturnSuccess) break;
        current = parent;
    }

    if (gpu == MACH_PORT_NULL) {
        if (current != display_service) IOObjectRelease(current);
        return MACH_PORT_NULL;
    }

    io_service_t i2c = find_i2c_child(gpu);
    if (gpu != display_service) IOObjectRelease(gpu);
    return i2c;
}

/* ── EDID parsing ─────────────────────────────────────────────────────── */

static void parse_edid_name(const uint8_t *edid, size_t len,
                             char *name, size_t name_size) {
    if (len < 128) return;

    if (edid[0] != 0x00 || edid[1] != 0xFF) return;

    // Descriptor blocks at offset 54, 72, 90, 108 (each 18 bytes)
    for (int i = 0; i < 4; i++) {
        const uint8_t *desc = &edid[54 + i * 18];
        // Monitor name descriptor: tag 0xFC
        if (desc[0] == 0x00 && desc[1] == 0x00 &&
            desc[2] == 0x00 && desc[3] == 0xFC) {
            size_t n = 0;
            for (int j = 5; j < 18 && desc[j] != 0x0A; j++) {
                if (desc[j] >= 0x20 && n < name_size - 1) {
                    name[n++] = (char)desc[j];
                }
            }
            name[n] = '\0';
            return;
        }
    }
}

/* ── Public API Implementation ────────────────────────────────────────── */

int monitor_discover(MonitorInfo **out_monitors, int *out_count) {
    if (!out_monitors || !out_count) return DDC_ERR_IO;

    // Enumerate IODisplayConnect services from IOKit
    CFMutableDictionaryRef matching = IOServiceMatching("IODisplayConnect");
    if (!matching) return DDC_ERR_IO;

    io_iterator_t iter;
    kern_return_t kr = IOServiceGetMatchingServices(
        kIOMainPortDefault, matching, &iter);
    if (kr != kIOReturnSuccess) return DDC_ERR_IO;

    // Count services first
    int svc_count = 0;
    io_service_t services[32];
    io_service_t svc;
    while ((svc = IOIteratorNext(iter)) != MACH_PORT_NULL) {
        if (svc_count < 32) services[svc_count++] = svc;
        else IOObjectRelease(svc);
    }
    IOObjectRelease(iter);

    MonitorInfo *monitors = (MonitorInfo *)calloc(
        (size_t)svc_count > 0 ? (size_t)svc_count : 1, sizeof(MonitorInfo));
    if (!monitors) return DDC_ERR_IO;

    int count = 0;
    for (int i = 0; i < svc_count; i++) {
        MonitorInfo *info = &monitors[count];
        memset(info, 0, sizeof(*info));

        // Get EDID
        CFDataRef edid_data = (CFDataRef)IORegistryEntryCreateCFProperty(
            services[i], CFSTR(kIODisplayEDIDKey),
            kCFAllocatorDefault, 0);

        // Get display product name
        CFDictionaryRef disp_info = (CFDictionaryRef)IORegistryEntryCreateCFProperty(
            services[i], CFSTR(kDisplayProductName),
            kCFAllocatorDefault, 0);

        // Get AppleDisplay property (used for built-in detection on some systems)
        CFTypeRef apple_disp = IORegistryEntryCreateCFProperty(
            services[i], CFSTR("AppleDisplay"), kCFAllocatorDefault, 0);

        if (apple_disp) {
            info->is_builtin = CFBooleanGetValue((CFBooleanRef)apple_disp);
            CFRelease(apple_disp);
        }

        // Parse EDID for monitor name
        if (edid_data) {
            const uint8_t *edid_bytes = CFDataGetBytePtr(edid_data);
            CFIndex edid_len = CFDataGetLength(edid_data);
            parse_edid_name(edid_bytes, (size_t)edid_len,
                           info->name, sizeof(info->name));
            CFRelease(edid_data);
        }

        // Try product name from display override
        if (info->name[0] == '\0' && disp_info) {
            CFDictionaryRef loc_names = (CFDictionaryRef)CFDictionaryGetValue(
                disp_info, CFSTR(kDisplayProductName));
            if (!loc_names) {
                // Might be a CFString directly
                if (CFGetTypeID(disp_info) == CFStringGetTypeID()) {
                    CFStringGetCString((CFStringRef)disp_info,
                                       info->name, sizeof(info->name),
                                       kCFStringEncodingUTF8);
                }
            } else if (CFGetTypeID(loc_names) == CFDictionaryGetTypeID()) {
                // Localized dictionary: pick the first value
                CFStringRef val = (CFStringRef)CFDictionaryGetValue(
                    loc_names, CFSTR("en_US"));
                if (!val) {
                    CFStringRef key;
                    CFTypeRef v;
                    CFDictionaryGetKeysAndValues(loc_names,
                        (const void **)&key, (const void **)&v);
                    val = (CFStringRef)v;
                }
                if (val) {
                    CFStringGetCString(val, info->name,
                                       sizeof(info->name),
                                       kCFStringEncodingUTF8);
                }
            }
            CFRelease(disp_info);
        }

        // Fallback name
        if (info->name[0] == '\0') {
            snprintf(info->name, sizeof(info->name),
                     "Display %d", i + 1);
        }

        // Check DDC/CI availability
        io_service_t i2c = find_i2c_for_display_connect(services[i]);
        if (i2c != MACH_PORT_NULL) {
            info->supports_ddc = true;
            IOObjectRelease(i2c);
        }

        // Use CGDirectDisplayID if we can find it via matching
        // For now, we use the IOKit service pointer as the display "ID"
        // In production a better matching would use CGGetOnlineDisplayList
        // and correlate with service properties
        info->display_id = (uint32_t)(uintptr_t)services[i];

        // Store the service for later use by brightness functions.
        // We can't store io_service_t directly so we use a hash of its path.
        io_string_t path;
        if (IORegistryEntryGetPath(services[i], kIOServicePlane, path)
            == kIOReturnSuccess) {
            // Simple hash of the path string as display_id
            uint32_t hash = 5381;
            for (const char *p = path; *p; p++) {
                hash = ((hash << 5) + hash) + (uint32_t)(*p);
            }
            info->display_id = hash;
        }

        IOObjectRelease(services[i]);
        count++;
    }

    *out_monitors = monitors;
    *out_count    = count;

    if (count == 0) {
        // Check CGDisplay API as fallback
        CGDirectDisplayID cg_ids[32];
        uint32_t cg_count = 0;
        if (CGGetOnlineDisplayList(32, cg_ids, &cg_count) == kCGErrorSuccess) {
            free(monitors);
            monitors = (MonitorInfo *)calloc(
                (size_t)cg_count, sizeof(MonitorInfo));
            if (!monitors) return DDC_ERR_IO;

            for (uint32_t j = 0; j < cg_count; j++) {
                if (CGDisplayIsBuiltin(cg_ids[j])) continue;
                MonitorInfo *inf = &monitors[count];
                memset(inf, 0, sizeof(*inf));
                inf->display_id = cg_ids[j];
                inf->is_builtin = false;
                inf->supports_ddc = false;
                snprintf(inf->name, sizeof(inf->name),
                         "Display %u", cg_ids[j]);
                count++;
            }
            *out_monitors = monitors;
            *out_count    = count;
        }
    }

    return DDC_OK;
}

// Find IODisplayConnect by display_id (which is a hash of the IORegistry path)
static io_service_t find_service_by_id(uint32_t display_id) {
    CFMutableDictionaryRef matching = IOServiceMatching("IODisplayConnect");
    if (!matching) return MACH_PORT_NULL;

    io_iterator_t iter;
    kern_return_t kr = IOServiceGetMatchingServices(
        kIOMainPortDefault, matching, &iter);
    if (kr != kIOReturnSuccess) return MACH_PORT_NULL;

    io_service_t found = MACH_PORT_NULL;
    io_service_t svc;
    while ((svc = IOIteratorNext(iter)) != MACH_PORT_NULL) {
        io_string_t path;
        if (IORegistryEntryGetPath(svc, kIOServicePlane, path)
            == kIOReturnSuccess) {
            uint32_t hash = 5381;
            for (const char *p = path; *p; p++) {
                hash = ((hash << 5) + hash) + (uint32_t)(*p);
            }
            if (hash == display_id) {
                found = svc;
                break;
            }
        }
        IOObjectRelease(svc);
    }
    IOObjectRelease(iter);
    return found;
}

int monitor_get_brightness(uint32_t display_id, BrightnessState *out_state) {
    if (!out_state) return DDC_ERR_IO;
    out_state->current = 0;
    out_state->max     = 100;

    io_service_t svc = find_service_by_id(display_id);
    if (svc == MACH_PORT_NULL) return DDC_ERR_NOT_FOUND;

    io_service_t i2c = find_i2c_for_display_connect(svc);
    IOObjectRelease(svc);
    if (i2c == MACH_PORT_NULL) return DDC_ERR_NO_DDC;

    uint32_t cur, max;
    int ret = ddc_get_vcp(i2c, VCP_BRIGHTNESS, &cur, &max);
    IOObjectRelease(i2c);

    if (ret != DDC_OK) return ret;

    if (max > 0 && max != 100) {
        out_state->current = (cur * 100) / max;
        out_state->max     = 100;
    } else {
        out_state->current = cur;
        out_state->max     = max > 0 ? max : 100;
    }
    return DDC_OK;
}

int monitor_set_brightness(uint32_t display_id, uint32_t level) {
    if (level > 100) level = 100;

    io_service_t svc = find_service_by_id(display_id);
    if (svc == MACH_PORT_NULL) return DDC_ERR_NOT_FOUND;

    io_service_t i2c = find_i2c_for_display_connect(svc);
    IOObjectRelease(svc);
    if (i2c == MACH_PORT_NULL) return DDC_ERR_NO_DDC;

    // Read max first to scale properly
    uint32_t cur, max = 100;
    ddc_get_vcp(i2c, VCP_BRIGHTNESS, &cur, &max);

    uint16_t scaled = (uint16_t)((level * max) / 100);
    if (scaled > max) scaled = (uint16_t)max;

    int ret = ddc_set_vcp(i2c, VCP_BRIGHTNESS, scaled);
    IOObjectRelease(i2c);
    return ret;
}

int monitor_get_name(uint32_t display_id, char *out_name, int name_len) {
    if (!out_name || name_len <= 0) return DDC_ERR_IO;

    io_service_t svc = find_service_by_id(display_id);
    if (svc == MACH_PORT_NULL) {
        snprintf(out_name, (size_t)name_len, "Unknown Display");
        return DDC_ERR_NOT_FOUND;
    }

    CFDataRef edid_data = (CFDataRef)IORegistryEntryCreateCFProperty(
        svc, CFSTR(kIODisplayEDIDKey), kCFAllocatorDefault, 0);
    if (edid_data) {
        const uint8_t *bytes = CFDataGetBytePtr(edid_data);
        CFIndex len = CFDataGetLength(edid_data);
        parse_edid_name(bytes, (size_t)len, out_name, (size_t)name_len);
        CFRelease(edid_data);
    }

    if (out_name[0] == '\0') {
        snprintf(out_name, (size_t)name_len, "Display %u", display_id);
    }

    IOObjectRelease(svc);
    return DDC_OK;
}

void monitor_free_list(MonitorInfo *monitors, int count) {
    (void)count;
    free(monitors);
}

const char *ddc_error_string(int error) {
    switch (error) {
        case DDC_OK:            return "Success";
        case DDC_ERR_NOT_FOUND: return "Display not found";
        case DDC_ERR_NO_DDC:    return "DDC/CI not supported";
        case DDC_ERR_IO:        return "I/O communication error";
        case DDC_ERR_PROTOCOL:  return "DDC/CI protocol error";
        case DDC_ERR_TIMEOUT:   return "Communication timeout";
        default:                return "Unknown error";
    }
}
