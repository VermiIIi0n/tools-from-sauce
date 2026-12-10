#!/usr/bin/env bash
# Comprehensive unit, syntax, multi-shell, and dry-run test suite for tools-from-sauce.
# Compatible with Bash 3.2+ (macOS) and Bash 5.x (Ubuntu/Debian).

set -euo pipefail

REPO_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS_COUNT=0
FAIL_COUNT=0

_tmp_base="${TMPDIR:-/tmp}"
_tmp_base="${_tmp_base%/}"
TMP_TEST_DIR="$(mktemp -d "${_tmp_base}/tfs-tests.XXXXXX")"
TMP_TEST_DIR="$(cd -P "$TMP_TEST_DIR" && pwd)"
trap 'rm -rf "$TMP_TEST_DIR"' EXIT

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '  [PASS] %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '  [FAIL] %s\n' "$1" >&2
}

assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="$3"
    if [[ "$expected" == "$actual" ]]; then
        pass "$msg"
    else
        fail "$msg (expected='$expected', actual='$actual')"
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        pass "$msg"
    else
        fail "$msg (expected output to contain '$needle')"
    fi
}

assert_not_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        pass "$msg"
    else
        fail "$msg (did not expect output to contain '$needle')"
    fi
}

# ---------------------------------------------------------------------------
# 1. Syntax & lint checks
# ---------------------------------------------------------------------------
printf '==> 1. Syntax & lint checks\n'

for f in "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/tests/*.sh; do
    if bash -n "$f"; then
        pass "bash -n $(basename "$f")"
    else
        fail "bash -n $(basename "$f")"
    fi
done

if sh -n "$REPO_ROOT/scripts/env.sh"; then
    pass "sh -n scripts/env.sh"
else
    fail "sh -n scripts/env.sh"
fi

if command -v zsh >/dev/null 2>&1; then
    if zsh -n "$REPO_ROOT/scripts/env.sh"; then
        pass "zsh -n scripts/env.sh"
    else
        fail "zsh -n scripts/env.sh"
    fi
fi

if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x -P "$REPO_ROOT/scripts" -S warning "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/tests/*.sh; then
        pass "shellcheck passed on all scripts"
    else
        fail "shellcheck reported warnings/errors"
    fi
else
    printf '  [SKIP] shellcheck not installed\n'
fi

# ---------------------------------------------------------------------------
# 2. Unit tests for scripts/utils.sh
# ---------------------------------------------------------------------------
printf '==> 2. Unit tests for scripts/utils.sh\n'

# shellcheck source=../scripts/utils.sh
source "$REPO_ROOT/scripts/utils.sh"

# Platform helpers
os_val="$(detect_os)"
if [[ "$os_val" == "macos" || "$os_val" == "linux" ]]; then
    pass "detect_os returned valid OS ($os_val)"
else
    fail "detect_os returned unexpected value: $os_val"
fi

cpus="$(cpu_count)"
if [[ "$cpus" =~ ^[0-9]+$ ]] && (( cpus > 0 )); then
    pass "cpu_count returned positive integer ($cpus)"
else
    fail "cpu_count returned invalid value: $cpus"
fi

arch_flag="$(native_arch_flag)"
if [[ "$arch_flag" == "-march=native" || "$arch_flag" == "-mcpu=native" || "$arch_flag" == "-mcpu=apple-m1" ]]; then
    pass "native_arch_flag returned valid flag ($arch_flag)"
else
    fail "native_arch_flag returned unexpected flag: $arch_flag"
fi
assert_eq "-O2" "$(TFS_ARCH_FLAG=-O2 native_arch_flag)" "native_arch_flag respects TFS_ARCH_FLAG override"

rust_cpu="$(native_rust_target_cpu)"
if [[ "$rust_cpu" == "native" || "$rust_cpu" == "apple-m1" ]]; then
    pass "native_rust_target_cpu returned valid target ($rust_cpu)"
else
    fail "native_rust_target_cpu returned unexpected target: $rust_cpu"
