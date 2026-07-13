#!/usr/bin/env bash
#
# mayhem/build.sh — build all five OSS-Fuzz-parity cryptofuzz targets
# (cryptofuzz-boringssl, -boringssl-noasm, -openssl, -openssl-noasm, -nss),
# a standalone run-once reproducer for each, and the known-answer test binary
# run by mayhem/test.sh.
#
# Air-gapped: BoringSSL, OpenSSL, NSPR and NSS are vendored into the image at
# pinned revisions by mayhem/Dockerfile (/opt/boringssl, /opt/openssl,
# /opt/nsswork); nothing here touches the network. Library builds are guarded
# by their output artifact, so a re-run only rebuilds the cryptofuzz layer.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

FUZZ_CFLAGS="-fsanitize=fuzzer-no-link $SANITIZER_FLAGS $DEBUG_FLAGS -O2"

# ---------- 1) crypto libraries (vendored, pinned; guarded for idempotent re-runs) ----
# BoringSSL, with and without assembly optimizations.
bssl_build() {  # <build-dir> <extra-cmake-args...>
    local bdir="$1"; shift
    [ -f "/opt/boringssl/$bdir/crypto/libcrypto.a" ] && return 0
    rm -rf "/opt/boringssl/$bdir"
    cmake -GNinja -S /opt/boringssl -B "/opt/boringssl/$bdir" \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
        -DCMAKE_C_FLAGS="$FUZZ_CFLAGS" -DCMAKE_CXX_FLAGS="$FUZZ_CFLAGS" \
        -DBORINGSSL_ALLOW_CXX_RUNTIME=1 "$@"
    ninja -C "/opt/boringssl/$bdir" -j"$MAYHEM_JOBS" crypto
}
bssl_build build-asm
bssl_build build-noasm -DOPENSSL_NO_ASM=1

# OpenSSL, with and without assembly optimizations.
ossl_build() {  # <src-dir> <extra-config-args...>
    local odir="$1"; shift
    [ -f "$odir/libcrypto.a" ] && return 0
    [ -d "$odir" ] || cp -rT /opt/openssl "$odir"
    ( cd "$odir" && \
      ./config enable-md2 enable-rc5 no-shared no-tests "$@" $FUZZ_CFLAGS && \
      make -j"$MAYHEM_JOBS" build_libs )
}
ossl_build /opt/openssl
ossl_build /opt/openssl-noasm no-asm

# NSS (+NSPR), upstream's own fuzz build (same flags as upstream CI's build-nss.sh).
if [ ! -f /opt/nsswork/dist/Debug/lib/libnss_static.a ]; then
    ( cd /opt/nsswork && ./nss/build.sh -c --fuzz --disable-tests )
fi

# ---------- 2) the five cryptofuzz targets --------------------------------------------
python3 gen_repository.py

OBJS="bignum_fuzzer_importer.o botan_importer.o builtin_tests_importer.o components.o crypto.o datasource.o driver.o ecc_diff_fuzzer_exporter.o ecc_diff_fuzzer_importer.o entry.o executor.o expmod.o mutator.o mutatorpool.o numbers.o openssl_importer.o operation.o options.o repository.o tests.o util.o wycheproof.o z3.o"

# Standalone driver objects (run-once reproducer, no libFuzzer runtime). cryptofuzz's
# custom mutator references LLVMFuzzerMutate, which only libFuzzer provides — stub it.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o /tmp/standalone_main.o
printf '#include <stddef.h>\n#include <stdint.h>\nsize_t LLVMFuzzerMutate(uint8_t *d, size_t s, size_t m){(void)d;(void)m;return s;}\n' > /tmp/mutate_stub.c
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c /tmp/mutate_stub.c -o /tmp/mutate_stub.o

build_target() {  # <target-name> <module-dir> <module-env...>
    local name="$1" moddir="$2"; shift 2
    local extra_link=""
    [ "$moddir" = nss ] && extra_link="-lsqlite3"

    # exactly one module.a may exist at link time (the root Makefile globs them)
    local d
    for d in modules/*/; do rm -f "$d/module.a"; done
    make -C "modules/$moddir" clean >/dev/null 2>&1 || true
    env "$@" CFLAGS="$FUZZ_CFLAGS" make -C "modules/$moddir" -j"$MAYHEM_JOBS"

    make clean >/dev/null 2>&1 || true
    env "$@" LIBFUZZER_LINK="$LIB_FUZZING_ENGINE" LINK_FLAGS="$extra_link" \
        make -j"$MAYHEM_JOBS" cryptofuzz
    cp cryptofuzz "/mayhem/$name"

    env "$@" bash -c "\$CXX \$CXXFLAGS $OBJS modules/$moddir/module.a \
        /tmp/standalone_main.o /tmp/mutate_stub.o \
        third_party/cpu_features/build/libcpu_features.a $extra_link \
        -o /mayhem/$name-standalone"
}

BSSL_CXX="$FUZZ_CFLAGS -D_GLIBCXX_DEBUG -DCRYPTOFUZZ_BORINGSSL -I /opt/boringssl/include"
build_target cryptofuzz-boringssl openssl \
    CXXFLAGS="$BSSL_CXX" \
    OPENSSL_INCLUDE_PATH=/opt/boringssl/include \
    OPENSSL_LIBCRYPTO_A_PATH=/opt/boringssl/build-asm/crypto/libcrypto.a
build_target cryptofuzz-boringssl-noasm openssl \
    CXXFLAGS="$BSSL_CXX" \
    OPENSSL_INCLUDE_PATH=/opt/boringssl/include \
    OPENSSL_LIBCRYPTO_A_PATH=/opt/boringssl/build-noasm/crypto/libcrypto.a

OSSL_CXX="$FUZZ_CFLAGS -D_GLIBCXX_DEBUG"
build_target cryptofuzz-openssl openssl \
    CXXFLAGS="$OSSL_CXX -I /opt/openssl/include" \
    OPENSSL_INCLUDE_PATH=/opt/openssl/include \
    OPENSSL_LIBCRYPTO_A_PATH=/opt/openssl/libcrypto.a
build_target cryptofuzz-openssl-noasm openssl \
    CXXFLAGS="$OSSL_CXX -I /opt/openssl-noasm/include" \
    OPENSSL_INCLUDE_PATH=/opt/openssl-noasm/include \
    OPENSSL_LIBCRYPTO_A_PATH=/opt/openssl-noasm/libcrypto.a

build_target cryptofuzz-nss nss \
    CXXFLAGS="$FUZZ_CFLAGS -D_GLIBCXX_DEBUG -DCRYPTOFUZZ_NSS -DCRYPTOFUZZ_NO_OPENSSL -I /opt/nsswork/dist/public/nss -I /opt/nsswork/dist/Debug/include/nspr" \
    NSS_NSPR_PATH=/opt/nsswork

# ---------- 3) test binary for mayhem/test.sh -----------------------------------------
# Known-answer tests over the same BoringSSL libcrypto the fuzz targets drive
# (upstream ships no runnable unit-test suite — its CI is build-only). Linked
# against the sanitized libcrypto, so sanitizers are enabled at link.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -O1 $COVERAGE_FLAGS -I /opt/boringssl/include \
    mayhem/kat.c /opt/boringssl/build-asm/crypto/libcrypto.a -lpthread -lstdc++ \
    -o /mayhem/cryptofuzz-kat

echo "build.sh: OK"
