#!/usr/bin/env bash
#
# mayhem/test.sh — behavioral oracle for the cryptofuzz-boringssl integration.
#
# AUTHORED oracle: upstream cryptofuzz ships NO runnable unit-test suite (its CI,
# .github/workflows/pr.yml, is build-only; there is no make check/ctest target).
# So this runs /mayhem/cryptofuzz-kat (built by mayhem/build.sh from mayhem/kat.c):
# known-answer tests (FIPS 180 SHA-1/SHA-256, RFC 4231 HMAC, NIST AES-128-GCM)
# over the same BoringSSL libcrypto the fuzz target drives. Each check asserts an
# exact expected digest/ciphertext — a program neutered to exit(0) prints no PASS
# lines and fails here.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

EXPECTED=4
KAT=/mayhem/cryptofuzz-kat
if [ ! -x "$KAT" ]; then
  echo "FATAL: $KAT missing — mayhem/build.sh should have built it" >&2
  emit_ctrf "cryptofuzz-boringssl-kat" 0 "$EXPECTED"
  exit 1
fi

out="$("$KAT" 2>&1)"; rc=$?
printf '%s\n' "$out"
passed=$(printf '%s\n' "$out" | grep -c '^PASS ')
failed=$(printf '%s\n' "$out" | grep -c '^FAIL ')
# Missing checks (e.g. the binary was neutered and printed nothing) count as failures.
if [ "$passed" -lt "$EXPECTED" ]; then
  missing=$(( EXPECTED - passed ))
  [ "$failed" -lt "$missing" ] && failed=$missing
fi
[ "$rc" -ne 0 ] && [ "$failed" -eq 0 ] && failed=1

emit_ctrf "cryptofuzz-boringssl-kat" "$passed" "$failed"