fi

# resolve_path: existing, non-existent nested, spaces
mkdir -p "$TMP_TEST_DIR/dir with space"
resolved_existing="$(resolve_path "$TMP_TEST_DIR/dir with space")"
expected_base="$(cd -P "$TMP_TEST_DIR" && pwd)"
assert_eq "$expected_base/dir with space" "$resolved_existing" "resolve_path handles existing path with spaces"

resolved_nested="$(resolve_path "$TMP_TEST_DIR/nonexistent/a/b")"
assert_eq "$expected_base/nonexistent/a/b" "$resolved_nested" "resolve_path handles non-existent nested path"

# script_dir via symlink
ln -s "$REPO_ROOT/scripts/utils.sh" "$TMP_TEST_DIR/utils_link.sh"
resolved_sdir="$(script_dir "$TMP_TEST_DIR/utils_link.sh")"
assert_eq "$(cd -P "$REPO_ROOT/scripts" && pwd)" "$resolved_sdir" "script_dir follows symlinks"

# parse_common_flags preserves spaces and parses both -dry and -quiet
DRY=false
QUIET=false
parse_common_flags -dry --quiet --opt "hello world" --flag=value
assert_eq "true" "$DRY" "parse_common_flags sets DRY=true"
assert_eq "true" "$QUIET" "parse_common_flags sets QUIET=true"
assert_eq "3" "${#REMAINING_ARGS[@]}" "parse_common_flags preserves remaining arg count"
assert_eq "hello world" "${REMAINING_ARGS[1]}" "parse_common_flags preserves spaces in args"

# update_flags_from_arg handles BOTH -dry and -quiet simultaneously
DRY=false
QUIET=false
update_flags_from_arg -dry -quiet || true
assert_eq "true" "$DRY" "update_flags_from_arg sets DRY=true with both flags"
assert_eq "true" "$QUIET" "update_flags_from_arg sets QUIET=true with both flags"
DRY=false
QUIET=false

# has_arg exact match (no false substring match)
if has_arg -dry --disable-dry-run --other; then
    fail "has_arg falsely matched substring"
else
    pass "has_arg rejects substring false positives"
fi
if has_arg --enable-libx264 --enable-gpl --enable-libx264; then
    pass "has_arg matches exact element"
else
    fail "has_arg failed to match exact element"
fi

# strip_flag leaves no empty elements
strip_flag -cinstall -cinstall --lib --library-type=staticlib
assert_eq "2" "${#REMAINING_ARGS[@]}" "strip_flag removes flag without empty elements"
assert_eq "--lib" "${REMAINING_ARGS[0]}" "strip_flag preserves following args"

# extract_opt handles =value, separate value, last-wins, spaces, trailing flag, empty result
val=""
extract_opt val --prefix --foo --prefix=/first --prefix "/second path" --bar
assert_eq "/second path" "$val" "extract_opt takes last occurrence and preserves spaces"
assert_eq "2" "${#REMAINING_ARGS[@]}" "extract_opt strips all occurrences of extracted option"
assert_eq "--foo" "${REMAINING_ARGS[0]}" "extract_opt keeps unrelated flags intact"

val="default"
if extract_opt val --prefix --prefix; then
    fail "extract_opt should not succeed when flag has no value at end of args"
else
    assert_eq "default" "$val" "extract_opt handles trailing flag without out-of-bounds error"
fi

# Bash 3.2 set -u safety when REMAINING_ARGS is empty
val=""
extract_opt val --prefix --prefix=/only
empty_copy=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
assert_eq "0" "${#empty_copy[@]}" "empty REMAINING_ARGS copy is safe under set -u"

