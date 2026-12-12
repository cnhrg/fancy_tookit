#include "SystemBridge.h"
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

double mv_uptime(void) {
    struct timespec value;
    clock_gettime(CLOCK_MONOTONIC, &value);
    return value.tv_sec + value.tv_nsec / 1e9;
}

MVSystemSample mv_system_sample(void) {
    MVSystemSample result = {0};
    host_cpu_load_info_data_t cpu;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    mach_port_t host = mach_host_self();
    result.cpu_error = host_statistics(host, HOST_CPU_LOAD_INFO,
                                      (host_info_t)&cpu, &count);
    if (!result.cpu_error) {
        result.user = cpu.cpu_ticks[CPU_STATE_USER];
        result.system = cpu.cpu_ticks[CPU_STATE_SYSTEM];
        result.nice = cpu.cpu_ticks[CPU_STATE_NICE];
        result.idle = cpu.cpu_ticks[CPU_STATE_IDLE];
    }

    vm_statistics64_data_t vm;
    count = HOST_VM_INFO64_COUNT;
    result.vm_error = host_statistics64(host, HOST_VM_INFO64,
                                       (host_info64_t)&vm, &count);
    vm_size_t page_size = 0;
    kern_return_t page_error = host_page_size(host, &page_size);
    mach_port_deallocate(mach_task_self(), host);
    if (!result.vm_error && page_error) result.vm_error = page_error;
    if (!result.vm_error) {
        result.internal_pages = vm.internal_page_count;
        result.purgeable_pages = vm.purgeable_count;
        result.wired_pages = vm.wire_count;
        result.compressor_pages = vm.compressor_page_count;
        result.swapins = vm.swapins;
        result.swapouts = vm.swapouts;
        result.page_size = page_size;
    }
    size_t size = sizeof(result.physical_bytes);
    if (sysctlbyname("hw.memsize", &result.physical_bytes, &size, NULL, 0) != 0
        && !result.vm_error) result.vm_error = errno;

    struct xsw_usage swap;
    size = sizeof(swap);
    if (sysctlbyname("vm.swapusage", &swap, &size, NULL, 0) == 0) {
        result.swap_used = swap.xsu_used;
    } else {
        result.swap_error = errno;
    }
    size = sizeof(result.pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &result.pressure,
                     &size, NULL, 0) != 0) result.pressure_error = errno;
    result.timestamp = mv_uptime();
    return result;
}

static void record_error(MVProcessList *list, int error) {
    if (error == ESRCH || error == ENOENT) return;
    if (error == EACCES || error == EPERM) list->denied++;
    else list->other_errors++;
}

static void record_identity_error(MVProcessList *list, int error) {
    if (error == ESRCH || error == ENOENT) return;
    if (error == EACCES || error == EPERM) list->identity_denied++;
    else list->identity_errors++;
}

MVProcessList mv_copy_processes(void) {
    MVProcessList result = {0};
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.denom == 0) {
        result.error = EIO;
        return result;
    }
    int estimate = proc_listallpids(NULL, 0);
    if (estimate <= 0) {
        result.error = errno ? errno : EIO;
        return result;
    }
    int capacity = estimate + 256;
    int *pids = NULL;
    int count = 0;
    for (int attempt = 0; attempt < 4; attempt++) {
        free(pids);
        pids = calloc((size_t)capacity, sizeof(int));
        if (!pids) { result.error = ENOMEM; return result; }
        count = proc_listallpids(pids, capacity * (int)sizeof(int));
        if (count <= 0) {
            result.error = errno ? errno : EIO;
            free(pids);
            return result;
        }
        if (count < capacity) break;
        capacity *= 2;
        if (attempt == 3) {
            result.error = EAGAIN;
            free(pids);
            return result;
        }
    }
    result.items = calloc((size_t)count, sizeof(MVProcess));
    if (!result.items) { free(pids); result.error = ENOMEM; return result; }
    for (int i = 0; i < count; i++) {
        if (pids[i] <= 0) continue;
        struct proc_bsdinfo info = {0};
        errno = 0;
        if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &info, sizeof(info))
            != sizeof(info)) {
            record_identity_error(&result, errno ? errno : EIO);
            continue;
        }
        if (info.pbi_uid != getuid()) continue;
        MVProcess process = {0};
        process.pid = pids[i];
        process.parent_pid = (int32_t)info.pbi_ppid;
        process.uid = info.pbi_uid;
        process.start_seconds = info.pbi_start_tvsec;
        process.start_microseconds = info.pbi_start_tvusec;
        errno = 0;
        if (proc_pidpath(pids[i], process.path, sizeof(process.path)) <= 0) {
            process.path_error = errno ? errno : EIO;
            process.path[0] = '\0';
        }
        struct rusage_info_v2 usage = {0};
        errno = 0;
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&usage) == 0) {
            // rusage CPU counters are Mach ticks, not nanoseconds on Apple Silicon.
            __uint128_t nanoseconds = ((__uint128_t)usage.ri_user_time + usage.ri_system_time)
                * timebase.numer / timebase.denom;
            if (nanoseconds > UINT64_MAX) {
                process.resource_error = EOVERFLOW;
                record_error(&result, EOVERFLOW);
            } else {
                process.cpu_nanoseconds = (uint64_t)nanoseconds;
            }
            process.footprint = usage.ri_phys_footprint;
        } else {
            process.resource_error = errno ? errno : EIO;
            if (process.resource_error == ESRCH || process.resource_error == ENOENT) continue;
            record_error(&result, process.resource_error);
        }
        struct proc_bsdinfo after = {0};
        errno = 0;
        if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &after, sizeof(after))
            != sizeof(after)) {
            record_identity_error(&result, errno ? errno : EIO);
            continue;
        }
        if (info.pbi_start_tvsec != after.pbi_start_tvsec ||
            info.pbi_start_tvusec != after.pbi_start_tvusec ||
            after.pbi_uid != info.pbi_uid) continue;
        process.timestamp = mv_uptime();
        result.items[result.count++] = process;
    }
    free(pids);
    return result;
}

void mv_free_processes(MVProcess *items) { free(items); }
