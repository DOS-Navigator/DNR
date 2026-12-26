/* Stands in for the file of this name in Chromium's build system, which is not used here.
 * PDFium knows the fonts and files of Windows and Linux; every other system is treated
 * like Linux, so that nothing but the C library is needed. */
#ifndef BUILD_BUILD_CONFIG_H_
#define BUILD_BUILD_CONFIG_H_

#define BUILDFLAG(flag) (BUILDFLAG_INTERNAL_##flag())

#if defined(_WIN32)
#define BUILDFLAG_INTERNAL_IS_WIN() (1)
#define BUILDFLAG_INTERNAL_IS_LINUX() (0)
#define BUILDFLAG_INTERNAL_IS_POSIX() (0)
#else
#define BUILDFLAG_INTERNAL_IS_WIN() (0)
#define BUILDFLAG_INTERNAL_IS_LINUX() (1)
#define BUILDFLAG_INTERNAL_IS_POSIX() (1)
#endif
#define BUILDFLAG_INTERNAL_IS_ANDROID() (0)
#define BUILDFLAG_INTERNAL_IS_APPLE() (0)
#define BUILDFLAG_INTERNAL_IS_CHROMEOS() (0)
#define BUILDFLAG_INTERNAL_IS_FUCHSIA() (0)
#define BUILDFLAG_INTERNAL_IS_IOS() (0)
#define BUILDFLAG_INTERNAL_IS_MAC() (0)
#define BUILDFLAG_INTERNAL_IS_ASMJS() (0)

#define COMPILER_GCC 1
#if __SIZEOF_WCHAR_T__ == 2
#define WCHAR_T_IS_UTF16 1
#define WCHAR_T_IS_16_BIT 1
#else
#define WCHAR_T_IS_UTF32 1
#define WCHAR_T_IS_32_BIT 1
#endif

#if defined(__x86_64__)
#define ARCH_CPU_X86_FAMILY 1
#define ARCH_CPU_X86_64 1
#elif defined(__i386__)
#define ARCH_CPU_X86_FAMILY 1
#define ARCH_CPU_X86 1
#elif defined(__aarch64__)
#define ARCH_CPU_ARM_FAMILY 1
#define ARCH_CPU_ARM64 1
#elif defined(__arm__)
#define ARCH_CPU_ARM_FAMILY 1
#define ARCH_CPU_ARMEL 1
#elif defined(__powerpc64__)
#define ARCH_CPU_PPC64_FAMILY 1
#define ARCH_CPU_PPC64 1
#endif
#if __SIZEOF_POINTER__ == 8
#define ARCH_CPU_64_BITS 1
#else
#define ARCH_CPU_32_BITS 1
#endif
#define ARCH_CPU_LITTLE_ENDIAN 1

#endif  /* BUILD_BUILD_CONFIG_H_ */