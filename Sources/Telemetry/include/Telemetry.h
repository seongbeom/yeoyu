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
    int64_t readBytes, writeBytes;
    char name[64];
} Row;
uint64_t birth(pid_t pid);
pid_t hook_host(uint64_t *started);
int directory_for(pid_t pid, uint64_t expected, char *out, size_t size);
int rows(Row *out, int count, int detailed);
void trap_cancel(void);
int cancellation(void);
int spawn_job(char *const *argv, pid_t *child);
void wait_for_exit(const pid_t *pids, int n);
int listening_ports(pid_t pid, uint64_t expected, uint16_t *ports, int capacity);
int task_priority(pid_t pid, uint64_t expected);
// A priority change returns zero, an errno, or one of these precondition failures.
#define PRIORITY_SKIPPED (-1)
#define PRIORITY_LISTENER (-2)
#define PRIORITY_PORTS_UNKNOWN (-3)
int change_priority(pid_t pid, uint64_t expected, int lower);
int same_parent_executable(void);
// User-owned, same process birth, not a foreground terminal process.
int may_request_exit(pid_t pid, uint64_t expected);
int request_exit(pid_t pid, uint64_t expected);
int may_idle_exit(pid_t pid, uint64_t expected);
