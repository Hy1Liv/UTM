/*
 * ep_ios_boot.h
 * ePhone
 *
 * First stage of an iPhone OS boot in ePhone's own engine. It reads an Apple
 * kernelcache (optional IMG3 container, optional LZSS compression, ARM
 * Mach-O), copies the kernel segments into machine RAM and reports the entry
 * point and initial stack.
 *
 * This file is original work written from public file-format documentation.
 * It is a loader only. It writes the XNU handoff data, but it does not provide
 * the S5L8900 devices that a full iPhone OS boot needs.
 */

#ifndef EP_IOS_BOOT_H
#define EP_IOS_BOOT_H

#include <stddef.h>
#include <stdint.h>

#include "ep_bus.h"

/* Low RAM holds the handoff data; the kernel text starts at 0x08008000. */
#define EP_IOS_BOOT_ARGS_ADDR 0x08001000u
/* ARM boot_args: Revision..topOfKernelData, Boot_Video, machineType,
 * deviceTreeP, deviceTreeLength, CommandLine[256], bootFlags, memSizeActual. */
#define EP_IOS_BOOT_ARGS_SIZE 320u
#define EP_IOS_BOOT_ARGS_VIDEO 20u     /* Boot_Video, 24 bytes */
#define EP_IOS_BOOT_ARGS_MACHINE 44u
#define EP_IOS_BOOT_ARGS_TREE 48u
#define EP_IOS_BOOT_ARGS_TREE_LEN 52u
#define EP_IOS_BOOT_ARGS_CMDLINE 56u
#define EP_IOS_BOOT_ARGS_FLAGS 312u
#define EP_IOS_BOOT_ARGS_MEMSIZE 316u
#define EP_IOS_DEVICE_TREE_ADDR 0x08002000u
#define EP_IOS_DEVICE_TREE_MAX 0x1000u

typedef enum EPIosBootError {
    EP_IOS_OK = 0,
    EP_IOS_ERR_TOO_SMALL,
    EP_IOS_ERR_IMG3_TRUNCATED,
    EP_IOS_ERR_IMG3_TLV,
    EP_IOS_ERR_IMG3_NO_DATA,
    EP_IOS_ERR_LZSS_HEADER,
    EP_IOS_ERR_LZSS_TRUNCATED,
    EP_IOS_ERR_LZSS_RANGE,
    EP_IOS_ERR_LZSS_CHECKSUM,
    EP_IOS_ERR_NOT_MACHO,
    EP_IOS_ERR_NOT_ARM,
    EP_IOS_ERR_MACHO_TRUNCATED,
    EP_IOS_ERR_FAT_HEADER,
    EP_IOS_ERR_FAT_NO_ARM,
    EP_IOS_ERR_FAT_RANGE,
    EP_IOS_ERR_SEGMENT_RANGE,
    EP_IOS_ERR_BOOT_ARGS_RANGE,
    EP_IOS_ERR_NO_ENTRY,
    EP_IOS_ERR_NO_MEMORY,
    EP_IOS_ERR_NO_SEGMENTS
} EPIosBootError;

typedef struct EPIosBootReport {
    uint32_t entry;      /* physical address of the kernel entry point */
    uint32_t stack;      /* physical initial stack pointer, or 0 */
    uint32_t load_base;  /* lowest physical byte written */
    uint32_t load_end;   /* one past the highest physical byte written */
    uint32_t bytes;      /* bytes copied into RAM */
    uint32_t image_size; /* size of the decompressed kernel image */
    uint32_t boot_args;  /* physical address of the XNU boot_args copy, or 0 */
    uint32_t device_tree;/* physical address of the flattened device tree, or 0 */
    uint32_t device_tree_size;
    char container[5];   /* IMG3 type, for example "krnl", or empty */
    char error[144];     /* reason when the load fails */
} EPIosBootReport;

/*
 * Unwraps an IMG3 container. On success *data and *size point into `bytes`;
 * type receives the four-letter IMG3 type (or an empty string). Returns
 * EP_IOS_OK when the buffer is not IMG3 as well, so a raw image can pass
 * through; use the return code only for a damaged IMG3.
 */
EPIosBootError ep_ios_img3_unwrap(const uint8_t *bytes,
                                  size_t length,
                                  const uint8_t **data,
                                  size_t *size,
                                  char type[5],
                                  char *error,
                                  size_t error_len);

/*
 * Decompresses an Apple LZSS stream. The format is the 0x180-byte 'complzss'
 * header (big-endian Adler-32, decoded size, compressed size) followed by an
 * Okumura LZSS stream with a 4 KiB window and 18-byte matches. Flags are
 * LSB-first. If the buffer has no 'complzss' magic, *out is set to NULL and
 * EP_IOS_OK is returned so a raw image can pass through. The caller frees
 * *out with free().
 */
EPIosBootError ep_ios_lzss_decompress(const uint8_t *bytes,
                                      size_t length,
                                      uint8_t **out,
                                      size_t *out_size,
                                      char *error,
                                      size_t error_len);

/*
 * Loads a kernelcache into bus RAM and fills the report. Accepts an optional
 * IMG3 wrapper, optional LZSS compression, an optional fat Mach-O wrapper with
 * one ARM slice, and a 32-bit little-endian ARM Mach-O image. It also writes an
 * XNU boot_args copy and a minimal flattened device tree, and reports their
 * physical addresses. Fails closed: a bad field stops the load and leaves the
 * reason in report->error.
 */
EPIosBootError ep_ios_boot_load_kernel(EPBus *bus,
                                       const uint8_t *bytes,
                                       size_t length,
                                       EPIosBootReport *report);

#endif /* EP_IOS_BOOT_H */
