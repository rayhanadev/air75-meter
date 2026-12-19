#ifndef AIR75_USB_H
#define AIR75_USB_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Synchronous, blocking calls. Run on a worker thread. Zero means success.
// Pass a writable error buffer (1024 bytes recommended) or NULL and 0.
// On failure, a non-empty buffer receives a NUL-terminated UTF-8 message.
// Probe never enters update mode. It returns a nonzero location on success.
int32_t air75_probe(uint32_t *location, char *error, size_t error_len);

// Progress is optional. Calls occur on this same thread, never concurrently.
// Phases 1..5 mean entering updater, erasing, writing, verifying, rebooting.
// done and total count blocks in phases 3 and 4, a single step otherwise.
// Pass the location from the most recent successful probe. Each install
// attempt consumes that probe. The firmware buffer must contain the exact
// stock or patched ANSI 2.0.2.8 image.
// Keep all buffers valid and disjoint until return. Do not reenter from progress.
typedef void (*air75_progress_t)(int32_t phase, int32_t done, int32_t total);
int32_t air75_install(uint32_t location, const uint8_t *image, size_t length,
                      air75_progress_t progress, char *error, size_t error_len);

#ifdef __cplusplus
}
#endif
#endif
