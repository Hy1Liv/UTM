/*
 * test_ios_boot.c
 * ePhone
 *
 * Host tests for the iPhone OS kernel loader: Apple LZSS (0x180-byte
 * 'complzss' header), IMG3 unwrap, 32-bit ARM Mach-O load and the engine
 * entry path. The fixtures are built by this file. No Apple firmware is used.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "EPEngine.h"
#include "ep_bus.h"
#include "ep_ios_boot.h"

static int failures = 0;

static void check(int condition, const char *message)
{
    if (condition) {
        printf("PASS  %s\n", message);
    } else {
        printf("FAIL  %s\n", message);
        failures++;
    }
}

static void put_le32(uint8_t *p, uint32_t value)
{
    p[0] = (uint8_t)(value & 0xFFu);
    p[1] = (uint8_t)((value >> 8) & 0xFFu);
    p[2] = (uint8_t)((value >> 16) & 0xFFu);
    p[3] = (uint8_t)((value >> 24) & 0xFFu);
}

static void put_be32(uint8_t *p, uint32_t value)
{
    p[0] = (uint8_t)((value >> 24) & 0xFFu);
    p[1] = (uint8_t)((value >> 16) & 0xFFu);
    p[2] = (uint8_t)((value >> 8) & 0xFFu);
    p[3] = (uint8_t)(value & 0xFFu);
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

static void put_segment(uint8_t *p,
                        uint32_t vmaddr,
                        uint32_t vmsize,
                        uint32_t fileoff,
                        uint32_t filesize,
                        uint32_t initprot)
{
    put_le32(p + 0, 0x1u);       /* LC_SEGMENT */
    put_le32(p + 4, 56u);
    memset(p + 8, 0, 16);
    put_le32(p + 24, vmaddr);
    put_le32(p + 28, vmsize);
    put_le32(p + 32, fileoff);
    put_le32(p + 36, filesize);
    put_le32(p + 40, 7u);        /* maxprot */
    put_le32(p + 44, initprot);
    put_le32(p + 48, 0u);        /* nsects */
    put_le32(p + 52, 0u);        /* flags */
}

/*
 * Builds a small ARM Mach-O with two segments and a thread command.
 * The first word at the entry is 0xFFFFFFFF so the engine stops on an
 * unsupported unconditional instruction instead of running random bytes.
 */
static size_t build_macho(uint8_t *buffer,
                          uint32_t text_vmaddr,
                          uint32_t stack_pointer,
                          uint32_t data_vmaddr)
{
    memset(buffer, 0, 0x1200);
    put_le32(buffer + 0, 0xFEEDFACEu);
    put_le32(buffer + 4, 12u);   /* CPU_TYPE_ARM */
    put_le32(buffer + 8, 0u);
    put_le32(buffer + 12, 2u);   /* MH_EXECUTE */
    put_le32(buffer + 16, 3u);   /* ncmds */
    put_le32(buffer + 20, 56u + 56u + 84u);
    put_le32(buffer + 24, 0u);

    put_segment(buffer + 28, text_vmaddr, 0x2000u, 0x1000u, 0x100u, 5u);
    put_segment(buffer + 84, data_vmaddr, 0x2000u, 0x1100u, 0x10u, 6u);

    uint8_t *thread = buffer + 140;
    put_le32(thread + 0, 0x5u);  /* LC_UNIXTHREAD */
    put_le32(thread + 4, 84u);
    put_le32(thread + 8, 1u);    /* ARM_THREAD_STATE */
    put_le32(thread + 12, 17u);
    put_le32(thread + 16 + 13u * 4u, stack_pointer); /* sp */
    put_le32(thread + 16 + 14u * 4u, text_vmaddr);   /* lr */
    put_le32(thread + 16 + 15u * 4u, text_vmaddr);   /* pc */
    put_le32(thread + 16 + 16u * 4u, 0x13u);         /* cpsr, SVC */

    memset(buffer + 0x1000, 0xFF, 0x100); /* condition 0xF stops the engine */
    memset(buffer + 0x1100, 0xCD, 0x10);
    return 0x1200u;
}

static size_t wrap_img3(uint8_t *out, const uint8_t *payload, size_t payload_size)
{
    size_t data_size = 12u + payload_size;
    size_t type_size = 16u;
    size_t total = 20u + data_size + type_size;

    memset(out, 0, total);
    put_be32(out + 0, 0x496D6733u);
    put_be32(out + 4, (uint32_t)total);
    put_be32(out + 8, (uint32_t)payload_size);
    put_be32(out + 12, 0u);
    memcpy(out + 16, "krnl", 4);

    put_be32(out + 20, 0x44415441u); /* DATA */
    put_be32(out + 24, (uint32_t)data_size);
    memcpy(out + 32, payload, payload_size);

    put_be32(out + 32 + payload_size, 0x54595045u); /* TYPE */
    put_be32(out + 36 + payload_size, (uint32_t)type_size);
    memcpy(out + 44 + payload_size, "krnl", 4);
    return total;
}

