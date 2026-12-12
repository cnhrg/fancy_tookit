#ifndef MENU_VITALS_SYSTEM_BRIDGE_H
#define MENU_VITALS_SYSTEM_BRIDGE_H

#include <stdint.h>

typedef struct {
    uint64_t user, system, nice, idle;
    uint64_t internal_pages, purgeable_pages, wired_pages, compressor_pages;
    uint64_t page_size, physical_bytes, swapins, swapouts, swap_used;
    int cpu_error, vm_error, swap_error, pressure_error, pressure;
    double timestamp;
} MVSystemSample;

typedef struct {
    int32_t pid, parent_pid;
    uint32_t uid;
    uint64_t start_seconds, start_microseconds;
    uint64_t cpu_nanoseconds, footprint;
    double timestamp;
    int resource_error, path_error;
    char path[4096];
} MVProcess;

typedef struct {
    MVProcess *items;
    int count, error, denied, other_errors, identity_denied, identity_errors;
} MVProcessList;

double mv_uptime(void);
MVSystemSample mv_system_sample(void);
MVProcessList mv_copy_processes(void);
void mv_free_processes(MVProcess *items);

#endif
