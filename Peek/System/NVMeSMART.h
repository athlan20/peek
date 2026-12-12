// IOKit 的 NVMe 头文件未包含在 Swift 模块中，三个 UUID 宏也无法直接导入 Swift。
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>

static inline CFUUIDRef PeekSMARTClientID(void) CF_RETURNS_NOT_RETAINED { return kIONVMeSMARTUserClientTypeID; }
static inline CFUUIDRef PeekPlugInID(void) CF_RETURNS_NOT_RETAINED { return kIOCFPlugInInterfaceID; }
static inline CFUUIDBytes PeekSMARTInterfaceID(void) { return CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID); }
