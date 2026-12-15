#include "smc_bridge.h"
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>

#define FX_FAN_HELPER_VERSION "5"

static int has_any_manual_fan(io_connect_t conn) {
    FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
    for (int i = 0; i < snap.fanCount; i++) {
        if (snap.fans[i].mode == 1) {
            return 1;
        }
    }
    return 0;
}

static void print_usage(void) {
    fprintf(stderr, "Usage: FinderXFanHelper --daemon <parent_pid> <control_file>\n");
    fprintf(stderr, "       FinderXFanHelper --charge-inhibit <0|1>\n");
    fprintf(stderr, "       FinderXFanHelper --charge-limit <20..100>\n");
    fprintf(stderr, "       FinderXFanHelper --version\n");
}

static int is_valid_control_path_for_uid(const char *path, uid_t caller_uid) {
    if (!path || path[0] == '\0') return 0;
    char expected[64];
    snprintf(expected, sizeof(expected), "/tmp/finderx_fan_ctrl_%u.txt", (unsigned int)caller_uid);
    return strcmp(path, expected) == 0;
}

static FILE *open_verified_control_file(const char *path, uid_t owner_uid) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != owner_uid) {
        close(fd);
        return NULL;
    }
    FILE *f = fdopen(fd, "r");
    if (!f) {
        close(fd);
        return NULL;
    }
    return f;
}

static void unlink_verified_control_file(const char *path, uid_t owner_uid) {
    struct stat st;
    if (lstat(path, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == owner_uid) {
        unlink(path);
    }
}

int main(int argc, char *argv[]) {
    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        puts(FX_FAN_HELPER_VERSION);
        return 0;
    }

    if (argc == 3 && strcmp(argv[1], "--charge-inhibit") == 0) {
        int inhibit = (strcmp(argv[2], "1") == 0) ? 1 : 0;
        uid_t caller_uid = getuid();
        if (geteuid() == 0 && caller_uid != 0) {
            (void)setuid(0);
        }
        io_connect_t conn = fx_smc_open();
        if (conn == 0) {
            return 3;
        }
        int32_t kr = 0;
        uint8_t smcRes = 0;
        int ok = fx_smc_set_charging_inhibited(conn, inhibit, &kr, &smcRes);
        fx_smc_close(conn);
        return ok ? 0 : 4;
    }

    if (argc == 3 && strcmp(argv[1], "--charge-limit") == 0) {
        int limit = atoi(argv[2]);
        if (limit < 20) limit = 20;
        if (limit > 100) limit = 100;
        uid_t caller_uid = getuid();
        if (geteuid() == 0 && caller_uid != 0) {
            (void)setuid(0);
        }
        io_connect_t conn = fx_smc_open();
        if (conn == 0) {
            return 3;
        }
        int32_t kr = 0;
        uint8_t smcRes = 0;
        int ok = fx_smc_set_bclm_limit(conn, limit, &kr, &smcRes);
        fx_smc_close(conn);
        return ok ? 0 : 4;
    }

    if (argc == 4 && strcmp(argv[1], "--daemon") == 0) {
        pid_t parent_pid = (pid_t)atoi(argv[2]);
        const char *ctrl_path = argv[3];
        uid_t caller_uid = getuid();
        if (parent_pid <= 1 || !is_valid_control_path_for_uid(ctrl_path, caller_uid)) {
            return 2;
        }

        // Elevate real UID when invoked via setuid-root installed helper
        if (geteuid() == 0 && caller_uid != 0) {
            (void)setuid(0);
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
                if (last_mode == 1 || has_any_manual_fan(conn)) {
                    fx_smc_restore_all_fans_auto(conn, NULL, NULL);
                }
                unlink_verified_control_file(ctrl_path, caller_uid);
                break;
            }

            FILE *f = open_verified_control_file(ctrl_path, caller_uid);
            if (f) {
                char buf[64];
                memset(buf, 0, sizeof(buf));
                if (fgets(buf, sizeof(buf), f) != NULL) {
                    if (strncmp(buf, "stop", 4) == 0) {
                        fclose(f);
                        if (last_mode == 1 || has_any_manual_fan(conn)) {
                            fx_smc_restore_all_fans_auto(conn, NULL, NULL);
                        }
                        unlink_verified_control_file(ctrl_path, caller_uid);
                        break;
                    } else if (strncmp(buf, "auto", 4) == 0) {
                        if (last_mode != 0 || has_any_manual_fan(conn)) {
                            if (fx_smc_restore_all_fans_auto(conn, NULL, NULL)) {
                                last_mode = 0;
                                last_applied_fraction = -1.0;
                            }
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
