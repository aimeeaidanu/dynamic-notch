#import "DNTCrashGuard.h"
#import "DNTLog.h"
#import <fcntl.h>
#import <limits.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>


BOOL DNTCrashGuardCheckWithin(const char *path, int64_t windowSeconds, DNTGuardState *history) {
    *history = (DNTGuardState){ DNTGuardNone, 0, { 0, 0 } };
    // O_NOFOLLOW: a symlink is refused (ELOOP). O_NONBLOCK: a FIFO cannot block the open.
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        if (errno == ENOENT) return YES;  // no history
        DNTLogError("guard: refusing, guard file unreadable (errno %{public}d); delete it to clear", errno);
        return NO;
    }
    struct stat st;
    char buffer[DNTGuardMaxBytes + 1];
    size_t length = 0;
    BOOL readable = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size <= DNTGuardMaxBytes;
    while (readable && length < sizeof(buffer)) {
        ssize_t got = read(fd, buffer + length, sizeof(buffer) - length);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) readable = NO;
        if (got <= 0) break;
        length += (size_t)got;
    }
    close(fd);
    if (!readable || length > DNTGuardMaxBytes) {
        DNTLogError("guard: refusing, guard file is not a small regular file; delete it to clear");
        return NO;
    }
    *history = DNTGuardParse(buffer, length);
    if (history->kind == DNTGuardTripped) {
        DNTLogError("guard: refusing, tripped (3 attempted launches within %{public}lld minutes); delete it to clear",
                    (long long)(windowSeconds / 60));
        return NO;
    }
    if (history->kind != DNTGuardTimes) {
        DNTLogError("guard: refusing, guard file malformed (%{public}zu bytes); delete it to clear", length);
        return NO;
    }
    return YES;
}

BOOL DNTCrashGuardRecordAttemptWithin(const char *path, int64_t windowSeconds, const DNTGuardState *history) {
    DNTGuardState next;
    DNTGuardAction action = DNTGuardDecideWithin(history, (int64_t)time(NULL), windowSeconds, &next);
    if (action == DNTGuardRefuse) {
        DNTLogError("guard: refusing, unexpected history state");
        return NO;
    }
    // The guard file's own directory (one level is created if missing).
    char directory[PATH_MAX];
    const char *slash = strrchr(path, '/');
    size_t directoryLength = slash ? (size_t)(slash - path) : 0;
    if (directoryLength == 0 || directoryLength >= sizeof(directory)) {
        DNTLogError("guard: refusing, guard path has no directory");
        return NO;
    }
    memcpy(directory, path, directoryLength);
    directory[directoryLength] = '\0';
    if (mkdir(directory, 0755) != 0 && errno != EEXIST) {
        DNTLogError("guard: refusing, cannot create log directory (errno %{public}d)", errno);
        return NO;
    }
    struct stat st;
    if (lstat(directory, &st) != 0 || !S_ISDIR(st.st_mode)) {
        DNTLogError("guard: refusing, log directory is not a directory");
        return NO;
    }
    char buffer[DNTGuardMaxBytes];
    size_t length = DNTGuardSerialize(&next, buffer, sizeof(buffer));
    if (length == 0) {
        DNTLogError("guard: refusing, cannot encode the launch record");
        return NO;
    }
    // Atomic replace (temporary file + rename). Protection class D keeps the file readable when
    // SpringBoard starts before the first unlock.
    NSError *error = nil;
    NSData *data = [NSData dataWithBytes:buffer length:length];
    if (![data writeToFile:@(path)
                   options:NSDataWritingAtomic | NSDataWritingFileProtectionNone
                     error:&error]) {
        DNTLogError("guard: refusing, cannot write guard file (%{public}@ %{public}ld)", error.domain,
                    (long)error.code);
        return NO;
    }
    if (action == DNTGuardTrip) {
        DNTLogError("guard: tripped now (third attempted launch within %{public}lld minutes); stock launch",
                    (long long)(windowSeconds / 60));
        return NO;
    }
    DNTLog("guard: attempt recorded (%{public}d stored launch times)", next.count);
    return YES;
}

BOOL DNTCrashGuardCheck(const char *path, DNTGuardState *history) {
    return DNTCrashGuardCheckWithin(path, DNTGuardWindowSeconds, history);
}

BOOL DNTCrashGuardRecordAttempt(const char *path, const DNTGuardState *history) {
    return DNTCrashGuardRecordAttemptWithin(path, DNTGuardWindowSeconds, history);
}

void DNTCrashGuardConfirm(const char *path) {
    // unlink removes a symlink itself, never its target. ENOENT: the owner already cleared it.
    if (unlink(path) == 0 || errno == ENOENT) {
        DNTLog("guard: launch confirmed stable; record cleared");
        return;
    }
    int error = errno;
    DNTLogError("guard: cannot clear the launch record (errno %{public}d); it still counts", error);
}
