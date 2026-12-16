//
//  TarGzExtract.c
//  ePhone
//
//  Pure C streaming tar.gz reader. It handles ustar names, GNU long names
//  and PAX path records, checks tar header checksums and the gzip CRC/trailer,
//  rejects unsafe paths and writes regular files straight to disk.
//

#include "TarGzExtract.h"

#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <zlib.h>

#if defined(__linux__)
#include <sys/vfs.h>
#else
#include <sys/mount.h>
#endif

static void ephoneTarSetError(char *buffer, size_t size, const char *message) {
    if (buffer == NULL || size == 0) {
        return;
    }
    snprintf(buffer, size, "%s", message ? message : "The tar.gz archive could not be read.");
}

static void ephoneTarSetErrorFormat(char *buffer, size_t size, const char *format, ...) {
    if (buffer == NULL || size == 0) {
        return;
    }
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(buffer, size, format, arguments);
    va_end(arguments);
}

static int ephoneTarReadExact(gzFile file, uint8_t *buffer, size_t length, size_t *readOut) {
    size_t total = 0;
    while (total < length) {
        size_t remaining = length - total;
        unsigned int chunk = (unsigned int)(remaining < 262144 ? remaining : 262144);
        int got = gzread(file, buffer + total, chunk);
        if (got < 0) {
            return -1;
        }
        if (got == 0) {
            break;
        }
        total += (size_t)got;
    }
    *readOut = total;
    return 0;
}

static int ephoneTarSkip(gzFile file, uint64_t length, char *errorBuffer, size_t errorBufferSize) {
    uint8_t *scratch = malloc(65536);
    if (scratch == NULL) {
        ephoneTarSetError(errorBuffer, errorBufferSize, "Out of memory while unpacking the archive.");
        return -1;
    }
    uint64_t remaining = length;
    int failed = 0;
    while (remaining > 0) {
        size_t wanted = (size_t)(remaining < 65536 ? remaining : 65536);
        size_t got = 0;
        if (ephoneTarReadExact(file, scratch, wanted, &got) != 0 || got != wanted) {
            ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive is damaged or truncated.");
            failed = 1;
            break;
        }
        remaining -= wanted;
    }
    free(scratch);
    return failed ? -1 : 0;
}

static int ephoneTarParseNumber(const unsigned char *field, size_t length, uint64_t *value) {
    if (length == 0) {
        return -1;
    }
    // GNU base-256 form for large sizes.
    if (field[0] & 0x80) {
        uint64_t result = (uint64_t)(field[0] & 0x7F);
        for (size_t i = 1; i < length; i++) {
            result = (result << 8) | field[i];
        }
        *value = result;
        return 0;
    }
    size_t i = 0;
    while (i < length && (field[i] == ' ' || field[i] == '\0')) {
        i++;
    }
    uint64_t result = 0;
    int sawDigit = 0;
    while (i < length && field[i] >= '0' && field[i] <= '7') {
        result = (result << 3) | (uint64_t)(field[i] - '0');
        sawDigit = 1;
        i++;
    }
    if (!sawDigit) {
        return -1;
    }
    *value = result;
    return 0;
}

static int ephoneTarChecksumOK(const unsigned char *header) {
    uint64_t stored = 0;
    if (ephoneTarParseNumber(header + 148, 8, &stored) != 0) {
        return 0;
    }
    uint64_t sum = 0;
    for (int i = 0; i < 512; i++) {
        sum += (i >= 148 && i < 156) ? (uint64_t)' ' : (uint64_t)header[i];
    }
    return sum == stored;
}

static int ephoneTarHeaderIsZero(const unsigned char *header) {
    for (int i = 0; i < 512; i++) {
        if (header[i] != 0) {
            return 0;
        }
    }
    return 1;
}

