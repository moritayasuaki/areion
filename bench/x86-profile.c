/* Build this probe for baseline x86-64, even when testing faster profiles. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __x86_64__
#include <cpuid.h>
#endif

enum profile { unsupported, legacy, vex };
enum {
    aes = 1u << 25, osxsave = 1u << 27, avx = 1u << 28, /* CPUID.1:ECX */
    vex_flags = aes | osxsave | avx,
    xmm = 1u << 1, ymm = 1u << 2                       /* XCR0 */
};

static enum profile select_profile(unsigned ecx, unsigned xcr0) {
    if (!(ecx & aes))
        return unsupported;
    /* VEX.128 AES needs AVX state enabled, even with XMM operands only. */
    if ((ecx & vex_flags) == vex_flags && (xcr0 & (xmm | ymm)) == (xmm | ymm))
        return vex;
    return legacy;
}

static enum profile detect(void) {
#ifdef __x86_64__
    unsigned eax, ebx, ecx, edx, xcr0 = 0;
    if (!__get_cpuid(1, &eax, &ebx, &ecx, &edx))
        return unsupported;
    /* OSXSAVE must be set before executing XGETBV. Only low bits matter. */
    if ((ecx & vex_flags) == vex_flags)
        __asm__ volatile ("xgetbv" : "=a"(xcr0), "=d"(edx) : "c"(0));
    return select_profile(ecx, xcr0);
#else
    return unsupported;
#endif
}

static int self_test(void) {
    const unsigned enabled = 1u | xmm | ymm;
    if (select_profile(0, 0) != unsupported ||
        select_profile(avx | osxsave, enabled) != unsupported ||
        select_profile(aes, 0) != legacy ||
        select_profile(aes | avx, enabled) != legacy ||
        select_profile(aes | osxsave, enabled) != legacy ||
        select_profile(vex_flags, 1u | xmm) != legacy ||
        select_profile(vex_flags, 1u | ymm) != legacy ||
        select_profile(vex_flags, enabled) != vex ||
        select_profile(~0u, ~0u) != vex)
        return EXIT_FAILURE;
    return EXIT_SUCCESS;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--self-test"))
        return self_test();
    if (argc != 1)
        return EXIT_FAILURE;
    enum profile p = detect();
    if (p == unsupported)
        return EXIT_FAILURE;
    return puts(p == vex ? "x86_vex" : "x86_64") < 0 ? EXIT_FAILURE : EXIT_SUCCESS;
}
