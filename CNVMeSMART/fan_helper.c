#include "smc_bridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <sys/stat.h>

static void print_usage(void) {
    fprintf(stderr, "Usage: FinderXFanHelper --daemon <parent_pid> <control_file>\n");
}

int main(int argc, char *argv[]) {
    if (argc == 4 && strcmp(argv[1], "--daemon") == 0) {
        pid_t parent_pid = (pid_t)atoi(argv[2]);
        const char *ctrl_path = argv[3];
        if (parent_pid <= 1 || !ctrl_path || ctrl_path[0] == '\0') {
            return 2;
        }

        io_connect_t conn = fx_smc_open();
        if (conn == 0) {
            return 3;
        }

        double last_applied_fraction = -1.0;
        int last_mode = 0; // 0 = auto, 1 = manual

        while (1) {
            // Auto-restore and exit if Finder X exits or crashes
            if (kill(parent_pid, 0) != 0) {
                if (last_mode == 1) {
                    fx_smc_restore_all_fans_auto(conn, NULL, NULL);
                }
                unlink(ctrl_path);
                break;
            }

            FILE *f = fopen(ctrl_path, "r");
            if (f) {
                char buf[64];
                memset(buf, 0, sizeof(buf));
                if (fgets(buf, sizeof(buf), f) != NULL) {
                    if (strncmp(buf, "stop", 4) == 0) {
                        fclose(f);
                        if (last_mode == 1) {
                            fx_smc_restore_all_fans_auto(conn, NULL, NULL);
                        }
                        unlink(ctrl_path);
                        break;
                    } else if (strncmp(buf, "auto", 4) == 0) {
                        if (last_mode != 0) {
                            fx_smc_restore_all_fans_auto(conn, NULL, NULL);
                            last_mode = 0;
                            last_applied_fraction = -1.0;
                        }
                    } else if (strncmp(buf, "set ", 4) == 0) {
                        double frac = atof(buf + 4);
                        if (frac < 0.0) frac = 0.0;
                        if (frac > 1.0) frac = 1.0;

                        // Re-assert if fraction changed or if sleep/wake / thermalmonitord reset hardware mode
                        FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
                        int hardware_reclaimed = 0;
                        if (snap.fanCount > 0 && snap.fans[0].mode != 1) {
                            hardware_reclaimed = 1;
                        }
                        if (last_mode != 1 || hardware_reclaimed || (frac - last_applied_fraction > 0.015) || (last_applied_fraction - frac > 0.015)) {
                            if (fx_smc_set_all_fans_manual_rpm(conn, frac, NULL, NULL)) {
                                last_mode = 1;
                                last_applied_fraction = frac;
                            }
                        }
                    }
                }
                fclose(f);
            }
            sleep(2);
        }

        fx_smc_close(conn);
        return 0;
    }

    print_usage();
    return 1;
}
