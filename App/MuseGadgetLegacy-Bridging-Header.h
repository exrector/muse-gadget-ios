#include "../Vendor/muse-gadget-sdk/esp32/components/muse_wakeword/include/ww_runner.h"

#include "../Vendor/mlkem-native-v6/mlkem1024_encaps.h"

#if defined(PAL_TINYASR_PROBE) || defined(PAL_TINYASR_CONTEXT)
#include "Diagnostics/TinyASR/tinyasr.h"
#endif
