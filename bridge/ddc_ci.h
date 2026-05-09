/*
 * ddc_ci.h — Public C API for DDC/CI monitor brightness control
 *
 * This bridge layer uses IOKit to communicate with external monitors
 * via the VESA DDC/CI protocol over I2C. Works with DP, HDMI, DVI,
 * and USB-C/Thunderbolt displays on macOS (Intel + Apple Silicon).
 *
 * Architecture: OCaml core → this C bridge → IOKit → Display hardware
 */

#ifndef DDC_CI_H
#define DDC_CI_H

#include <stdint.h>
#include <stdbool.h>

/* ── Public types ─────────────────────────────────────────────────────── */

typedef struct {
    uint32_t display_id;       // CGDirectDisplayID
    char     name[128];        // Display product name
    char     serial[64];       // Serial number
    uint32_t vendor_id;        // EDID vendor code
    uint32_t product_id;       // EDID product code
    uint16_t manufacturer;     // EDID manufacturer year
    bool     is_builtin;       // True if internal display
    bool     supports_ddc;     // True if DDC/CI capable
} MonitorInfo;

typedef struct {
    uint32_t current;          // Current brightness (0-100)
    uint32_t max;              // Max supported brightness
} BrightnessState;

/* Error codes */
#define DDC_OK                0
#define DDC_ERR_NOT_FOUND    -1
#define DDC_ERR_NO_DDC       -2
#define DDC_ERR_IO           -3
#define DDC_ERR_PROTOCOL     -4
#define DDC_ERR_TIMEOUT      -5

/* ── Public API ───────────────────────────────────────────────────────── */

// Discover all connected monitors. Caller must free with monitor_free_list().
int monitor_discover(MonitorInfo **out_monitors, int *out_count);

// Get current brightness level (0-100). Returns DDC_ERR_* on failure.
int monitor_get_brightness(uint32_t display_id, BrightnessState *out_state);

// Set brightness level (0-100). Returns DDC_ERR_* on failure.
int monitor_set_brightness(uint32_t display_id, uint32_t level);

// Get monitor name from EDID/manufacturer data.
int monitor_get_name(uint32_t display_id, char *out_name, int name_len);

// Free the monitor list allocated by monitor_discover().
void monitor_free_list(MonitorInfo *monitors, int count);

// Get a human-readable error string for a DDC_ERR_* code.
const char *ddc_error_string(int error);

#endif /* DDC_CI_H */