/// Joins `destinationPath` and the archive path. Rejects absolute paths and
/// any ".." component. Returns 0 on success.
static int ephoneTarSafePath(const char *archivePath,
                             const char *destinationPath,
                             char *output,
                             size_t outputSize) {
    if (archivePath == NULL || archivePath[0] == '\0') {
        return -1;
    }
    if (archivePath[0] == '/' || strchr(archivePath, '\\') != NULL) {
        return -1;
    }
    size_t length = strlen(destinationPath);
    if (length == 0 || length + 1 >= outputSize) {
        return -1;
    }
    memcpy(output, destinationPath, length + 1);
    while (length > 1 && output[length - 1] == '/') {
        output[--length] = '\0';
    }

    const char *cursor = archivePath;
    while (*cursor != '\0') {
        const char *slash = strchr(cursor, '/');
        size_t componentLength = slash ? (size_t)(slash - cursor) : strlen(cursor);
        if (componentLength == 0 || (componentLength == 1 && cursor[0] == '.')) {
            if (slash == NULL) {
                break;
            }
            cursor = slash + 1;
            continue;
        }
        if (componentLength == 2 && cursor[0] == '.' && cursor[1] == '.') {
            return -1;
        }
        if (length + 1 + componentLength + 1 > outputSize) {
            return -1;
        }
        output[length++] = '/';
        memcpy(output + length, cursor, componentLength);
        length += componentLength;
        output[length] = '\0';
        if (slash == NULL) {
            break;
        }
        cursor = slash + 1;
    }
    return 0;
}

static void ephoneTarCopyField(char *output, size_t outputSize, const unsigned char *field, size_t fieldLength) {
    size_t length = 0;
    while (length < fieldLength && field[length] != '\0') {
        length++;
    }
    while (length > 0 && (field[length - 1] == ' ' || field[length - 1] == '\n')) {
        length--;
    }
    if (length >= outputSize) {
        length = outputSize - 1;
    }
    memcpy(output, field, length);
    output[length] = '\0';
}

static int ephoneTarMakeDirectories(const char *path) {
    char scratch[4096];
    size_t length = strlen(path);
    if (length == 0 || length >= sizeof(scratch)) {
        return -1;
    }
    memcpy(scratch, path, length + 1);
    for (size_t i = 1; i <= length; i++) {
        if (scratch[i] == '/' || scratch[i] == '\0') {
            char saved = scratch[i];
            scratch[i] = '\0';
            if (scratch[0] != '\0') {
                if (mkdir(scratch, 0755) != 0 && errno != EEXIST) {
                    return -1;
                }
            }
            scratch[i] = saved;
        }
    }
    return 0;
}

/// Writes a parent folder for a file path, without creating the file itself.
static int ephoneTarMakeParents(const char *path) {
    char scratch[4096];
    size_t length = strlen(path);
    if (length == 0 || length >= sizeof(scratch)) {
        return -1;
    }
    memcpy(scratch, path, length + 1);
    char *lastSlash = strrchr(scratch, '/');
    if (lastSlash == NULL || lastSlash == scratch) {
        return 0;
    }
    *lastSlash = '\0';
    return ephoneTarMakeDirectories(scratch);
}

static int ephoneTarHasSpace(const char *folder, uint64_t bytes) {
    struct statfs info;
    if (statfs(folder, &info) != 0) {
        return 1;
    }
    uint64_t available = (uint64_t)info.f_bavail * (uint64_t)info.f_bsize;
    return bytes <= available;
}

/// Finds a "path=" record inside a PAX extended header. Returns a malloc'd
/// string, or NULL when there is no path record or the header is malformed.
static char *ephoneTarPaxPath(const uint8_t *data, size_t size) {
    size_t position = 0;
    while (position < size) {
        size_t length = 0;
        size_t digits = 0;
        while (position + digits < size && data[position + digits] >= '0' && data[position + digits] <= '9') {
            length = length * 10 + (size_t)(data[position + digits] - '0');
            digits++;
            if (length > 1000000) {
                return NULL;
            }
        }
        if (digits == 0 || length <= digits + 1 || position + length > size) {
            return NULL;
        }
        if (data[position + digits] != ' ') {
            return NULL;
        }
        const char *record = (const char *)(data + position + digits + 1);
        size_t recordLength = length - digits - 1;
        if (recordLength > 0 && record[recordLength - 1] == '\n') {
            recordLength--;
        }
        if (recordLength > 5 && strncmp(record, "path=", 5) == 0) {
            size_t pathLength = recordLength - 5;
            char *path = malloc(pathLength + 1);
            if (path == NULL) {
                return NULL;
            }
            memcpy(path, record + 5, pathLength);
            path[pathLength] = '\0';
            return path;
        }
        position += length;
    }
    return NULL;
}

