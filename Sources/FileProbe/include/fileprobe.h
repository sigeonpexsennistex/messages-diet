#ifndef FILEPROBE_H
#define FILEPROBE_H

#include <stdint.h>

/// The physical device offset of the first byte of the file, or -1 if unavailable.
/// Two APFS files that share blocks (clones) return the same offset.
int64_t md_first_physical_offset(const char *path);

#endif
