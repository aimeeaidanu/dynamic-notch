// DNPSymbols — existence check and read-only static inspection of candidate C gate functions
// (e.g. SBEnableJindo). Nothing is called; the first instructions are copied with
// vm_read_overwrite (which fails gracefully instead of faulting), branch targets and
// ADRP-based data references are decoded and symbolized with dladdr, and the raw words are
// logged so they can be disassembled offline with scripts/disasm-words.sh.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

void DNPLogGateSymbols(void);

NS_ASSUME_NONNULL_END