# map_package cross-platform mappings
assert_eq "build-essential" "$(map_package apt build-tools)" "map_package apt build-tools"
assert_eq "" "$(map_package brew build-tools)" "map_package brew build-tools is empty"
assert_eq "openssl@3" "$(map_package brew openssl-dev)" "map_package brew openssl-dev -> openssl@3"
assert_eq "libssl-dev" "$(map_package apt openssl-dev)" "map_package apt openssl-dev -> libssl-dev"
assert_eq "libsvtav1enc-dev" "$(map_package apt svtav1-dev)" "map_package apt svtav1-dev -> libsvtav1enc-dev"
assert_eq "svt-av1" "$(map_package brew svtav1-dev)" "map_package brew svtav1-dev -> svt-av1"
assert_eq "libsrt-gnutls-dev" "$(map_package apt srt-dev)" "map_package apt srt-dev -> libsrt-gnutls-dev"
assert_eq "" "$(map_package brew numa-dev)" "map_package brew numa-dev is skipped on macOS"
assert_eq "gettext" "$(map_package brew autopoint)" "map_package brew autopoint -> gettext"
assert_eq "pkgconf" "$(map_package brew pkg-config)" "map_package brew pkg-config -> pkgconf"

# optional_run: DRY mode does not execute command
DRY=true
optional_run touch "$TMP_TEST_DIR/should_not_exist" >/dev/null
if [[ ! -e "$TMP_TEST_DIR/should_not_exist" ]]; then
    pass "optional_run respects DRY=true"
else
    fail "optional_run executed command in DRY mode"
fi
DRY=false

# optional_run: QUIET mode runs synchronously (regression test for broken '&')
QUIET=true
quiet_marker="$TMP_TEST_DIR/quiet_sync_marker"
optional_run bash -c "sleep 0.1 && printf synced > '$quiet_marker'" >/dev/null
if [[ -f "$quiet_marker" && "$(cat "$quiet_marker")" == "synced" ]]; then
    pass "optional_run runs synchronously when QUIET=true"
else
    fail "optional_run did not run synchronously in QUIET mode"
fi

# optional_run: QUIET mode returns non-zero and prints failure tail
quiet_err_out="$(optional_run bash -c 'echo quiet-boom-line; exit 7' 2>&1 || true)"
assert_contains "$quiet_err_out" "quiet-boom-line" "optional_run dumps failure output in QUIET mode"
QUIET=false

# is_writable_target
if is_writable_target "$TMP_TEST_DIR/new/nested/target"; then
    pass "is_writable_target returns true for nested path under writable dir"
else
    fail "is_writable_target failed for writable dir"
fi

# Ownership helpers work on current OS (GNU Linux / BSD macOS)
owner_str="$(who_owns "$TMP_TEST_DIR")"
if [[ "$owner_str" == *:* && "$owner_str" != ":" ]]; then
    pass "who_owns works on $(detect_os) ($owner_str)"
else
    fail "who_owns returned invalid value: '$owner_str'"
fi

# git_sync: clone, pull update, and recovery from corrupted dir
bare_repo="$TMP_TEST_DIR/bare.git"
seed_repo="$TMP_TEST_DIR/seed"
clone_dest="$TMP_TEST_DIR/cloned"
git init --bare -q "$bare_repo"
git init -q "$seed_repo"
git -C "$seed_repo" config user.email "test@example.com"
git -C "$seed_repo" config user.name "Test"
git -C "$seed_repo" config commit.gpgsign false
printf 'v1\n' >"$seed_repo/file.txt"
git -C "$seed_repo" add file.txt
git -C "$seed_repo" commit -q -m "init"
git -C "$seed_repo" push -q "$bare_repo" HEAD:master
git -C "$bare_repo" symbolic-ref HEAD refs/heads/master

git_sync "$bare_repo" "$clone_dest" >/dev/null 2>&1
assert_eq "v1" "$(cat "$clone_dest/file.txt")" "git_sync clones fresh repository"

printf 'v2\n' >"$seed_repo/file.txt"
git -C "$seed_repo" commit -q -am "update"
git -C "$seed_repo" push -q "$bare_repo" HEAD:master
git_sync "$bare_repo" "$clone_dest" >/dev/null 2>&1
assert_eq "v2" "$(cat "$clone_dest/file.txt")" "git_sync pulls updates on shallow clone"

