#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>

static inline int readOwnUsage(struct rusage_info_v6 *usage) {
    return proc_pid_rusage(getpid(), RUSAGE_INFO_V6, (rusage_info_t *)usage);
}

#include <mach/mach.h>
#include <mach/task_info.h>

static inline int readOwnGPUTime(uint64_t *nanoseconds) {
    task_power_info_v2_data_t info = {0};
    mach_msg_type_number_t count = TASK_POWER_INFO_V2_COUNT;
    const kern_return_t result = task_info(mach_task_self(), TASK_POWER_INFO_V2, (task_info_t)&info, &count);
    if (result != KERN_SUCCESS || count < TASK_POWER_INFO_V2_COUNT) {
        return -1;
    }
    *nanoseconds = info.gpu_energy.task_gpu_utilisation;
    return 0;
}
