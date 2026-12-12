/*
 * ep_ios_boot.c
 * ePhone
 *
 * First stage of an iPhone OS boot: IMG3 unwrap, LZSS decode, ARM Mach-O
 * segment load. Written for this project from public format documentation.
 * No code is copied from another emulator or from Apple.
 */

#include "ep_ios_boot.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define EP_IMG3_MAGIC 0x496D6733u   /* 'Img3' */
#define EP_LZSS_MAGIC0 0x636F6D70u  /* 'comp' */
#define EP_LZSS_MAGIC1 0x6C7A7373u  /* 'lzss' */
#define EP_MACHO_MAGIC 0xFEEDFACEu  /* 32-bit, little endian on ARM */

#define EP_MACHO_HEADER_SIZE 28u
#define EP_LC_SEGMENT 0x00000001u
#define EP_LC_UNIXTHREAD 0x00000005u
#define EP_ARM_THREAD_STATE 1u
#define EP_ARM_THREAD_WORDS 17u

#define EP_LZSS_HEADER_SIZE 0x180u
#define EP_LZSS_WINDOW 4096u
#define EP_LZSS_MAX_MATCH 18u
#define EP_LZSS_MAX_OUTPUT (64u * 1024u * 1024u)

/* Kernel link bases: iOS 3.x uses 0xC0000000, iOS 4 and later 0x80000000. */
#define EP_IOS_KERNEL_VA_BASE_3X 0xC0000000u
#define EP_IOS_KERNEL_VA_BASE_4X 0x80000000u

static uint32_t read_be32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint32_t read_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void set_error(char *error, size_t error_len, const char *text)
{
    if (error == NULL || error_len == 0) return;
    snprintf(error, error_len, "%s", text);
}

static uint32_t adler32(const uint8_t *data, size_t length)
{
    uint32_t a = 1u;
    uint32_t b = 0u;
    size_t i;
    for (i = 0; i < length; i++) {
        a = (a + data[i]) % 65521u;
        b = (b + a) % 65521u;
    }
    return (b << 16) | a;
}

EPIosBootError ep_ios_img3_unwrap(const uint8_t *bytes,
                                  size_t length,
                                  const uint8_t **data,
                                  size_t *size,
                                  char type[5],
                                  char *error,
                                  size_t error_len)
{
    if (bytes == NULL || data == NULL || size == NULL) {
        set_error(error, error_len, "the image buffer is empty");
        return EP_IOS_ERR_TOO_SMALL;
    }
    if (type != NULL) type[0] = '\0';
    *data = bytes;
    *size = length;

    if (length < 4u || read_be32(bytes) != EP_IMG3_MAGIC) {
        return EP_IOS_OK; /* Not IMG3: a raw image can pass through. */
    }
    if (length < 20u) {
        set_error(error, error_len, "the IMG3 header is cut short");
        return EP_IOS_ERR_IMG3_TRUNCATED;
    }

    uint32_t full_size = read_be32(bytes + 4);
    if (full_size < 20u || full_size > length) {
        set_error(error, error_len, "the IMG3 size is outside the file");
        return EP_IOS_ERR_IMG3_TRUNCATED;
    }

    size_t offset = 20u;
    const uint8_t *found = NULL;
    size_t found_size = 0;

    while (offset + 12u <= full_size) {
        uint32_t tag = read_be32(bytes + offset);
        uint32_t tag_size = read_be32(bytes + offset + 4);
        if (tag_size < 12u || (size_t)tag_size > full_size - offset) {
            set_error(error, error_len, "an IMG3 tag has a bad size");
            return EP_IOS_ERR_IMG3_TLV;
        }
        if (tag == 0x44415441u) { /* 'DATA' */
            found = bytes + offset + 12u;
            found_size = tag_size - 12u;
        } else if (tag == 0x54595045u && type != NULL) { /* 'TYPE' */
            if (tag_size >= 16u) {
                type[0] = (char)bytes[offset + 12u];
                type[1] = (char)bytes[offset + 13u];
                type[2] = (char)bytes[offset + 14u];
                type[3] = (char)bytes[offset + 15u];
                type[4] = '\0';
            }
        }
        offset += tag_size;
    }

    if (found == NULL) {
        set_error(error, error_len, "the IMG3 has no DATA tag");
        return EP_IOS_ERR_IMG3_NO_DATA;
    }
    *data = found;
    *size = found_size;
    return EP_IOS_OK;
}

