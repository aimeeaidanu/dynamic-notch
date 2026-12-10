// DNTLog.h: os_log for the tweak. One line per decision, subsystem com.aimeeaidanu.dynamicnotch.
// Lines hold states, reasons and image-relative offsets only: no absolute addresses, no paths of
// other images and no third-party tweak names. Every format argument is marked public on purpose.
#pragma once

#include <os/log.h>

os_log_t DNTLogHandle(void);

#define DNTLog(format, ...) os_log(DNTLogHandle(), format, ##__VA_ARGS__)
#define DNTLogError(format, ...) os_log_error(DNTLogHandle(), format, ##__VA_ARGS__)
