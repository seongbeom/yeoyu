#include "Telemetry.h"
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <sys/event.h>
#include <sys/proc_info.h>
#include <libproc.h>
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <signal.h>
#include <spawn.h>
#include <crt_externs.h>
#include <unistd.h>

// IOBlockStorageDriver totals only, never add the child media counters again.
static int64_t number(CFDictionaryRef d, CFStringRef key) {
    CFNumberRef n = CFDictionaryGetValue(d,key);
    int64_t result = 0;
    if (n && CFGetTypeID(n)==CFNumberGetTypeID()) CFNumberGetValue(n,kCFNumberSInt64Type,&result);
    return result;
}
Counters counters(void) {
    Counters c = {.swap=-1,.spare=-1,.freeDisk=-1,.readBytes=-1,.writeBytes=-1,.compressed=-1};
    mach_port_t host = mach_host_self();
    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t size = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host,HOST_CPU_LOAD_INFO,(host_info_t)&cpu,&size)==KERN_SUCCESS) {
        c.user=cpu.cpu_ticks[CPU_STATE_USER]; c.sys=cpu.cpu_ticks[CPU_STATE_SYSTEM];
        c.nice=cpu.cpu_ticks[CPU_STATE_NICE]; c.idle=cpu.cpu_ticks[CPU_STATE_IDLE];
    }
    vm_statistics64_data_t vm;
    size=HOST_VM_INFO64_COUNT;
    if (host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&vm,&size)==KERN_SUCCESS) {
        c.spare=((int64_t)vm.free_count+vm.inactive_count)*vm_kernel_page_size;
        c.compressed=(int64_t)vm.compressor_page_count*vm_kernel_page_size;
    }
    mach_port_deallocate(mach_task_self(),host);
    size_t n=sizeof(c.pressure);
    sysctlbyname("kern.memorystatus_vm_pressure_level",&c.pressure,&n,NULL,0);
    struct xsw_usage swap;
    n=sizeof(swap);
    if (!sysctlbyname("vm.swapusage",&swap,&n,NULL,0)) c.swap=swap.xsu_used;
    struct statfs fs;
    if (!statfs("/System/Volumes/Data",&fs)) c.freeDisk=(int64_t)fs.f_bavail*fs.f_bsize;
    io_iterator_t iter;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter)==KERN_SUCCESS) {
        io_object_t driver;
        while ((driver=IOIteratorNext(iter))) {
            CFTypeRef stats=IORegistryEntryCreateCFProperty(driver,CFSTR("Statistics"),kCFAllocatorDefault,0);
            if (stats && CFGetTypeID(stats)==CFDictionaryGetTypeID()) {
                if (c.readBytes<0) c.readBytes=c.writeBytes=0;
                c.readBytes+=number(stats,CFSTR("Bytes (Read)"));
                c.writeBytes+=number(stats,CFSTR("Bytes (Write)"));
            }
            if (stats) CFRelease(stats);
            IOObjectRelease(driver);
        }
        IOObjectRelease(iter);
    }
    return c;
}
static uint64_t stamp(struct proc_bsdinfo *b) {
    if (b->pbi_uid!=getuid() || b->pbi_status==SZOMB) return 0;
    return b->pbi_start_tvsec*1000000ULL+b->pbi_start_tvusec;
}
uint64_t birth(pid_t pid) {
    struct proc_bsdinfo b;
    return pid>0 && proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&b,sizeof b)==sizeof b ? stamp(&b) : 0;
}
// A pre-upgrade Claude process may retain its old hook list. Identify only
// the immediate host, skipping shell wrappers. Never inspect argv or the env.
pid_t hook_host(uint64_t *started) {
    pid_t pid = getppid();
    *started = birth(getpid());
    for (int i = 0; i < 5 && pid > 1; i++) {
        struct proc_bsdinfo b;
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) != sizeof b || !stamp(&b)) return 0;
        const char *n = b.pbi_comm;
        if (strcmp(n,"sh") && strcmp(n,"bash") && strcmp(n,"zsh") &&
            strcmp(n,"fish") && strcmp(n,"dash")) return pid;
        if (!i) *started = stamp(&b);
        pid = b.pbi_ppid;
    }
    return 0;
}
int directory_for(pid_t pid, uint64_t expected, char *out, size_t size) {
    struct proc_vnodepathinfo info;
    if (!expected || expected != birth(pid) ||
        proc_pidinfo(pid,PROC_PIDVNODEPATHINFO,0,&info,sizeof info)!=sizeof info ||
        expected != birth(pid) || info.pvi_cdir.vip_path[0]!='/') return 0;
    return strlcpy(out,info.pvi_cdir.vip_path,size)<size;
}
int rows(Row *out, int count, int detailed) {
    pid_t pids[count];
    int length=proc_listallpids(pids,sizeof pids);
    mach_timebase_info_data_t time;
    mach_timebase_info(&time);
    int i=0;
    for (int j=0;j<length && j<count;j++) {
        struct proc_taskallinfo info;
        if (proc_pidinfo(pids[j],PROC_PIDTASKALLINFO,0,&info,sizeof info)!=sizeof info) continue;
        struct proc_bsdinfo *b=&info.pbsd;
        if (!stamp(b)) continue;
        Row *r=out+i++;
        r->pid=pids[j]; r->parent=b->pbi_ppid; r->birth=stamp(b);
        r->ns=(info.ptinfo.pti_total_user+info.ptinfo.pti_total_system)*(double)time.numer/time.denom;
        r->rss=info.ptinfo.pti_resident_size;
        r->footprint=0;
        r->readBytes=r->writeBytes=-1;
        if (detailed) {
            struct rusage_info_v2 usage = {0};
            if (proc_pid_rusage(r->pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) == 0 &&
                birth(r->pid) == r->birth) {
                r->footprint=usage.ri_phys_footprint;
                r->readBytes=usage.ri_diskio_bytesread;
                r->writeBytes=usage.ri_diskio_byteswritten;
            }
        }
        const char *name=b->pbi_name[0]?b->pbi_name:b->pbi_comm;
        // Some CLIs replace pbi_name at runtime. Trust the kernel's short
        // executable name for known CLIs, never process titles or argv.
        if (!strcmp(b->pbi_comm,"claude") || !strcmp(b->pbi_comm,"codex") ||
            !strcmp(b->pbi_comm,"antigravity")) name=b->pbi_comm;
        if (name[0]>='0' && name[0]<='9' && strspn(name,"0123456789.")==strlen(name)) {
            char exe[PROC_PIDPATHINFO_MAXSIZE];
            if (proc_pidpath(r->pid,exe,sizeof exe)>0 && strstr(exe,"/claude/versions/") &&
                birth(r->pid)==r->birth) name="claude";
        }
        strlcpy(r->name,name,sizeof r->name);
    }
    return i;
}