EPIosBootError ep_ios_lzss_decompress(const uint8_t *bytes,
                                      size_t length,
                                      uint8_t **out,
                                      size_t *out_size,
                                      char *error,
                                      size_t error_len)
{
    if (out != NULL) *out = NULL;
    if (out_size != NULL) *out_size = 0;
    if (bytes == NULL || out == NULL || out_size == NULL) return EP_IOS_ERR_TOO_SMALL;

    if (length < 8u ||
        read_be32(bytes) != EP_LZSS_MAGIC0 ||
        read_be32(bytes + 4) != EP_LZSS_MAGIC1) {
        return EP_IOS_OK; /* Not LZSS: a raw image can pass through. */
    }
    if (length < EP_LZSS_HEADER_SIZE + 4u) {
        set_error(error, error_len, "the LZSS header is cut short");
        return EP_IOS_ERR_LZSS_HEADER;
    }

    uint32_t checksum = read_be32(bytes + 8);
    uint32_t declared = read_be32(bytes + 12);
    uint32_t compressed = read_be32(bytes + 16);
    if (declared == 0u || declared > EP_LZSS_MAX_OUTPUT) {
        set_error(error, error_len, "the LZSS output size is invalid");
        return EP_IOS_ERR_LZSS_HEADER;
    }
    if ((size_t)compressed > length - EP_LZSS_HEADER_SIZE || compressed == 0u) {
        set_error(error, error_len, "the LZSS data size is outside the file");
        return EP_IOS_ERR_LZSS_HEADER;
    }

    uint8_t *buffer = (uint8_t *)malloc(declared);
    if (buffer == NULL) {
        set_error(error, error_len, "not enough memory for the LZSS output");
        return EP_IOS_ERR_NO_MEMORY;
    }

    /* Okumura LZSS with a 4 KiB ring, pre-filled with spaces. */
    uint8_t window[EP_LZSS_WINDOW];
    memset(window, ' ', EP_LZSS_WINDOW - EP_LZSS_MAX_MATCH);
    memset(window + (EP_LZSS_WINDOW - EP_LZSS_MAX_MATCH), 0, EP_LZSS_MAX_MATCH);

    const uint8_t *src = bytes + EP_LZSS_HEADER_SIZE;
    const uint8_t *src_end = src + compressed;
    size_t cursor = EP_LZSS_WINDOW - EP_LZSS_MAX_MATCH;
    size_t written = 0;
    unsigned flags = 0;

    while (written < declared) {
        flags >>= 1;
        if ((flags & 0x100u) == 0u) {
            if (src >= src_end) {
                free(buffer);
                set_error(error, error_len, "the LZSS stream ends early");
                return EP_IOS_ERR_LZSS_TRUNCATED;
            }
            flags = (unsigned)*src++ | 0xFF00u;
        }

        if ((flags & 1u) != 0u) {
            if (src >= src_end) {
                free(buffer);
                set_error(error, error_len, "the LZSS literal is cut short");
                return EP_IOS_ERR_LZSS_TRUNCATED;
            }
            uint8_t literal = *src++;
            buffer[written++] = literal;
            window[cursor] = literal;
            cursor = (cursor + 1u) & (EP_LZSS_WINDOW - 1u);
        } else {
            if (src + 2u > src_end) {
                free(buffer);
                set_error(error, error_len, "the LZSS match is cut short");
                return EP_IOS_ERR_LZSS_TRUNCATED;
            }
            size_t position = (size_t)src[0];
            size_t match_length = (size_t)src[1];
            position |= (match_length & 0xF0u) << 4;
            match_length = (match_length & 0x0Fu) + 3u;
            src += 2u;

            if (match_length > declared - written) {
                free(buffer);
                set_error(error, error_len, "the LZSS match runs past the output");
                return EP_IOS_ERR_LZSS_RANGE;
            }
            size_t i;
            for (i = 0; i < match_length; i++) {
                uint8_t value = window[(cursor - position - 1u) & (EP_LZSS_WINDOW - 1u)];
                buffer[written++] = value;
                window[cursor] = value;
                cursor = (cursor + 1u) & (EP_LZSS_WINDOW - 1u);
            }
        }
    }

    if (adler32(buffer, declared) != checksum) {
        free(buffer);
        set_error(error, error_len, "the LZSS checksum does not match");
        return EP_IOS_ERR_LZSS_CHECKSUM;
    }

    *out = buffer;
    *out_size = declared;
    return EP_IOS_OK;
}

