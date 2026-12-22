#define ZSTD_STATIC_LINKING_ONLY
#include "zstd.h"
#include "czstd_shim.h"
#include <sys/mman.h>

// Each decoder needs a window of several megabytes. malloc holds on to those after they are freed,
// which left a long scan with hundreds of idle megabytes, so take them from the kernel and give them back.
enum { HEADER = 16384 };

static void *pages_alloc(void *opaque, size_t size) {
    (void)opaque;
    char *p = mmap(0, size + HEADER, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (p == MAP_FAILED) return 0;
    *(size_t *)p = size + HEADER;
    return p + HEADER;
}

static void pages_free(void *opaque, void *address) {
    (void)opaque;
    if (!address) return;
    char *p = (char *)address - HEADER;
    munmap(p, *(size_t *)p);
}

ZSTD_DStream *czstd_create_dstream(void) {
    ZSTD_customMem mem = { pages_alloc, pages_free, 0 };
    return ZSTD_createDStream_advanced(mem);
}