int64_t ephone_extract_tar_gz(const char *archivePath,
                              const char *destinationPath,
                              char *errorBuffer,
                              size_t errorBufferSize) {
    if (errorBuffer != NULL && errorBufferSize > 0) {
        errorBuffer[0] = '\0';
    }
    if (archivePath == NULL || destinationPath == NULL) {
        ephoneTarSetError(errorBuffer, errorBufferSize, "Missing archive or destination path.");
        return -1;
    }

    gzFile file = gzopen(archivePath, "rb");
    if (file == NULL) {
        ephoneTarSetError(errorBuffer, errorBufferSize, "Cannot open the tar.gz archive.");
        return -1;
    }

    if (ephoneTarMakeDirectories(destinationPath) != 0) {
        gzclose(file);
        ephoneTarSetError(errorBuffer, errorBufferSize, "Cannot create the extraction folder.");
        return -1;
    }

    unsigned char *header = malloc(512);
    uint8_t *buffer = malloc(262144);
    if (header == NULL || buffer == NULL) {
        free(header);
        free(buffer);
        gzclose(file);
        ephoneTarSetError(errorBuffer, errorBufferSize, "Out of memory while unpacking the archive.");
        return -1;
    }

    char *pendingLongName = NULL;
    int64_t fileCount = 0;
    int failed = 0;

    while (!failed) {
        size_t got = 0;
        if (ephoneTarReadExact(file, header, 512, &got) != 0) {
            int zlibError = 0;
            const char *message = gzerror(file, &zlibError);
            ephoneTarSetErrorFormat(errorBuffer, errorBufferSize,
                                    "Cannot decompress the tar.gz archive: %s",
                                    message ? message : "zlib error");
            failed = 1;
            break;
        }
        if (got == 0) {
            break;
        }
        if (got != 512) {
            ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive is damaged or truncated.");
            failed = 1;
            break;
        }
        if (ephoneTarHeaderIsZero(header)) {
            break;
        }
        if (!ephoneTarChecksumOK(header)) {
            ephoneTarSetError(errorBuffer, errorBufferSize, "The tar header checksum is wrong. The archive is damaged.");
            failed = 1;
            break;
        }

        uint64_t size = 0;
        if (ephoneTarParseNumber(header + 124, 12, &size) != 0) {
            ephoneTarSetError(errorBuffer, errorBufferSize, "The tar entry size is not valid.");
            failed = 1;
            break;
        }
        uint64_t padding = (512 - (size % 512)) % 512;
        unsigned char typeFlag = header[156];

        // GNU long name entry: the next data block holds the real name.
        if (typeFlag == 'L') {
            if (size == 0 || size > 4096) {
                ephoneTarSetError(errorBuffer, errorBufferSize, "The tar long name entry is not valid.");
                failed = 1;
                break;
            }
            char *longName = malloc((size_t)size + 1);
            if (longName == NULL) {
                ephoneTarSetError(errorBuffer, errorBufferSize, "Out of memory while unpacking the archive.");
                failed = 1;
                break;
            }
            size_t nameBytes = 0;
            if (ephoneTarReadExact(file, (uint8_t *)longName, (size_t)size, &nameBytes) != 0
                || nameBytes != (size_t)size) {
                free(longName);
                ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive is damaged or truncated.");
                failed = 1;
                break;
            }
            longName[size] = '\0';
            size_t nameLength = strlen(longName);
            while (nameLength > 0 && (longName[nameLength - 1] == '\n' || longName[nameLength - 1] == '\0')) {
                longName[--nameLength] = '\0';
            }
            free(pendingLongName);
            pendingLongName = longName;
            if (ephoneTarSkip(file, padding, errorBuffer, errorBufferSize) != 0) {
                failed = 1;
            }
            continue;
        }

        // PAX extended headers: keep a path record, skip global headers.
        if (typeFlag == 'x' || typeFlag == 'g') {
            if (typeFlag == 'x' && size > 0 && size <= 65536) {
                uint8_t *pax = malloc((size_t)size);
                size_t paxBytes = 0;
                if (pax == NULL
                    || ephoneTarReadExact(file, pax, (size_t)size, &paxBytes) != 0
                    || paxBytes != (size_t)size) {
                    free(pax);
                    ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive is damaged or truncated.");
                    failed = 1;
                    break;
                }
                char *paxPath = ephoneTarPaxPath(pax, (size_t)size);
                if (paxPath != NULL) {
                    free(pendingLongName);
                    pendingLongName = paxPath;
                }
                free(pax);
            } else if (ephoneTarSkip(file, size, errorBuffer, errorBufferSize) != 0) {
                failed = 1;
                break;
            }
            if (ephoneTarSkip(file, padding, errorBuffer, errorBufferSize) != 0) {
                failed = 1;
            }
            continue;
        }

        char name[100];
        char prefix[155];
        ephoneTarCopyField(name, sizeof(name), header, 100);
        ephoneTarCopyField(prefix, sizeof(prefix), header + 345, 155);

        char combined[512];
        if (pendingLongName != NULL) {
            snprintf(combined, sizeof(combined), "%s", pendingLongName);
        } else if (prefix[0] != '\0') {
            snprintf(combined, sizeof(combined), "%s/%s", prefix, name);
        } else {
            snprintf(combined, sizeof(combined), "%s", name);
        }
        free(pendingLongName);
        pendingLongName = NULL;

        char outputPath[4096];
        if (ephoneTarSafePath(combined, destinationPath, outputPath, sizeof(outputPath)) != 0) {
            ephoneTarSetErrorFormat(errorBuffer, errorBufferSize,
                                    "The archive contains an unsafe path: %s", combined);
            failed = 1;
            break;
        }

        if (typeFlag == '5') {
            if (ephoneTarMakeDirectories(outputPath) != 0) {
                ephoneTarSetError(errorBuffer, errorBufferSize, "Cannot create an archive folder.");
                failed = 1;
                break;
            }
            if (ephoneTarSkip(file, size + padding, errorBuffer, errorBufferSize) != 0) {
                failed = 1;
            }
            continue;
        }

        if (typeFlag == '0' || typeFlag == '\0' || typeFlag == '7') {
            if (ephoneTarMakeParents(outputPath) != 0) {
                ephoneTarSetError(errorBuffer, errorBufferSize, "Cannot create an archive folder.");
                failed = 1;
                break;
            }
            if (!ephoneTarHasSpace(destinationPath, size)) {
                ephoneTarSetError(errorBuffer, errorBufferSize,
                                  "Not enough free space to unpack the image. Free some space and try again.");
                failed = 1;
                break;
            }
            FILE *output = fopen(outputPath, "wb");
            if (output == NULL) {
                ephoneTarSetErrorFormat(errorBuffer, errorBufferSize,
                                        "Cannot write the extracted file: %s", strerror(errno));
                failed = 1;
                break;
            }
            uint64_t remaining = size;
            while (remaining > 0) {
                size_t wanted = (size_t)(remaining < 262144 ? remaining : 262144);
                size_t received = 0;
                if (ephoneTarReadExact(file, buffer, wanted, &received) != 0 || received != wanted) {
                    ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive is damaged or truncated.");
                    failed = 1;
                    break;
                }
                if (fwrite(buffer, 1, wanted, output) != wanted) {
                    if (errno == ENOSPC) {
                        ephoneTarSetError(errorBuffer, errorBufferSize, "Not enough free space to unpack the image.");
                    } else {
                        ephoneTarSetError(errorBuffer, errorBufferSize, "Cannot write the extracted file.");
                    }
                    failed = 1;
                    break;
                }
                remaining -= wanted;
            }
            if (fclose(output) != 0 && !failed) {
                ephoneTarSetError(errorBuffer, errorBufferSize,
                                  "Cannot close the extracted file. The disk may be full.");
                failed = 1;
            }
            if (failed) {
                remove(outputPath);
                break;
            }
            chmod(outputPath, 0644);
            fileCount++;
            if (ephoneTarSkip(file, padding, errorBuffer, errorBufferSize) != 0) {
                failed = 1;
            }
            continue;
        }

        // Links and other special entries are skipped; the images we need are
        // regular files.
        if (ephoneTarSkip(file, size + padding, errorBuffer, errorBufferSize) != 0) {
            failed = 1;
        }
    }

    // Drain the rest of the gzip stream so zlib checks the CRC and trailer.
    if (!failed) {
        for (;;) {
            int drained = gzread(file, buffer, 262144);
            if (drained < 0) {
                int zlibError = 0;
                const char *message = gzerror(file, &zlibError);
                ephoneTarSetErrorFormat(errorBuffer, errorBufferSize,
                                        "Cannot decompress the tar.gz archive: %s",
                                        message ? message : "zlib error");
                failed = 1;
                break;
            }
            if (drained == 0) {
                break;
            }
        }
    }

    free(pendingLongName);
    free(header);
    free(buffer);
    int closeStatus = gzclose(file);
    if (!failed && closeStatus != Z_OK) {
        ephoneTarSetError(errorBuffer, errorBufferSize,
                          "The gzip checksum or trailer is wrong. The archive is damaged.");
        failed = 1;
    }

    if (failed) {
        return -1;
    }
    if (fileCount == 0) {
        ephoneTarSetError(errorBuffer, errorBufferSize, "The tar.gz archive has no files.");
        return -1;
    }
    return fileCount;
}
