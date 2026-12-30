#!/bin/bash
# Times one hosted unit-test run. No signing, no secrets.
set -eo pipefail

: "${PROJECT:?}" "${SCHEME:?}" "${TEST_TARGET:?}" "${TEST_DIR:?}"
CACHE="${CACHE:-off}"
SHARD="${SHARD:-all}"
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode_27.3.app/Contents/Developer}"
export DEVELOPER_DIR

if [[ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
  echo "Xcode 27.3 is not on this image. Looked in $DEVELOPER_DIR"
  ls -d /Applications/Xcode*.app || true
  exit 1
fi

xcode_ver="$("$DEVELOPER_DIR/usr/bin/xcodebuild" -version | paste -sd ' ' -)"
echo "XCODE $xcode_ver"
echo "COMMIT $(git rev-parse HEAD)"
echo "MACHINE cores=$(sysctl -n hw.ncpu) mem_bytes=$(sysctl -n hw.memsize)"

signing=(
  CODE_SIGNING_ALLOWED=NO
  CODE_SIGNING_REQUIRED=NO
  "CODE_SIGN_IDENTITY="
  "DEVELOPMENT_TEAM="
  "PROVISIONING_PROFILE_SPECIFIER="
  "PROVISIONING_PROFILE="
)

cache_args=()
if [[ "$CACHE" == "on" ]]; then
  mkdir -p /Users/runner/Library/Developer/Xcode/CompilationCache.noindex
  cache_args=(
    COMPILATION_CACHE_ENABLE_CACHING=YES
    COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES
  )
fi

only=()
if [[ "$SHARD" != "all" ]]; then
  shard_file="${RUNNER_TEMP:-/tmp}/only-testing.txt"
  TEST_DIR="$TEST_DIR" TEST_TARGET="$TEST_TARGET" SHARD="$SHARD" python3 - "$shard_file" <<'PY'
import os, pathlib, re, sys
root = pathlib.Path(os.environ["TEST_DIR"])
target = os.environ["TEST_TARGET"]
shard = os.environ["SHARD"]
kind = re.compile(
    r"^(?:@\w+\s+)*(?:public |internal |private |open |final )*(?:class|struct|actor)\s+([A-Za-z_][A-Za-z0-9_]*)",
    re.M,
)
names = []
for path in sorted(root.rglob("*.swift")):
    text = path.read_text(errors="replace")
    if "@Test" not in text and "XCTestCase" not in text and "func test" not in text:
        continue
    found = kind.findall(text)
    stem = path.stem
    names.append(stem if stem in found else (found[0] if found else stem))
seen = []
for name in names:
    if name not in seen:
        seen.append(name)
half = (len(seen) + 1) // 2
picked = seen[:half] if shard == "a" else seen[half:]
out = pathlib.Path(sys.argv[1])
out.write_text("".join(f"-only-testing:{target}/{name}\n" for name in picked))
print(f"shard {shard} files {len(picked)} of {len(seen)}")
PY
  while IFS= read -r line; do
    [[ -n "$line" ]] && only+=("$line")
  done < "$shard_file"
  if [[ ${#only[@]} -eq 0 ]]; then
    echo "Shard $SHARD selected no tests"
    exit 1
  fi
fi

derived="$PWD/.derived"
common=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -configuration Debug
  -destination "platform=macOS,arch=arm64"
  -derivedDataPath "$derived"
)

build_start=$(date +%s)
set +e
xcodebuild "${common[@]}" build-for-testing "${signing[@]}" "${cache_args[@]}"
build_status=$?
set -e
build_s=$(( $(date +%s) - build_start ))

log="${RUNNER_TEMP:-/tmp}/xcode-test.log"
test_status="skipped"
test_s=0
if [[ "$build_status" -eq 0 ]]; then
  test_start=$(date +%s)
  set +e
  set -o pipefail
  xcodebuild "${common[@]}" test-without-building "${only[@]}" "${signing[@]}" "${cache_args[@]}" | tee "$log"
  test_status=$?
  set +o pipefail
  set -e
  test_s=$(( $(date +%s) - test_start ))
fi

xctest=0
swift=0
if [[ -f "$log" ]]; then
  xctest=$(grep -E 'Executed [0-9]+ test' "$log" | awk '{s+=$2} END {print s+0}')
  swift=$(grep -E 'Test run with [0-9]+ tests' "$log" | tail -1 | awk '{print $4}')
  swift=${swift:-0}
  echo "TEST_LINES"
  grep -E 'Executed [0-9]+ test|Test run with [0-9]+ tests|failed \(' "$log" | tail -30 || true
fi

cache_bytes=0
if [[ -d /Users/runner/Library/Developer/Xcode/CompilationCache.noindex ]]; then
  cache_bytes=$(du -sk /Users/runner/Library/Developer/Xcode/CompilationCache.noindex | awk '{print $1}')
fi

commit="$(git rev-parse HEAD)"
echo "GITHUB_MAC_TIMING commit=${commit} xcode=\"${xcode_ver}\" cache=${CACHE} shard=${SHARD} build_s=${build_s} test_s=${test_s} xctest=${xctest} swift=${swift} cache_kb=${cache_bytes} build_status=${build_status} test_status=${test_status}"
{
  echo "### Hosted Mac timing"
  echo ""
  echo "- Xcode: ${xcode_ver}"
  echo "- cache: ${CACHE}"
  echo "- shard: ${SHARD}"
  echo "- build_s: ${build_s}"
  echo "- test_s: ${test_s}"
  echo "- xctest lines summed: ${xctest}"
  echo "- swift testing last count: ${swift}"
  echo "- compilation cache KiB: ${cache_bytes}"
  echo "- build_status: ${build_status}"
  echo "- test_status: ${test_status}"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

if [[ "$build_status" -ne 0 ]]; then
  exit "$build_status"
fi
exit "$test_status"