rm -rf "$clone_dest/.git"
git_sync "$bare_repo" "$clone_dest" >/dev/null 2>&1
assert_eq "v2" "$(cat "$clone_dest/file.txt")" "git_sync recovers from non-git directory"

# write_tool_env & PATH deduplication
env_file="$TMP_TEST_DIR/test_tool_env.sh"
tool_bin="$TMP_TEST_DIR/my tool/bin"
write_tool_env "$env_file" "$tool_bin" "MY_TOOL_VER=1.2.3"
env_test_out="$(bash -c "
    PATH='/usr/bin:/bin'
    source '$env_file'
    source '$env_file'
    printf '%s|%s\n' \"\$PATH\" \"\$MY_TOOL_VER\"
")"
assert_eq "$tool_bin:/usr/bin:/bin|1.2.3" "$env_test_out" "write_tool_env deduplicates PATH and exports vars"

# ---------------------------------------------------------------------------
# 3. Multi-shell tests for scripts/env.sh
# ---------------------------------------------------------------------------
printf '==> 3. Multi-shell tests for scripts/env.sh\n'

env_sandbox="$TMP_TEST_DIR/env_repo"
mkdir -p "$env_sandbox/scripts" "$env_sandbox/env"
cp "$REPO_ROOT/scripts/env.sh" "$env_sandbox/scripts/env.sh"
cp "$REPO_ROOT/scripts/env.sh" "$env_sandbox/env.sh"

# Empty env/ directory should not error in bash, sh, or zsh
for shell_bin in bash sh zsh; do
    if ! command -v "$shell_bin" >/dev/null 2>&1; then
        continue
    fi
    if "$shell_bin" -c ". '$env_sandbox/scripts/env.sh'"; then
        pass "env.sh handles empty env/ cleanly in $shell_bin"
    else
        fail "env.sh failed with empty env/ in $shell_bin"
    fi
done

# Populated env/ directory: test sourcing from BOTH scripts/env.sh AND root env.sh
write_tool_env "$env_sandbox/env/alpha_env.sh" "/opt/tfs alpha/bin" "ALPHA_VAR=ok"
write_tool_env "$env_sandbox/env/beta_env.sh" "/opt/tfs-beta/bin" "BETA_VAR=42"

for shell_bin in bash zsh; do
    if ! command -v "$shell_bin" >/dev/null 2>&1; then
        continue
    fi
    for entry in "$env_sandbox/scripts/env.sh" "$env_sandbox/env.sh"; do
        out="$("$shell_bin" -c "
            PATH='/usr/bin:/bin'
            . '$entry'
            . '$entry'
            printf '%s|%s|%s\n' \"\$PATH\" \"\$ALPHA_VAR\" \"\$BETA_VAR\"
        ")"
        assert_eq "/opt/tfs-beta/bin:/opt/tfs alpha/bin:/usr/bin:/bin|ok|42" "$out" \
            "$(basename "$(dirname "$entry")")/$(basename "$entry") works and deduplicates in $shell_bin"
    done
done

# ---------------------------------------------------------------------------
# 4. Dry-run integration tests for all scripts in isolated copy
# ---------------------------------------------------------------------------
printf '==> 4. Dry-run integration tests\n'

dry_repo="$TMP_TEST_DIR/dry_repo"
mkdir -p "$dry_repo"
cp -R "$REPO_ROOT/scripts" "$dry_repo/scripts"

LAST_DRY_OUT=""
run_dry_test() {
    local label="$1"
    shift
    LAST_DRY_OUT=""
    if LAST_DRY_OUT="$("$@" 2>&1)"; then
        pass "dry-run: $label"
    else
        fail "dry-run: $label"
        printf '%s\n' "$LAST_DRY_OUT" >&2
        return 1
    fi
}