/* Maps a kernel link address to a physical machine address. */
static int map_kernel_address(uint32_t vmaddr, uint32_t *physical)
{
    uint32_t address = vmaddr;
    if (vmaddr >= EP_IOS_KERNEL_VA_BASE_3X) {
        address = EP_RAM_BASE + (vmaddr - EP_IOS_KERNEL_VA_BASE_3X);
    } else if (vmaddr >= EP_IOS_KERNEL_VA_BASE_4X) {
        address = EP_RAM_BASE + (vmaddr - EP_IOS_KERNEL_VA_BASE_4X);
    }
    if (address < EP_RAM_BASE || address >= EP_RAM_BASE + EP_RAM_SIZE) return -1;
    *physical = address;
    return 0;
}

EPIosBootError ep_ios_boot_load_kernel(EPBus *bus,
                                       const uint8_t *bytes,
                                       size_t length,
                                       EPIosBootReport *report)
{
    char error[sizeof(report->error)];
    const uint8_t *payload = NULL;
    size_t payload_size = 0;
    uint8_t *decompressed = NULL;
    size_t image_size = 0;
    EPIosBootError result;

    if (report == NULL) return EP_IOS_ERR_TOO_SMALL;
    memset(report, 0, sizeof(*report));
    error[0] = '\0';

    if (bus == NULL || bytes == NULL || length < 4u) {
        memset(report->error, 0, sizeof(report->error));
        set_error(report->error, sizeof(report->error), "the image buffer is empty");
        return EP_IOS_ERR_TOO_SMALL;
    }

    result = ep_ios_img3_unwrap(bytes, length, &payload, &payload_size,
                                report->container, error, sizeof(error));
    if (result != EP_IOS_OK) {
        set_error(report->error, sizeof(report->error), error);
        return result;
    }

    result = ep_ios_lzss_decompress(payload, payload_size, &decompressed,
                                    &image_size, error, sizeof(error));
    if (result != EP_IOS_OK) {
        set_error(report->error, sizeof(report->error), error);
        return result;
    }

    const uint8_t *image = decompressed != NULL ? decompressed : payload;
    size_t image_length = decompressed != NULL ? image_size : payload_size;
    report->image_size = (uint32_t)image_length;

    if (image_length < EP_MACHO_HEADER_SIZE) {
        free(decompressed);
        set_error(report->error, sizeof(report->error), "the kernel image is too small");
        return EP_IOS_ERR_TOO_SMALL;
    }
    if (read_le32(image) != EP_MACHO_MAGIC) {
        free(decompressed);
        set_error(report->error, sizeof(report->error),
                  "the kernel image is not a 32-bit Mach-O");
        return EP_IOS_ERR_NOT_MACHO;
    }
    if (read_le32(image + 4) != 12u) { /* CPU_TYPE_ARM */
        free(decompressed);
        set_error(report->error, sizeof(report->error), "the Mach-O is not an ARM image");
        return EP_IOS_ERR_NOT_ARM;
    }

    uint32_t command_count = read_le32(image + 16);
    uint32_t command_bytes = read_le32(image + 20);
    if (command_bytes > image_length - EP_MACHO_HEADER_SIZE) {
        free(decompressed);
        set_error(report->error, sizeof(report->error), "the Mach-O command block is cut short");
        return EP_IOS_ERR_MACHO_TRUNCATED;
    }

    size_t offset = EP_MACHO_HEADER_SIZE;
    uint32_t loaded_segments = 0;
    uint32_t entry = 0;
    uint32_t stack = 0;
    uint32_t load_base = 0xFFFFFFFFu;
    uint32_t load_end = 0;

    uint32_t index;
    for (index = 0; index < command_count; index++) {
        if (offset + 8u > image_length) {
            free(decompressed);
            set_error(report->error, sizeof(report->error), "a Mach-O command is cut short");
            return EP_IOS_ERR_MACHO_TRUNCATED;
        }
        uint32_t command = read_le32(image + offset);
        uint32_t command_size = read_le32(image + offset + 4);
        if (command_size < 8u || (size_t)command_size > image_length - offset) {
            free(decompressed);
            set_error(report->error, sizeof(report->error), "a Mach-O command has a bad size");
            return EP_IOS_ERR_MACHO_TRUNCATED;
        }

        if (command == EP_LC_SEGMENT && command_size >= 56u) {
            uint32_t vmaddr = read_le32(image + offset + 24);
            uint32_t vmsize = read_le32(image + offset + 28);
            uint32_t fileoff = read_le32(image + offset + 32);
            uint32_t filesize = read_le32(image + offset + 36);

            if ((size_t)fileoff > image_length || (size_t)filesize > image_length - (size_t)fileoff) {
                free(decompressed);
                set_error(report->error, sizeof(report->error),
                          "a kernel segment points outside the image");
                return EP_IOS_ERR_SEGMENT_RANGE;
            }

            if (filesize > 0u) {
                uint32_t physical = 0;
                if (map_kernel_address(vmaddr, &physical) != 0 ||
                    (size_t)filesize > (size_t)EP_RAM_SIZE - (physical - EP_RAM_BASE)) {
                    free(decompressed);
                    set_error(report->error, sizeof(report->error),
                              "a kernel segment is outside machine RAM");
                    return EP_IOS_ERR_SEGMENT_RANGE;
                }
                memcpy(bus->ram + (physical - EP_RAM_BASE), image + fileoff, filesize);
                loaded_segments++;
                report->bytes += filesize;
                if (physical < load_base) load_base = physical;
                if (physical + filesize > load_end) load_end = physical + filesize;

                if (filesize < vmsize) {
                    uint32_t zero_length = vmsize - filesize;
                    if ((size_t)zero_length > (size_t)EP_RAM_SIZE - (physical - EP_RAM_BASE) - filesize) {
                        zero_length = (uint32_t)((size_t)EP_RAM_SIZE - (physical - EP_RAM_BASE) - filesize);
                    }
                    memset(bus->ram + (physical - EP_RAM_BASE) + filesize, 0, zero_length);
                    if (physical + filesize + zero_length > load_end) {
                        load_end = physical + filesize + zero_length;
                    }
                }
            }
        } else if (command == EP_LC_UNIXTHREAD && command_size >= 16u) {
            uint32_t flavor = read_le32(image + offset + 8);
            uint32_t count = read_le32(image + offset + 12);
            if (flavor == EP_ARM_THREAD_STATE && count >= EP_ARM_THREAD_WORDS &&
                (size_t)command_size >= 16u + EP_ARM_THREAD_WORDS * 4u) {
                const uint8_t *state = image + offset + 16;
                stack = read_le32(state + 13u * 4u);
                entry = read_le32(state + 15u * 4u);
            }
        }

        offset += command_size;
    }

    free(decompressed);

    if (loaded_segments == 0u) {
        set_error(report->error, sizeof(report->error), "the kernel has no loadable segment");
        return EP_IOS_ERR_NO_SEGMENTS;
    }
    if (entry == 0u) {
        set_error(report->error, sizeof(report->error), "the kernel has no ARM entry point");
        return EP_IOS_ERR_NO_ENTRY;
    }

    uint32_t physical_entry = 0;
    if (map_kernel_address(entry, &physical_entry) != 0) {
        set_error(report->error, sizeof(report->error),
                  "the kernel entry point is outside machine RAM");
        return EP_IOS_ERR_SEGMENT_RANGE;
    }
    uint32_t physical_stack = 0;
    if (stack != 0u) {
        if (map_kernel_address(stack, &physical_stack) != 0) {
            physical_stack = 0; /* A bad stack is reported, but the load stands. */
        }
    }

    report->entry = physical_entry;
    report->stack = physical_stack;
    report->load_base = load_base;
    report->load_end = load_end;
    return EP_IOS_OK;
}
