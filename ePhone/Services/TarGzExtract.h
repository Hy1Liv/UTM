//
//  TarGzExtract.h
//  ePhone
//
//  Streaming .tar.gz extractor backed by the system zlib. Used by the
//  OpenHarmony QEMU image, which upstream publishes as a multi-gigabyte
//  tar.gz. Files are written to disk as they arrive and never held in memory.
//

#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Extracts a gzip-compressed tar archive at `archivePath` into
/// `destinationPath`. Regular files and folders are restored; links and
/// device nodes are skipped. Unsafe paths (absolute or with "..") fail the
/// whole extraction. Returns the number of regular files written, or -1 on
/// failure with a message in `errorBuffer`.
int64_t ephone_extract_tar_gz(const char *archivePath,
                              const char *destinationPath,
                              char * _Nullable errorBuffer,
                              size_t errorBufferSize);

NS_ASSUME_NONNULL_END