static volatile sig_atomic_t cancelled;
static void on_cancel(int signo) { cancelled=signo; }
void trap_cancel(void) {
    signal(SIGINT,on_cancel);
    signal(SIGTERM,on_cancel);
    signal(SIGHUP,on_cancel);
}
int cancellation(void) { return cancelled; }
// Preserve foreground terminal, stdin and argv. Pass the inherited environment
// straight through without copying its contents into the scheduler.
int spawn_job(char *const *argv,pid_t *child) {
    return posix_spawnp(child,argv[0],NULL,NULL,argv,*_NSGetEnviron());
}

void wait_for_exit(const pid_t *pids, int n) {
    int fd=kqueue();
    if (fd<0) {usleep(250000);return;}
    struct kevent changes[n], event;
    for (int i=0;i<n;i++) {
        EV_SET(&changes[i],pids[i],EVFILT_PROC,EV_ADD|EV_ONESHOT,NOTE_EXIT,0,NULL);
    }
    struct timespec delay={5,0};
    int result=kevent(fd,changes,n,&event,1,&delay);
    close(fd);
    if (result<0 || (result==1 && (event.flags & EV_ERROR))) usleep(50000);
}

// Export only TCP LISTEN ports. Never return peer data or inspect traffic.
// Keep descriptor work bounded even for a server with many connections.
#include <arpa/inet.h>
static int scan_ports(pid_t pid, uint64_t expected, uint16_t *ports, int capacity, int strict) {
    if (!expected || birth(pid) != expected || capacity <= 0) return -1;
    struct proc_fdinfo fds[1024];
    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, sizeof fds);
    if (bytes <= 0 || (strict && bytes == sizeof fds)) return -1;
    int count = 0, budget = 128;
    for (int i = 0; i < bytes / (int)sizeof(*fds) && count < capacity; ++i) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        if (--budget < 0) { if (strict) return -1; break; }
        struct socket_fdinfo socket;
        if (proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDSOCKETINFO,
                           &socket, sizeof socket) != sizeof socket) {
            if (strict) return -1;
            continue;
        }
        if (socket.psi.soi_kind != SOCKINFO_TCP) continue;
        struct tcp_sockinfo *tcp = &socket.psi.soi_proto.pri_tcp;
        if (tcp->tcpsi_state != TSI_S_LISTEN) continue;
        uint16_t port = ntohs((uint16_t)tcp->tcpsi_ini.insi_lport);
        if (port) ports[count++] = port;
    }
    return birth(pid) == expected ? count : -1;
}

