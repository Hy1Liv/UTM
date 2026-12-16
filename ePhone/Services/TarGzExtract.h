//
//  TarGzExtract.h
//  ePhone
//
//  Streaming .tar.gz extractor backed by the system zlib. Used by the
//  OpenHarmony QEMU image, which upstream publishes as a multi-gigabyte
//  tar.gz. Files are written to disk as they arrive and never held in memory.
//  Pure C so the same file can be compiled and tested on Linux.
//

#ifndef EPHONE_TAR_GZ_EXTRACT_H
#define EPHONE_TAR_GZ_EXTRACT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Extracts a gzip-compressed tar archive at `archivePath` into
/// `destinationPath`. Regular files and folders are restored; links and
/// device nodes are skipped. Unsafe paths (absolute or with "..") fail the
/// whole extraction. Returns the number of regular files written, or -1 on
/// failure with a message in `errorBuffer`.
int64_t ephone_extract_tar_gz(const char *archivePath,
                              const char *destinationPath,
                              char *errorBuffer,
                              size_t errorBufferSize);

#ifdef __cplusplus
}
#endif

#endif /* EPHONE_TAR_GZ_EXTRACT_H */