/* Apple LZSS: 0x180-byte header, big-endian fields, LSB-first literals. */
static size_t lzss_literal(uint8_t *out, const uint8_t *payload, size_t size, int corrupt)
{
    size_t group_count = (size + 7u) / 8u;
    size_t stream_size = group_count + size;
    size_t total = 0x180u + stream_size;
    size_t at = 0x180u;
    size_t i;

    memset(out, 0, total);
    memcpy(out + 0, "complzss", 8);
    put_be32(out + 8, adler32(payload, size) ^ (corrupt ? 1u : 0u));
    put_be32(out + 12, (uint32_t)size);
    put_be32(out + 16, (uint32_t)stream_size);

    for (i = 0; i < group_count; i++) {
        size_t remaining = size - i * 8u;
        size_t group = remaining < 8u ? remaining : 8u;
        out[at++] = (uint8_t)((1u << group) - 1u);
        memcpy(out + at, payload + i * 8u, group);
        at += group;
    }
    return total;
}

static void test_lzss_literal(void)
{
    const uint8_t source[] = "ePhone kernel bytes";
    uint8_t stream[0x400];
    size_t stream_size = lzss_literal(stream, source, sizeof(source) - 1u, 0);
    uint8_t *out = NULL;
    size_t out_size = 0;
    char error[64];

    EPIosBootError result = ep_ios_lzss_decompress(stream, stream_size, &out, &out_size,
                                                   error, sizeof(error));
    check(result == EP_IOS_OK, "LZSS literal stream decodes");
    check(out_size == sizeof(source) - 1u, "LZSS output size matches");
    check(out != NULL && memcmp(out, source, out_size) == 0, "LZSS output matches the source");
    free(out);

    stream_size = lzss_literal(stream, source, sizeof(source) - 1u, 1);
    out = NULL;
    result = ep_ios_lzss_decompress(stream, stream_size, &out, &out_size, error, sizeof(error));
    check(result == EP_IOS_ERR_LZSS_CHECKSUM, "LZSS rejects a bad Adler-32");
    check(out == NULL, "LZSS leaves no output on a checksum error");
}

static void test_lzss_match(void)
{
    const char *expected = "ABCABCABC";
    uint8_t stream[0x180 + 6];
    memset(stream, 0, sizeof(stream));
    memcpy(stream, "complzss", 8);
    put_be32(stream + 8, adler32((const uint8_t *)expected, 9));
    put_be32(stream + 12, 9u);
    put_be32(stream + 16, 6u);
    stream[0x180] = 0x07u; /* three literals, then a match */
    stream[0x181] = 'A';
    stream[0x182] = 'B';
    stream[0x183] = 'C';
    stream[0x184] = 0x02u; /* position 2 = three bytes back */
    stream[0x185] = 0x03u; /* length 6 */

    uint8_t *out = NULL;
    size_t out_size = 0;
    char error[64];
    EPIosBootError result = ep_ios_lzss_decompress(stream, sizeof(stream), &out, &out_size,
                                                   error, sizeof(error));
    check(result == EP_IOS_OK, "LZSS match stream decodes");
    check(out_size == 9u, "LZSS match output size is 9");
    check(out != NULL && memcmp(out, expected, 9) == 0, "LZSS match copies from the window");
    free(out);

    /* A stream that stops before the declared size must fail closed. */
    memset(stream, 0, sizeof(stream));
    memcpy(stream, "complzss", 8);
    put_be32(stream + 8, 0u);
    put_be32(stream + 12, 9u);
    put_be32(stream + 16, 2u);
    stream[0x180] = 0xFFu;
    stream[0x181] = 'A';
    out = NULL;
    result = ep_ios_lzss_decompress(stream, sizeof(stream), &out, &out_size, error, sizeof(error));
    check(result == EP_IOS_ERR_LZSS_TRUNCATED, "LZSS rejects a short stream");
}

static void test_raw_load(void)
{
    uint8_t image[0x1200];
    size_t image_size = build_macho(image, 0xC0008000u, 0xC000B000u, 0xC000A000u);

    EPBus bus;
    ep_bus_init(&bus);
    EPIosBootReport report;
    EPIosBootError result = ep_ios_boot_load_kernel(&bus, image, image_size, &report);

    check(result == EP_IOS_OK, "iOS 3 Mach-O kernel loads");
    check(report.entry == 0x08008000u, "entry maps through 0xC0000000 to RAM");
    check(report.stack == 0x0800B000u, "stack maps through 0xC0000000 to RAM");
    check(report.load_base == 0x08008000u, "load base is the first segment");
    check(report.load_end == 0x0800C000u, "load end covers both segments and their tails");
    check(report.bytes == 0x110u, "bytes copied match the file sizes");
    check(bus.ram[0x8000] == 0xFFu, "first segment is in RAM");
    check(bus.ram[0xA000] == 0xCDu, "second segment is in RAM");
    check(bus.ram[0xA010] == 0x00u, "the segment tail is zero-filled");

    /* iOS 4 moved the kernel link address to 0x80000000. */
    image_size = build_macho(image, 0x80008000u, 0x8000B000u, 0x8000A000u);
    result = ep_ios_boot_load_kernel(&bus, image, image_size, &report);
    check(result == EP_IOS_OK, "iOS 4 Mach-O kernel loads");
    check(report.entry == 0x08008000u, "entry maps through 0x80000000 to RAM");
    ep_bus_free(&bus);
}

