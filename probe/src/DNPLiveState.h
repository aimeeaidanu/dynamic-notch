// DNPLiveState — read-only snapshot of live SpringBoard UI state relevant to the island.
//
// Must run on the main thread after SpringBoard finished launching. Nothing is set, added, removed
// or laid out. Messages sent to live objects are limited to:
//   - public, side-effect-free UIKit getters: UIScreen bounds/nativeBounds/scale/nativeScale,
//     UIApplication connectedScenes, UIScene session.role, UIWindowScene windows, UIWindow
//     windowLevel/rootViewController, UIView frame/hidden/alpha/clipsToBounds/subviews, and
//     -isKindOfClass:;
//   - private zero-argument getters whose return type encoding is verified first
//     (UIScreen _displayCornerRadius/_peripheryInsets/_artworkSubtype/_exclusionArea, -rect).
// DNPLoadOrder separately reads connectedScenes, UIWindowScene windows and -isKindOfClass: once, in the
// launch observer.
// Ivars are read as raw pointers and never dereferenced; only set/nil is logged, never the value. statusBarManager and safeAreaInsets are
// deliberately avoided (lazy creation / layout recomputation).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Screen metrics, windows per scene, the System Aperture window's view tree and aperture-related
/// object references held by SpringBoard. Returns YES if an SBSystemApertureWindow exists.
BOOL DNPLogLiveState(void);

NS_ASSUME_NONNULL_END
