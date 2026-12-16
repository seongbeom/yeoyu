#include <stdint.h>
#include <sys/types.h>
typedef struct {
    uint32_t user, sys, nice, idle;
    int pressure;
    int64_t spare, swap, freeDisk, readBytes, writeBytes, compressed;
} Counters;
Counters counters(void);
typedef struct {
    pid_t pid, parent;
    uint64_t birth, ns, rss, footprint;
    char name[64];
} Row;
uint64_t birth(pid_t pid);
int directory_for(pid_t pid, uint64_t expected, char *out, size_t size);
int rows(Row *out, int count, int detailed);
void trap_cancel(void);
int cancellation(void);
int spawn_job(char *const *argv, pid_t *child);
void wait_for_exit(const pid_t *pids, int n);
