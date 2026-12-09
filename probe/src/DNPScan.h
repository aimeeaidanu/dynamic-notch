// DNPScan: bounded, read-only call-site scan of SpringBoard's code (RESEARCH.md §6.7 item 7).
//
// Reads __TEXT,__text in 64 KiB chunks with vm_read_overwrite and records:
//   - b/bl to a gate function: directly (SBEnableJindo inside SpringBoard, SBUIIsSystemApertureEnabled
//     inside SpringBoardUIServices) or through a stub that resolves to one of DNPKnown;
//   - calls to _os_feature_enabled_impl whose feature-name argument mentions Jindo/aperture/island;
//   - calls followed within three instructions by a compare with (or move of) an artwork subtype,
//     which is how run 1's stub S was found;
//   - ADRP+LDR loads of the __objc_classrefs slots of three aperture classes.
// Nothing found is called. Runs last; it stops at the first clock check past DNPScanStopMs and says
// so. Sites already captured are printed in either case; attributing them (dladdr) stops at the first
// per-site check past DNPOptionalStopMs, after which sites are printed without attribution.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns YES only if every planned range was read and visited completely (no budget stop, no
/// unreadable chunk, no unresolved target skipped for lack of memo space). Sites beyond the
/// per-category or total cap do not affect that result; their number is returned in *sitesDropped.
BOOL DNPLogCallSiteScan(unsigned *sitesDropped);

NS_ASSUME_NONNULL_END
