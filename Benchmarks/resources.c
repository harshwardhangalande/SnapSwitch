// macOS process counters only. CPU is normalized to one logical core.
// clang -O2 Benchmarks/resources.c -o /tmp/switch-resources
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/resource.h>

int main(int argc, char **argv) {
    if (argc < 3 || atoi(argv[1]) < 1 || atoi(argv[1]) > 600 || argc > 10) {
        fprintf(stderr, "Usage: switch-resources seconds PID [PID ...]\n");
        return 1;
    }
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    double nsPerTick = (double)timebase.numer / timebase.denom;
    struct rusage_info_v6 start[10], sample;
    double sum[10] = {0}, peak[10] = {0};
    int seconds = atoi(argv[1]);
    uint64_t before = mach_absolute_time();
    for (int step=0; step<=seconds; step++) {
        if (step) sleep(1);
        for (int i=2; i<argc; i++) {
            int pid = atoi(argv[i]);
            if (pid <= 0 || proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&sample)) {
                perror("process counters");
                return 2;
            }
            if (!step) start[i] = sample;
            if (sample.ri_proc_start_abstime != start[i].ri_proc_start_abstime) return 3;
            double mem = sample.ri_phys_footprint / 1048576.0;
            sum[i] += mem;
            if (peak[i] < mem) peak[i] = mem;
            if (step != seconds) continue;
            double ticks = mach_absolute_time() - before;
            double elapsed = ticks * nsPerTick / 1e9;
            double cpu = sample.ri_user_time - start[i].ri_user_time + sample.ri_system_time - start[i].ri_system_time;
            printf("pid=%d duration_s=%.2f cpu_pct=%.3f mean_MiB=%.2f peak_MiB=%.2f interrupt_wakes_per_s=%.2f ",
                   pid, elapsed, 100.0*cpu/ticks, sum[i]/(seconds+1), peak[i],
                   (sample.ri_interrupt_wkups-start[i].ri_interrupt_wkups)/elapsed);
            if (sample.ri_energy_nj > start[i].ri_energy_nj)
                printf("estimated_mW=%.3f\n", (sample.ri_energy_nj-start[i].ri_energy_nj)/elapsed/1e6);
            else puts("estimated_mW=unavailable");
        }
    }
}
