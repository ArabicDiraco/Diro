// C declarations of the functions exported by the C# library
// (DiroManaged/Exports.cs, compiled with NativeAOT into a static library).
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t diro_cs_add(int32_t a, int32_t b);

/// Strings returned here are allocated by .NET; release them with diro_cs_free.
char*   diro_cs_greeting(const char* name);
char*   diro_cs_runtime(void);
void    diro_cs_free(char* ptr);

#ifdef __cplusplus
}
#endif
