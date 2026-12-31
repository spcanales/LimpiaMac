#pragma once
#include <sys/stat.h>
#include <stdint.h>
#include <stddef.h>

// Synchronous callbacks only. Strings and stat pointers expire on return.
// Check returns 1 to cancel; acceptDirectory and file return 1 to accept.
typedef enum {
    LMCheck = 0, LMAcceptDirectory, LMEnter, LMLeave, LMFile,
    LMError, LMDepth, LMReplaced, LMFolder
} LMEvent;
typedef int32_t (*LMVisitor)(void *, LMEvent, const char *, const struct stat *, int64_t, int64_t);
typedef struct {
    int64_t skipped, observed, bytes;
} LMTotals;
typedef struct LMSession LMSession;
LMSession *lm_session(void);
void lm_free(LMSession *session);
// A null plan selects the personal-file walker. Root descriptors are borrowed.
int32_t lm_walk(LMSession *, int32_t fd, const uint8_t *plan, size_t length, int64_t minimum,
                LMTotals *, LMVisitor, void *context);
int32_t lm_sha256(int32_t fd, int64_t size, uint8_t *digest, int32_t (*cancel)(void *), void *context);
typedef struct {
    int32_t device;
    uint64_t inode;
    int64_t size, mtime, mnsec, ctime, cnsec, allocated, cutoff;
} LMStamp;
int32_t lm_remove(const char *root, const char *relative, const uint64_t *directories,
                  size_t depth, const LMStamp *stamp);
