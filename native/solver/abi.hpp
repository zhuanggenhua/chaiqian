#pragma once
// NvPreprocessor selects MSVC declspec on all Windows compilers.
// Use the public alignment overrides when compiling with MinGW.
#if defined(__MINGW32__) && !defined(_MSC_VER)
#define NV_ALIGN(n,d) d __attribute__((aligned(n)))
#define NV_ALIGN_PREFIX(n)
#define NV_ALIGN_SUFFIX(n) __attribute__((aligned(n)))
#endif
