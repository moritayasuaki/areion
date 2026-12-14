/* Build this probe for baseline x86-64, even when testing faster profiles. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __x86_64__
#include <cpuid.h>
#endif

/* Each higher level satisfies every lower profile's requirements. */
enum profile { unsupported, legacy, vex, batch_avx2, batch_vaes256, batch_vaes512 };
enum {
    aes = 1u << 25, osxsave = 1u << 27, avx = 1u << 28, /* CPUID.1:ECX */
    vex_flags = aes | osxsave | avx,
    avx2 = 1u << 5, avx512f = 1u << 16,              /* CPUID.7.0:EBX */
    vaes = 1u << 9,                                   /* CPUID.7.0:ECX */
    xmm = 1u << 1, ymm = 1u << 2,                    /* XCR0 */
    opmask = 1u << 5, zmm_hi256 = 1u << 6, hi16_zmm = 1u << 7,
    zmm_state = opmask | zmm_hi256 | hi16_zmm
};

static enum profile select_profile(unsigned ecx, unsigned xcr0, unsigned ebx7, unsigned ecx7) {
    if (!(ecx & aes))
        return unsupported;
    /* VEX.128 AES needs AVX state enabled, even with XMM operands only. */
    if ((ecx & vex_flags) != vex_flags || (xcr0 & (xmm | ymm)) != (xmm | ymm))
        return legacy;
    if (!(ebx7 & avx2))
        return vex;
    if (!(ecx7 & vaes))
        return batch_avx2;
    if (!(ebx7 & avx512f) || (xcr0 & zmm_state) != zmm_state)
        return batch_vaes256;
    return batch_vaes512;
}

static enum profile detect(void) {
#ifdef __x86_64__
    unsigned eax, ebx, ecx, edx, xcr0 = 0, ebx7 = 0, ecx7 = 0;
    if (!__get_cpuid(1, &eax, &ebx, &ecx, &edx))
        return unsupported;
    /* OSXSAVE must be set before executing XGETBV. Only low bits matter. */
    if ((ecx & vex_flags) == vex_flags) {
        __asm__ volatile ("xgetbv" : "=a"(xcr0), "=d"(edx) : "c"(0));
        /* __get_cpuid_count checks the highest supported leaf first. */
        __get_cpuid_count(7, 0, &eax, &ebx7, &ecx7, &edx);
    }
    return select_profile(ecx, xcr0, ebx7, ecx7);
#else
    return unsupported;
#endif
}

static int self_test(void) {
    const unsigned enabled = 1u | xmm | ymm;
    const unsigned full = enabled | zmm_state, features = avx2 | avx512f;
    if (select_profile(0, 0, 0, 0) != unsupported ||
        select_profile(avx | osxsave, full, features, vaes) != unsupported ||
        select_profile(aes, 0, 0, 0) != legacy ||
        select_profile(aes | avx, full, features, vaes) != legacy ||
        select_profile(aes | osxsave, full, features, vaes) != legacy ||
        select_profile(vex_flags, full ^ xmm, features, vaes) != legacy ||
        select_profile(vex_flags, full ^ ymm, features, vaes) != legacy ||
        select_profile(vex_flags, enabled, 0, 0) != vex ||
        select_profile(vex_flags, full, avx512f, vaes) != vex ||
        select_profile(vex_flags, enabled, avx2, 0) != batch_avx2 ||
        select_profile(vex_flags, full, features, 0) != batch_avx2 ||
        select_profile(vex_flags, enabled, avx2, vaes) != batch_vaes256 ||
        select_profile(vex_flags, full, avx2, vaes) != batch_vaes256 ||
        select_profile(vex_flags, full ^ opmask, features, vaes) != batch_vaes256 ||
        select_profile(vex_flags, full ^ zmm_hi256, features, vaes) != batch_vaes256 ||
        select_profile(vex_flags, full ^ hi16_zmm, features, vaes) != batch_vaes256 ||
        select_profile(vex_flags, full, features, vaes) != batch_vaes512 ||
        select_profile(~0u, ~0u, ~0u, ~0u) != batch_vaes512)
        return EXIT_FAILURE;
    return EXIT_SUCCESS;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--self-test"))
        return self_test();
    if (argc == 2 && !strcmp(argv[1], "--wide")) {
        enum profile p = detect();
        if ((p >= batch_avx2 && puts("x86_avx2") < 0) ||
            (p >= batch_vaes256 && puts("x86_vaes256") < 0) ||
            (p >= batch_vaes512 && puts("x86_vaes512") < 0))
            return EXIT_FAILURE;
        return EXIT_SUCCESS;
    }
    if (argc != 1)
        return EXIT_FAILURE;
    enum profile p = detect();
    if (p == unsupported)
        return EXIT_FAILURE;
    return puts(p >= vex ? "x86_vex" : "x86_64") < 0 ? EXIT_FAILURE : EXIT_SUCCESS;
}
