// DNTLoadOrder: the DynamicPeninsula and load-order guard (RESEARCH.md §8.2 step 4, §7.6). Read-only.
#pragma once

#import <Foundation/Foundation.h>

/// YES if no DynamicPen* image is loaded, our image is the installed zDynamicNotch.dylib, and no
/// TweakInject image (loaded or on disk) sorts after it. NO is logged with the rule that refused.
BOOL DNTLoadOrderAllows(void);