static void test_img3_lzss_load(void)
{
    uint8_t image[0x1200];
    size_t image_size = build_macho(image, 0xC0008000u, 0xC000B000u, 0xC000A000u);

    uint8_t stream[0x2000];
    size_t stream_size = lzss_literal(stream, image, image_size, 0);

    uint8_t container[0x4000];
    size_t container_size = wrap_img3(container, stream, stream_size);

    EPBus bus;
    ep_bus_init(&bus);
    EPIosBootReport report;
    EPIosBootError result = ep_ios_boot_load_kernel(&bus, container, container_size, &report);

    check(result == EP_IOS_OK, "IMG3 with LZSS kernel loads");
    check(strcmp(report.container, "krnl") == 0, "IMG3 type is read");
    check(report.image_size == image_size, "decompressed size is reported");
    check(report.entry == 0x08008000u, "IMG3 entry is correct");
    check(bus.ram[0x8000] == 0xFFu, "IMG3 payload reaches RAM");
    ep_bus_free(&bus);
}

static void test_failures(void)
{
    uint8_t image[0x1200];
    size_t image_size = build_macho(image, 0xC0008000u, 0xC000B000u, 0xC000A000u);
    EPBus bus;
    ep_bus_init(&bus);
    EPIosBootReport report;

    /* Bad Mach-O magic. */
    image[0] = 0x00u;
    check(ep_ios_boot_load_kernel(&bus, image, image_size, &report) == EP_IOS_ERR_NOT_MACHO,
          "a bad Mach-O magic is rejected");
    check(report.error[0] != '\0', "the failure has a reason");
    image[0] = 0xCEu;

    /* Segment outside RAM. */
    size_t sized = build_macho(image, 0xC8008000u, 0xC800B000u, 0xC800A000u);
    check(ep_ios_boot_load_kernel(&bus, image, sized, &report) == EP_IOS_ERR_SEGMENT_RANGE,
          "a segment outside RAM is rejected");

    /* Truncated IMG3. */
    uint8_t container[0x4000];
    size_t container_size = wrap_img3(container, image, sized);
    put_be32(container + 4, (uint32_t)container_size + 0x100u);
    check(ep_ios_boot_load_kernel(&bus, container, container_size, &report) ==
              EP_IOS_ERR_IMG3_TRUNCATED,
          "a truncated IMG3 is rejected");

    /* LZSS size outside the file. */
    uint8_t stream[0x200];
    memset(stream, 0, sizeof(stream));
    memcpy(stream, "complzss", 8);
    put_be32(stream + 12, 1024u);
    put_be32(stream + 16, 0x1000u);
    check(ep_ios_boot_load_kernel(&bus, stream, sizeof(stream), &report) ==
              EP_IOS_ERR_LZSS_HEADER,
          "an LZSS data size outside the file is rejected");

    /* Empty buffer. */
    check(ep_ios_boot_load_kernel(&bus, NULL, 0, &report) == EP_IOS_ERR_TOO_SMALL,
          "an empty buffer is rejected");

    ep_bus_free(&bus);
}

static void test_engine_entry(void)
{
    EPEngine *engine = ep_engine_create();
    check(engine != NULL, "engine allocates for the kernel path");
    if (engine == NULL) return;

    uint8_t image[0x1200];
    size_t image_size = build_macho(image, 0xC0008000u, 0xC000B000u, 0xC000A000u);
    check(ep_engine_load_ios_kernel(engine, image, image_size) == 0, "engine loads the kernel");
    check(strncmp(ep_engine_status(engine), "kernel loaded", 13) == 0,
          "engine reports the loaded kernel");

    uint32_t registers[16];
    ep_engine_cpu_registers(engine, registers);
    check(registers[15] == 0x08008000u, "CPU program counter is the kernel entry");
    check(registers[13] == 0x0800B000u, "CPU stack pointer is the kernel stack");

    ep_engine_run(engine, 8);
    check(strncmp(ep_engine_status(engine), "fault:", 6) == 0,
          "the engine stops with a fault instead of pretending");

    ep_engine_restore_platform_test(engine);
    check(strcmp(ep_engine_status(engine), "ready") == 0,
          "the platform test can be restored");
    ep_engine_destroy(engine);
}

int main(void)
{
    test_lzss_literal();
    test_lzss_match();
    test_raw_load();
    test_img3_lzss_load();
    test_failures();
    test_engine_entry();

    if (failures != 0) {
        printf("%d kernel loader test(s) failed\n", failures);
        return 1;
    }
    printf("all kernel loader tests passed\n");
    return 0;
}