int listening_ports(pid_t pid, uint64_t expected, uint16_t *ports, int capacity) {
    return scan_ports(pid, expected, ports, capacity, 0);
}

// On Darwin getpriority(PRIO_DARWIN_PROCESS) does not reliably report an
// external background policy. Read the effective task priority independently.
#include <sys/resource.h>
#include <errno.h>
int task_priority(pid_t pid, uint64_t expected) {
    struct proc_taskallinfo info;
    if (pid <= 1 || !expected ||
        proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, sizeof info) != sizeof info ||
        stamp(&info.pbsd) != expected) return -1;
    return info.ptinfo.pti_priority;
}

int change_priority(pid_t pid, uint64_t expected, int lower) {
    uint16_t port;
    if (pid == getpid() || pid == getppid()) return PRIORITY_SKIPPED;
    for (int attempt = 0; attempt < 2; attempt++) {
        if (lower) {
            int count = scan_ports(pid, expected, &port, 1, 1);
            if (count > 0) return PRIORITY_LISTENER;
            if (count < 0) {
                if (attempt == 0) continue;
                return PRIORITY_PORTS_UNKNOWN;
            }
        }
        if (task_priority(pid, expected) != (lower ? 31 : 4)) return PRIORITY_SKIPPED;
        if (setpriority(PRIO_DARWIN_PROCESS, pid, lower ? PRIO_DARWIN_BG : 0) == 0) return 0;
        int result = errno;
        if (result != EINTR && result != EAGAIN) return result;
    }
    return EAGAIN;
}

int same_parent_executable(void) {
    char parent[PROC_PIDPATHINFO_MAXSIZE], self[PROC_PIDPATHINFO_MAXSIZE];
    pid_t pid = getppid();
    return pid > 1 && birth(pid) != 0 &&
        proc_pidpath(pid, parent, sizeof parent) > 0 &&
        proc_pidpath(getpid(), self, sizeof self) > 0 && !strcmp(parent,self);
}

int may_request_exit(pid_t pid, uint64_t expected) {
    struct proc_bsdinfo b;
    if (pid <= 1 || pid == getpid() || pid == getppid() || !expected ||
        proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) != sizeof b ||
        stamp(&b) != expected || b.pbi_ruid != getuid()) return 0;
    if (b.pbi_flags & PROC_FLAG_CONTROLT) {
        if (!b.e_tpgid || b.e_tpgid == UINT32_MAX || b.pbi_pgid == b.e_tpgid) return 0;
    }
    return 1;
}

int request_exit(pid_t pid, uint64_t expected) {
    // No escalation, no process-group signals and no retries after PID reuse.
    return may_request_exit(pid, expected) && kill(pid, SIGTERM) == 0;
}

int may_idle_exit(pid_t pid, uint64_t expected) {
    uint16_t port;
    return may_request_exit(pid, expected) && scan_ports(pid, expected, &port, 1, 1) == 0;
}
