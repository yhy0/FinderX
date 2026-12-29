#ifndef FX_FAN_HELPER_AUTH_H
#define FX_FAN_HELPER_AUTH_H
// Administrative authorization belongs to one local user and to the code
// identity explicitly approved during installation, never to a supplied PID,
// file name, or unsigned bearer token.
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <libproc.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>

#define FX_HELPER_POLICY_PATH "/Library/PrivilegedHelperTools/FinderXFanHelper.authorization"
#define FX_HELPER_POLICY_MAGIC "FinderXFanHelper-6"
#define FX_HELPER_MAX_REQUIREMENT_BYTES 8192

typedef struct {
    uid_t uid;
    SecRequirementRef requirement;
} FXHelperAuthorization;

static int fx_helper_secure_policy_stat(const struct stat *st, uid_t trusted_owner) {
    return S_ISREG(st->st_mode) && st->st_uid == trusted_owner &&
           (st->st_mode & 07777) == 0600 && st->st_nlink == 1 &&
           st->st_size > 0 && st->st_size <= 2 * FX_HELPER_MAX_REQUIREMENT_BYTES + 128;
}

static int fx_helper_hex_value(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

// The production caller always supplies root (0). An explicit expected owner
// permits an unprivileged, temporary-file policy/parser test with no SMC access.
static int fx_helper_load_policy(const char *path, uid_t trusted_owner, FXHelperAuthorization *out) {
    memset(out, 0, sizeof(*out));
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || !fx_helper_secure_policy_stat(&st, trusted_owner)) {
        close(fd);
        return 0;
    }
    char buf[2 * FX_HELPER_MAX_REQUIREMENT_BYTES + 129];
    size_t n = 0;
    while (n < (size_t)st.st_size) {
        ssize_t r = read(fd, buf + n, (size_t)st.st_size - n);
        if (r <= 0) { close(fd); return 0; }
        n += (size_t)r;
    }
    char extra;
    ssize_t trailing = read(fd, &extra, 1);
    close(fd);
    if (trailing != 0 || memchr(buf, '\0', n) != NULL) return 0;
    buf[n] = '\0';
    char *first = strchr(buf, '\n');
    if (!first) return 0;
    *first = '\0';
    if (strcmp(buf, FX_HELPER_POLICY_MAGIC) != 0) return 0;
    char *uidstr = first + 1;
    char *second = strchr(uidstr, '\n');
    if (!second || second == uidstr) return 0;
    *second = '\0';
    for (char *p = uidstr; *p; p++) if (*p < '0' || *p > '9') return 0;
    errno = 0;
    char *end = NULL;
    unsigned long long uid = strtoull(uidstr, &end, 10);
    if (errno || !end || *end || uid == 0 || uid > UINT32_MAX || (uid_t)uid != uid) return 0;
    char *hex = second + 1;
    char *third = strchr(hex, '\n');
    if (!third || third[1] != '\0') return 0;
    size_t hex_len = (size_t)(third - hex);
    if (hex_len < 2 || (hex_len & 1) || hex_len > 2 * FX_HELPER_MAX_REQUIREMENT_BYTES) return 0;
    uint8_t bytes[FX_HELPER_MAX_REQUIREMENT_BYTES];
    for (size_t i = 0; i < hex_len / 2; i++) {
        int a = fx_helper_hex_value(hex[2*i]), b = fx_helper_hex_value(hex[2*i+1]);
        if (a < 0 || b < 0) return 0;
        bytes[i] = (uint8_t)(a * 16 + b);
    }
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)(hex_len / 2));
    if (!data) return 0;
    SecRequirementRef requirement = NULL;
    OSStatus status = SecRequirementCreateWithData(data, kSecCSDefaultFlags, &requirement);
    CFRelease(data);
    if (status != errSecSuccess || !requirement) return 0;
    out->uid = (uid_t)uid;
    out->requirement = requirement;
    return 1;
}

static int fx_helper_parent_identity(pid_t pid, uid_t uid, struct proc_bsdinfo *info) {
    memset(info, 0, sizeof(*info));
    return pid > 1 && proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, info, sizeof(*info)) == sizeof(*info) &&
           info->pbi_pid == (uint32_t)pid && info->pbi_uid == uid && info->pbi_ruid == uid;
}

static int fx_helper_same_parent(const struct proc_bsdinfo *a, const struct proc_bsdinfo *b) {
    return a->pbi_pid == b->pbi_pid && a->pbi_uid == b->pbi_uid && a->pbi_ruid == b->pbi_ruid &&
           a->pbi_start_tvsec == b->pbi_start_tvsec && a->pbi_start_tvusec == b->pbi_start_tvusec;
}

static int fx_helper_validate_dynamic_code(pid_t pid, SecRequirementRef requirement) {
    if (!requirement) return 0;
    CFNumberRef number = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &pid);
    if (!number) return 0;
    const void *keys[] = { kSecGuestAttributePid };
    const void *values[] = { number };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1,
                                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(number);
    if (!attrs) return 0;
    SecCodeRef code = NULL;
    OSStatus result = SecCodeCopyGuestWithAttributes(NULL, attrs, kSecCSDefaultFlags, &code);
    CFRelease(attrs);
    if (result != errSecSuccess || !code) return 0;
    result = SecCodeCheckValidity(code, kSecCSDefaultFlags, requirement);
    CFRelease(code);
    return result == errSecSuccess;
}

// Only the actual process which launched this helper can be authenticated.
static int fx_helper_authorize_parent(const FXHelperAuthorization *auth, uid_t caller_uid,
                                      struct proc_bsdinfo *parent) {
    if (!auth || !auth->requirement || caller_uid == 0 || caller_uid != auth->uid) return 0;
    pid_t pid = getppid();
    struct proc_bsdinfo after;
    return fx_helper_parent_identity(pid, caller_uid, parent) &&
           fx_helper_validate_dynamic_code(pid, auth->requirement) &&
           getppid() == pid && fx_helper_parent_identity(pid, caller_uid, &after) &&
           fx_helper_same_parent(parent, &after);
}

static int fx_helper_parent_alive(const struct proc_bsdinfo *parent) {
    struct proc_bsdinfo now;
    pid_t pid = (pid_t)parent->pbi_pid;
    return getppid() == pid && fx_helper_parent_identity(pid, parent->pbi_uid, &now) &&
           fx_helper_same_parent(parent, &now);
}
#endif
