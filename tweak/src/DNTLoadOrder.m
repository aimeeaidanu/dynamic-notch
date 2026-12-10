#import "DNTLoadOrder.h"
#import "DNTLog.h"
#import "DNTRules.h"
#import <dirent.h>
#import <dlfcn.h>
#import <limits.h>
#import <mach-o/dyld.h>
#import <stdlib.h>

static const char kDNTInstalledPath[] = "/var/jb/usr/lib/TweakInject/zDynamicNotch.dylib";
static const char kDNTTweakInjectDirectory[] = "/var/jb/usr/lib/TweakInject";
enum { DNTMaxImages = 4096, DNTMaxDirectoryEntries = 512 };

// Rule 2: our own image is the installed file. /var/jb is a symlink into the preboot volume, so
// both paths are resolved with realpath before comparing.
static BOOL DNTIsInstalledImage(void) {
    Dl_info info;
    if (!dladdr((const void *)&DNTIsInstalledImage, &info) || !info.dli_fname) return NO;
    if (strcmp(DNTLastComponent(info.dli_fname), DNTOwnImageName) != 0) return NO;
    char own[PATH_MAX], installed[PATH_MAX];
    if (!realpath(info.dli_fname, own) || !realpath(kDNTInstalledPath, installed)) return NO;
    return strcmp(own, installed) == 0;
}

// DNTDirectoryReader over readdir(). readdir() returns NULL both at the end and on error; only
// errno, cleared before the call, tells them apart.
static const char *DNTReadDirectoryEntry(void *context, int *error) {
    errno = 0;
    struct dirent *entry = readdir((DIR *)context);
    if (!entry) {
        *error = errno;
        return NULL;
    }
    return entry->d_name;
}

BOOL DNTLoadOrderAllows(void) {
    DNTLoadedScan scan = { 0, 0, 0 };
    uint32_t count = _dyld_image_count();
    if (count > DNTMaxImages) {
        DNTLogError("load: refusing, more than %{public}d loaded images", DNTMaxImages);
        return NO;
    }
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (path) DNTScanLoadedImage(&scan, path);
    }
    if (scan.sawPeninsula) {  // rule 1
        DNTLogError("load: refusing, a DynamicPen* image is loaded");
        return NO;
    }
    if (!DNTIsInstalledImage()) {  // rule 2
        DNTLogError("load: refusing, this image is not the installed zDynamicNotch.dylib");
        return NO;
    }
    if (scan.before == 0) {  // rule 3
        DNTLogError("load: refusing, no TweakInject image sorts before ours (unexpected loader order)");
        return NO;
    }
    if (scan.after != 0) {  // rule 4
        DNTLogError("load: refusing, %{public}d loaded TweakInject image(s) sort after ours", scan.after);
        return NO;
    }
    DIR *directory = opendir(kDNTTweakInjectDirectory);  // rule 5
    if (!directory) {
        int error = errno;  // before the log macro's own calls can change it
        DNTLogError("load: refusing, TweakInject directory unreadable (errno %{public}d)", error);
        return NO;
    }
    DNTDirectoryScan files = DNTScanDirectory(DNTReadDirectoryEntry, directory, DNTMaxDirectoryEntries);
    closedir(directory);
    if (files.status == DNTDirectoryScanReadError) {
        DNTLogError("load: refusing, TweakInject directory read failed (errno %{public}d)", files.error);
        return NO;
    }
    if (files.status != DNTDirectoryScanComplete) {
        DNTLogError("load: refusing, more than %{public}d TweakInject entries", DNTMaxDirectoryEntries);
        return NO;
    }
    if (files.after != 0) {
        DNTLogError("load: refusing, %{public}d TweakInject dylib(s) on disk sort after ours", files.after);
        return NO;
    }
    // Rule 6: DynamicPen* files that are installed but not loaded (excluded from SpringBoard) are
    // allowed. The add-image callback (step 8) still refuses one that loads later.
    DNTLog("load: ok (%{public}d TweakInject images before ours, %{public}d DynamicPen* files on disk, not loaded)",
           scan.before, files.peninsulaFiles);
    return YES;
}
