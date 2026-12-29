#!/bin/bash
set -euo pipefail
# A completely unprivileged auth fixture; links only the authorization header,
# not fan_helper.c, smc_bridge.h, IOKit or any hardware operation.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/finderx-helper-auth.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/test.c" <<'C'
#include "fan_helper_auth.h"
#include <assert.h>
#include <spawn.h>
#include <sys/wait.h>
extern char **environ;

static int child(const char *self, const char *policy) {
    pid_t pid;
    char *const args[] = { (char *)self, "child", (char *)policy, NULL };
    assert(posix_spawn(&pid, self, NULL, NULL, args, environ) == 0);
    int status;
    assert(waitpid(pid, &status, 0) == pid && WIFEXITED(status));
    return WEXITSTATUS(status);
}
static void policy(const char *path, uid_t uid, SecRequirementRef req) {
    CFDataRef data = NULL;
    assert(SecRequirementCopyData(req, kSecCSDefaultFlags, &data) == errSecSuccess);
    FILE *f = fopen(path, "w");
    assert(f);
    assert(fchmod(fileno(f), 0600) == 0);
    fprintf(f, "%s\n%u\n", FX_HELPER_POLICY_MAGIC, (unsigned)uid);
    for (CFIndex i = 0; i < CFDataGetLength(data); ++i) fprintf(f, "%02x", CFDataGetBytePtr(data)[i]);
    fprintf(f,"\n");
    fclose(f);
    CFRelease(data);
}
int main(int argc, char **argv) {
    assert(getuid() != 0); // this test must not execute with root privileges
    if (argc == 3 && strcmp(argv[1], "child") == 0) {
        FXHelperAuthorization auth;
        if (!fx_helper_load_policy(argv[2], getuid(), &auth)) return 10;
        struct proc_bsdinfo parent;
        int ok = fx_helper_authorize_parent(&auth, getuid(), &parent);
        if (ok) assert(fx_helper_parent_alive(&parent));
        CFRelease(auth.requirement);
        return ok ? 0 : 11;
    }
    assert(argc == 3);
    SecCodeRef self = NULL;
    SecStaticCodeRef staticCode = NULL;
    SecRequirementRef req = NULL, wrong = NULL;
    assert(SecCodeCopySelf(0, &self) == errSecSuccess);
    assert(SecCodeCopyStaticCode(self, 0, &staticCode) == errSecSuccess);
    assert(SecCodeCopyDesignatedRequirement(staticCode, 0, &req) == errSecSuccess);
    assert(SecCodeCheckValidity(self, 0, req) == errSecSuccess);
    policy(argv[1], getuid(), req);
    assert(child(argv[0], argv[1]) == 0); // actual signed parent
    assert(chmod(argv[1], 0644) == 0);
    assert(child(argv[0], argv[1]) == 10); // readable policy rejected
    policy(argv[1], getuid()+1, req);
    assert(child(argv[0], argv[1]) == 11); // different UID denied
    assert(SecRequirementCreateWithString(CFSTR("identifier \"not.the.parent\""), 0, &wrong) == errSecSuccess);
    policy(argv[1], getuid(), wrong);
    assert(child(argv[0], argv[1]) == 11); // different dynamic code denied
    policy(argv[1], getuid(), req);
    assert(symlink(argv[1], argv[2]) == 0);
    assert(child(argv[0], argv[2]) == 10); // refuse symlink
    assert(child(argv[0], "/nonexistent/FinderXAuthorization") == 10);
    CFRelease(req); CFRelease(wrong); CFRelease(staticCode); CFRelease(self);
    puts("PASS: actual parent, UID/code mismatch, permissions, symlink, missing policy");
}
C
xcrun clang -O2 -Wall -Wextra -I "$DIR/CNVMeSMART" -framework CoreFoundation -framework Security "$TMP/test.c" -o "$TMP/test"
codesign --force --sign - "$TMP/test" >/dev/null 2>&1
"$TMP/test" "$TMP/policy" "$TMP/link"
