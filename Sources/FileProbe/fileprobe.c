#include "fileprobe.h"
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

int64_t md_first_physical_offset(const char *path) {
    int descriptor = open(path, O_RDONLY);
    if (descriptor < 0) {
        return -1;
    }

    struct log2phys info = {0};
    int result = fcntl(descriptor, F_LOG2PHYS, &info);
    close(descriptor);

    if (result != 0) {
        return -1;
    }
    return (int64_t)info.l2p_devoffset;
}
