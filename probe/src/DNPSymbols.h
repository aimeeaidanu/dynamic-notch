// DNPSymbols — existence check and read-only static inspection of candidate C gate functions
// (e.g. SBEnableJindo). Nothing is called; the first instructions are copied with
// vm_read_overwrite (which fails gracefully instead of faulting), branch targets and
// ADRP-based data references are decoded and symbolized with dladdr, and the raw words are
// logged so they can be disassembled offline with scripts/disasm-words.sh.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Also logs the static gate-state reads (dispatch_once predicates and cached results, read only
/// after the code around them matches a run-1 fingerprint). Returns the number of function dumps
/// that hit the instruction cap.
unsigned DNPLogGateSymbols(void);

NS_ASSUME_NONNULL_END
