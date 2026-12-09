// DNPRuntime — passive Objective-C runtime inventory.
//
// Lookups never message the inspected classes: methods are found by walking
// class_copyMethodList up the superclass chain, so no +initialize or +resolveInstanceMethod:
// can run as a side effect of probing.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Checks the class/selector manifest (classes and selectors that upstream tweaks hook or that
/// M1 candidates depend on) and logs presence plus type encodings.
void DNPLogRuntimeManifest(void);

/// Full method/ivar/property dump for the small set of classes M1 would interact with.
void DNPLogFocusClassDumps(void);

/// Lists System Aperture related class names per image (including non-exported classes).
void DNPLogApertureClassNames(void);

/// Type encoding of a method found without messaging the class, or nil. `isClassMethod`
/// selects the metaclass. Exposed for the live-state module.
NSString *_Nullable DNPMethodTypeEncoding(Class cls, SEL sel, BOOL isClassMethod);

/// Class names in the runtime manifest (used to attribute call sites in DNPScan).
NSArray<NSString *> *DNPManifestClassNames(void);

NS_ASSUME_NONNULL_END