run_dry_test "nasm.sh" bash "$dry_repo/scripts/nasm.sh" -dry --prefix="$dry_repo/nasm_custom"
assert_contains "$LAST_DRY_OUT" "./configure --prefix=$dry_repo/nasm_custom" "nasm.sh passes prefix in dry-run"
assert_not_contains "$LAST_DRY_OUT" "autogen.sh" "nasm.sh dry-run uses release tarball path"

run_dry_test "cosmocc.sh" bash "$dry_repo/scripts/cosmocc.sh" -dry
assert_contains "$LAST_DRY_OUT" "cosmocc-" "cosmocc.sh resolves release archive in dry-run"

run_dry_test "rav1e.sh CLI" bash "$dry_repo/scripts/rav1e.sh" -dry
assert_contains "$LAST_DRY_OUT" "cargo build --release" "rav1e.sh runs cargo build in dry-run"

run_dry_test "rav1e.sh -cinstall" bash "$dry_repo/scripts/rav1e.sh" -dry -cinstall --prefix="$dry_repo/stage"
assert_contains "$LAST_DRY_OUT" "cargo cinstall --release --prefix=$dry_repo/stage" "rav1e.sh -cinstall uses prefix without sudo"
assert_not_contains "$LAST_DRY_OUT" "sudo" "rav1e.sh never uses sudo for writable prefix"

run_dry_test "aria2.sh" bash "$dry_repo/scripts/aria2.sh" -dry
assert_contains "$LAST_DRY_OUT" "autoreconf -fi" "aria2.sh runs autoreconf"
assert_contains "$LAST_DRY_OUT" "--with-openssl" "aria2.sh enables OpenSSL"
assert_not_contains "$LAST_DRY_OUT" "sudo" "aria2.sh needs no sudo for default prefix"

run_dry_test "hashcat.sh" bash "$dry_repo/scripts/hashcat.sh" -dry
assert_contains "$LAST_DRY_OUT" "PREFIX=$dry_repo/hashcat" "hashcat.sh passes PREFIX to make and install"
assert_not_contains "$LAST_DRY_OUT" "sudo" "hashcat.sh needs no sudo for default prefix"

run_dry_test "john.sh" bash "$dry_repo/scripts/john.sh" -dry
assert_contains "$LAST_DRY_OUT" "./configure" "john.sh runs configure"
assert_not_contains "$LAST_DRY_OUT" "sudo" "john.sh needs no sudo"

run_dry_test "ffmpeg.sh -source-only full codecs" bash "$dry_repo/scripts/ffmpeg.sh" -dry -source-only \
    --enable-libx264 --enable-libx265 --enable-libvpx --enable-libfdk-aac --enable-libopus \
    --enable-libsvtav1 --enable-libdav1d --enable-libvmaf --enable-librav1e --enable-fontconfig \
    --enable-libbluray --enable-libsrt --enable-libjxl
assert_contains "$LAST_DRY_OUT" "lame-4.0" "ffmpeg.sh uses LAME 4.0"
assert_contains "$LAST_DRY_OUT" "libbluray" "ffmpeg.sh builds libbluray via Meson"
assert_contains "$LAST_DRY_OUT" "-DUSE_ENCLIB=gnutls" "ffmpeg.sh builds SRT with GnuTLS"
assert_not_contains "$LAST_DRY_OUT" "yasm" "ffmpeg.sh no longer builds obsolete yasm"
assert_not_contains "$LAST_DRY_OUT" "sudo" "ffmpeg.sh builds into user-owned dirs without sudo"

run_dry_test "install.sh --help" bash "$dry_repo/scripts/install.sh" --help
assert_contains "$LAST_DRY_OUT" "Usage:" "install.sh --help prints usage"

run_dry_test "install.sh -dry cosmocc nasm" bash "$dry_repo/scripts/install.sh" -dry cosmocc nasm
assert_contains "$LAST_DRY_OUT" "Installing cosmocc..." "install.sh dispatches selected tools"
assert_contains "$LAST_DRY_OUT" "Installing nasm..." "install.sh dispatches nasm"
assert_not_contains "$LAST_DRY_OUT" "Installing ffmpeg..." "install.sh skips unselected tools"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
