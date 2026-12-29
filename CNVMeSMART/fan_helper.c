#include "smc_bridge.h"
#include "fan_helper_auth.h"
#include <poll.h>
#include <signal.h>
#include <math.h>

#define FX_FAN_HELPER_VERSION "6"
#define FX_HELPER_AUTH_DENIED 5
static volatile sig_atomic_t stop_requested = 0;
static void request_stop(int signum) { (void)signum; stop_requested = 1; }

static int has_any_manual_fan(io_connect_t conn) {
    FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
    for (int i = 0; i < snap.fanCount; i++) {
        if (snap.fans[i].mode == 1) return 1;
    }
    return 0;
}

static void print_usage(void) {
    fprintf(stderr, "Usage: FinderXFanHelper --daemon (commands via inherited pipe)\n");
    fprintf(stderr, "       FinderXFanHelper --charge-inhibit <0|1>\n");
    fprintf(stderr, "       FinderXFanHelper --charge-limit <20..100>\n");
    fprintf(stderr, "       FinderXFanHelper --version | --authorized\n");
}

enum FXFanCommand { FX_CMD_AUTO, FX_CMD_SET, FX_CMD_STOP, FX_CMD_INVALID };

// Reject malformed/nonfinite/out-of-range requests instead of interpreting
// arbitrary input as a new hardware command.
static enum FXFanCommand parse_command(const char *line, double *fraction) {
    if (strcmp(line, "auto") == 0) return FX_CMD_AUTO;
    if (strcmp(line, "stop") == 0) return FX_CMD_STOP;
    if (strncmp(line, "set ", 4) != 0 || line[4] == '\0') return FX_CMD_INVALID;
    char *end = NULL;
    errno = 0;
    double value = strtod(line + 4, &end);
    if (errno || end == line + 4 || !end || *end || !isfinite(value) || value < 0 || value > 1)
        return FX_CMD_INVALID;
    *fraction = value;
    return FX_CMD_SET;
}

static int run_daemon(const struct proc_bsdinfo *parent) {
    // The writable side of this anonymous pipe remains with the authorized
    // parent. No writable /tmp pathname, so other same-UID processes cannot
    // change fan commands merely by modifying a file.
    struct stat st;
    if (fstat(STDIN_FILENO, &st) != 0 || !S_ISFIFO(st.st_mode)) return 2;
    signal(SIGTERM, request_stop);
    signal(SIGINT, request_stop);
    signal(SIGHUP, request_stop);
    io_connect_t conn = fx_smc_open();
    if (conn == 0) return 3;
    double last_applied_fraction = -1.0, fraction = 0.0;
    enum FXFanCommand desired = FX_CMD_AUTO;
    int last_mode = 0;
    char line[64];
    size_t used = 0;

    while (!stop_requested && fx_helper_parent_alive(parent)) {
        struct pollfd pfd = { .fd = STDIN_FILENO, .events = POLLIN };
        int ready = poll(&pfd, 1, 2000);
        if (ready < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (ready > 0) {
            if (!(pfd.revents & POLLIN)) break;
            char chunk[128];
            ssize_t count = read(STDIN_FILENO, chunk, sizeof(chunk));
            if (count <= 0) break;  // EOF: parent exited/closed pipe
            for (ssize_t i = 0; i < count; i++) {
                if (chunk[i] == '\n') {
                    line[used] = '\0';
                    desired = parse_command(line, &fraction);
                    used = 0;
                    if (desired == FX_CMD_STOP || desired == FX_CMD_INVALID) goto restore;
                } else {
                    if (chunk[i] == '\0' || used >= sizeof(line) - 1) goto restore;
                    line[used++] = chunk[i];
                }
            }
            if (pfd.revents & (POLLHUP | POLLERR | POLLNVAL)) break;
        }
        if (stop_requested || !fx_helper_parent_alive(parent)) break;

        if (desired == FX_CMD_AUTO) {
            if (last_mode != 0 || has_any_manual_fan(conn)) {
                if (fx_smc_restore_all_fans_auto(conn, NULL, NULL)) {
                    last_mode = 0; last_applied_fraction = -1.0;
                }
            }
        } else if (desired == FX_CMD_SET) {
            FXSMCFanSnapshot snap = fx_smc_read_fans(conn);
            int reclaimed = snap.fanCount > 0 && snap.fans[0].mode != 1;
            if (last_mode != 1 || reclaimed || fabs(fraction - last_applied_fraction) > 0.015) {
                if (fx_smc_set_all_fans_manual_rpm(conn, fraction, NULL, NULL)) {
                    last_mode = 1; last_applied_fraction = fraction;
                }
            }
        }
    }
restore:
    if (last_mode == 1 || has_any_manual_fan(conn)) fx_smc_restore_all_fans_auto(conn, NULL, NULL);
    fx_smc_close(conn);
    return desired == FX_CMD_INVALID ? 2 : 0;
}

int main(int argc, char *argv[]) {
    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        puts(FX_FAN_HELPER_VERSION);
        return 0;
    }

    int query = argc == 2 && strcmp(argv[1], "--authorized") == 0;
    int daemon = argc == 2 && strcmp(argv[1], "--daemon") == 0;
    int inhibit_command = argc == 3 && strcmp(argv[1], "--charge-inhibit") == 0;
    int limit_command = argc == 3 && strcmp(argv[1], "--charge-limit") == 0;
    if (!query && !daemon && !inhibit_command && !limit_command) { print_usage(); return 1; }
    if (inhibit_command && strcmp(argv[2], "0") != 0 && strcmp(argv[2], "1") != 0) return 2;
    int limit = 0;
    if (limit_command) {
        if (argv[2][0] == '\0') return 2;
        for (const char *p = argv[2]; *p; p++) if (*p < '0' || *p > '9') return 2;
        char *end = NULL;
        errno = 0;
        long raw = strtol(argv[2], &end, 10);
        if (errno || !end || *end || raw < 20 || raw > 100) return 2;
        limit = (int)raw;
    }

    // No SMC access, even for authorized status checks, without validation
    // of both the administrative policy and the real signed parent process.
    uid_t caller_uid = getuid();
    FXHelperAuthorization auth;
    struct proc_bsdinfo parent;
    if (geteuid() != 0 || !fx_helper_load_policy(FX_HELPER_POLICY_PATH, 0, &auth)) return FX_HELPER_AUTH_DENIED;
    int authorized = fx_helper_authorize_parent(&auth, caller_uid, &parent);
    CFRelease(auth.requirement);
    if (!authorized) return FX_HELPER_AUTH_DENIED;
    if (query) { puts(FX_FAN_HELPER_VERSION); return 0; }
    if (setuid(0) != 0 || !fx_helper_parent_alive(&parent)) return FX_HELPER_AUTH_DENIED;

    if (daemon) return run_daemon(&parent);
    io_connect_t conn = fx_smc_open();
    if (conn == 0) return 3;
    int32_t kr = 0;
    uint8_t smcRes = 0;
    int ok = inhibit_command
        ? fx_smc_set_charging_inhibited(conn, strcmp(argv[2], "1") == 0, &kr, &smcRes)
        : fx_smc_set_bclm_limit(conn, limit, &kr, &smcRes);
    fx_smc_close(conn);
    return ok ? 0 : 4;
}
