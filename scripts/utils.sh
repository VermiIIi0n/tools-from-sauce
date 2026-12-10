#!/usr/bin/env bash
# Shared utilities for tools-from-sauce build scripts.
# Compatible with GNU Bash 3.2+ (stock macOS) and Bash 5.x (Ubuntu/Debian).

[[ -n "${_TFS_UTILS_LOADED:-}" ]] && return 0
_TFS_UTILS_LOADED=1

: "${DRY:=false}"
: "${QUIET:=false}"
_TFS_APT_UPDATED=false

# ---------------------------------------------------------------------------
# Logging & error handling
# ---------------------------------------------------------------------------

info() {
    printf '[info] %s\n' "$*"
}

warn() {
    printf '[warn] %s\n' "$*" >&2
}

error() {
    local reason="$1"
    local ret_code="${2:-1}"
    printf 'Error: %s\n' "$reason" >&2
    exit "$ret_code"
}

# ---------------------------------------------------------------------------
# Platform & path helpers
# ---------------------------------------------------------------------------

detect_os() {
    case "$(uname -s)" in
    Darwin) printf 'macos\n' ;;
    Linux) printf 'linux\n' ;;
    *) uname -s | tr '[:upper:]' '[:lower:]' ;;
    esac
}

detect_arch() {
    case "$(uname -m)" in
    x86_64 | amd64) printf 'x86_64\n' ;;
    arm64 | aarch64) printf 'arm64\n' ;;
    *) uname -m ;;
    esac
}

is_x86() {
    case "$(uname -m)" in
    x86_64 | amd64 | i?86) return 0 ;;
    *) return 1 ;;
    esac
}

cpu_count() {
    local count=""
    if command -v nproc >/dev/null 2>&1; then
        count="$(nproc 2>/dev/null || true)"
    elif command -v sysctl >/dev/null 2>&1; then
        count="$(sysctl -n hw.ncpu 2>/dev/null || true)"
    elif command -v getconf >/dev/null 2>&1; then
        count="$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
    fi
    if [[ "$count" =~ ^[0-9]+$ ]] && (( count > 0 )); then
        printf '%s\n' "$count"
    else
        printf '4\n'
    fi
}

native_arch_flag() {
    if [[ -n "${TFS_ARCH_FLAG+x}" ]]; then
        printf '%s\n' "$TFS_ARCH_FLAG"
        return 0
    fi
    case "$(detect_arch)" in
    arm64)
        # Inside macOS Apple Virtualization VMs (e.g. CI runners), -mcpu=native
        # can enable host ARMv8.6+ instructions (I8MM/BF16/FPAC) trapped by the VM.
        if [[ "$(detect_os)" == "macos" ]] \
            && [[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null || echo 0)" == "1" ]]; then
            printf '%s\n' '-mcpu=apple-m1'
        else
            printf '%s\n' '-mcpu=native'
        fi
        ;;
    *) printf '%s\n' '-march=native' ;;
    esac
}

native_rust_target_cpu() {
    if [[ "$(detect_os)" == "macos" && "$(detect_arch)" == "arm64" ]] \
        && [[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null || echo 0)" == "1" ]]; then
        printf '%s\n' 'apple-m1'
    else
        printf '%s\n' 'native'
    fi
}

# Resolve the canonical directory containing a script, following symlinks.
script_dir() {
    local src="${1:-${BASH_SOURCE[1]}}"
    while [[ -L "$src" ]]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" && pwd)"
        src="$(readlink "$src")"
        [[ "$src" != /* ]] && src="$dir/$src"
    done
    (cd -P "$(dirname "$src")" && pwd)
}

# Portable canonical path resolution that also works for non-existent paths.
resolve_path() {
    local target="$1"
    if [[ -d "$target" ]]; then
        (cd -P "$target" && pwd)
        return
    fi
    local parent base
    parent="$(dirname "$target")"
    base="$(basename "$target")"
    if [[ "$parent" == "$target" ]]; then
        printf '%s\n' "$target"
    else
        local resolved_parent
        resolved_parent="$(resolve_path "$parent")"
        if [[ "$resolved_parent" == "/" ]]; then
            printf '/%s\n' "$base"
        else
            printf '%s/%s\n' "$resolved_parent" "$base"
        fi
    fi
}

# ---------------------------------------------------------------------------
# Command execution helpers
# ---------------------------------------------------------------------------

_format_cmd() {
    local out="" arg
    for arg in "$@"; do
        out+="$(printf '%q ' "$arg")"
    done
    printf '%s' "${out% }"
}

optional_run() {
    local command="$1"
    shift

    if [[ "$DRY" == true ]]; then
        printf '[dry-run] %s\n' "$(_format_cmd "$command" "$@")"
        return 0
    fi

    printf '+ %s\n' "$(_format_cmd "$command" "$@")"

    if [[ "$QUIET" == true ]]; then
        local log_file
        log_file="$(mktemp "${TMPDIR:-/tmp}/tfs-cmd.XXXXXX")"
        local ret_code=0
        "$command" "$@" </dev/null >"$log_file" 2>&1 || ret_code=$?
        if [[ $ret_code -ne 0 ]]; then
            warn "Command failed (exit $ret_code). Last 50 lines of output:"
            tail -n 50 "$log_file" >&2 || true
        fi
        rm -f "$log_file"
        return "$ret_code"
    else
        "$command" "$@" </dev/null
    fi
}

run() {
    local ret_code=0
    optional_run "$@" || ret_code=$?
    if [[ $ret_code -ne 0 ]]; then
        error "Failed to run command: $(_format_cmd "$@")" "$ret_code"
    fi
}

is_writable_target() {
    local path="$1"
    while [[ ! -e "$path" ]]; do
        local parent
        parent="$(dirname "$path")"
        [[ "$parent" == "$path" ]] && break
        path="$parent"
    done
    [[ -w "$path" ]]
}

run_as_root() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        run "$@"
    elif command -v sudo >/dev/null 2>&1; then
        run sudo -E "$@"
    else
        error "Root privileges required (sudo not found) to run: $(_format_cmd "$@")"
    fi
}

# Run a command directly if the target path is writable or we are root;
# escalate with sudo only when writing to a non-writable system path.
run_for_path() {
    local target_path="$1"
    shift
    if [[ "${EUID:-$(id -u)}" -eq 0 ]] || is_writable_target "$target_path"; then
        run "$@"
    else
        run_as_root "$@"
    fi
}

# ---------------------------------------------------------------------------
# Argument & flag parsing (Bash 3.2 safe, preserves spaces)
# ---------------------------------------------------------------------------

REMAINING_ARGS=()

parse_common_flags() {
    REMAINING_ARGS=()
    local arg
    for arg in "$@"; do
        case "$arg" in
        -dry | --dry-run)
            export DRY=true
            ;;
        -quiet | --quiet)
            export QUIET=true
            ;;
        *)
            REMAINING_ARGS+=("$arg")
            ;;
        esac
    done
}

# Backward-compatible helpers
update_flags_from_arg() {
    local arg found=0
    for arg in "$@"; do
        case "$arg" in
        -dry | --dry-run)
            export DRY=true
            found=1
            ;;
        -quiet | --quiet)
            export QUIET=true
            found=1
            ;;
        esac
    done
    return "$found"
}

remove_flags_from_arg() {
    parse_common_flags "$@"
    if (( ${#REMAINING_ARGS[@]} > 0 )); then
        printf '%s\n' "${REMAINING_ARGS[*]}"
    fi
}

has_arg() {
    local needle="$1"
    shift
    local arg
    for arg in "$@"; do
        if [[ "$arg" == "$needle" ]]; then
            return 0
        fi
    done
    return 1
}

strip_flag() {
    local needle="$1"
    shift
    REMAINING_ARGS=()
    local arg
    for arg in "$@"; do
        if [[ "$arg" != "$needle" ]]; then
            REMAINING_ARGS+=("$arg")
        fi
    done
}

# Extract --flag=value or --flag value into var_name (last occurrence wins),
# and populate REMAINING_ARGS with all occurrences of --flag removed.
extract_opt() {
    local var_name="$1"
    local arg_flag="$2"
    shift 2
    local args=("$@")
    local count="${#args[@]}"
    local found=1
    local value=""
    REMAINING_ARGS=()

    local i=0
    while (( i < count )); do
        local arg="${args[i]}"
        if [[ "$arg" == "$arg_flag="* ]]; then
            value="${arg#*=}"
            found=0
            i=$((i + 1))
        elif [[ "$arg" == "$arg_flag" ]] && (( i + 1 < count )) && [[ "${args[i + 1]}" != -* ]]; then
            value="${args[i + 1]}"
            found=0
            i=$((i + 2))
        else
            REMAINING_ARGS+=("$arg")
            i=$((i + 1))
        fi
    done

    if [[ $found -eq 0 ]]; then
        printf -v "$var_name" '%s' "$value"
    fi
    return "$found"
}

update_var_from_arg() {
    local var_name="$1"
    local arg_flag="$2"
    shift 2
    local args=("$@")
    local count="${#args[@]}"
    local i
    for ((i = count - 1; i >= 0; i--)); do
        local arg="${args[i]}"
        if [[ "$arg" == "$arg_flag="* ]]; then
            printf -v "$var_name" '%s' "${arg#*=}"
            return 0
        elif [[ "$arg" == "$arg_flag" ]] && (( i + 1 < count )) && [[ "${args[i + 1]}" != -* ]]; then
            printf -v "$var_name" '%s' "${args[i + 1]}"
            return 0
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# Cross-platform package management (apt / brew / dnf / yum)
# ---------------------------------------------------------------------------

detect_pkg_manager() {
    case "$(detect_os)" in
    macos)
        if command -v brew >/dev/null 2>&1; then
            printf 'brew\n'
        else
            printf 'unknown\n'
        fi
        ;;
    linux)
        if command -v apt-get >/dev/null 2>&1; then
            printf 'apt\n'
        elif command -v dnf >/dev/null 2>&1; then
            printf 'dnf\n'
        elif command -v yum >/dev/null 2>&1; then
            printf 'yum\n'
        else
            printf 'unknown\n'
        fi
        ;;
    *)
        printf 'unknown\n'
        ;;
    esac
}

# Map canonical dependency names to OS-specific package names.
# Outputs empty string when the dependency is provided by the OS/SDK.
map_package() {
    local pm="$1"
    local key="$2"

    case "$pm" in
    apt)
        case "$key" in
        build-tools)      printf 'build-essential\n' ;;
        curl)             printf 'curl ca-certificates\n' ;;
        autotools)        printf 'autotools-dev\n' ;;
        autopoint)        printf 'autopoint\n' ;;
        ninja)            printf 'ninja-build\n' ;;
        pkg-config)       printf 'pkg-config\n' ;;
        xz)               printf 'xz-utils\n' ;;
        zlib-dev)         printf 'zlib1g-dev\n' ;;
        openssl-dev)      printf 'libssl-dev\n' ;;
        gnutls-dev)       printf 'libgnutls28-dev\n' ;;
        libass-dev)       printf 'libass-dev\n' ;;
        freetype-dev)     printf 'libfreetype6-dev\n' ;;
        fontconfig-dev)   printf 'libfontconfig1-dev\n' ;;
        vorbis-dev)       printf 'libvorbis-dev\n' ;;
        unistring-dev)    printf 'libunistring-dev\n' ;;
        numa-dev)         printf 'libnuma-dev\n' ;;
        libxml2-dev)      printf 'libxml2-dev\n' ;;
        cppunit-dev)      printf 'libcppunit-dev\n' ;;
        cares-dev)        printf 'libc-ares-dev\n' ;;
        sqlite3-dev)      printf 'libsqlite3-dev\n' ;;
        libssh2-dev)      printf 'libssh2-1-dev\n' ;;
        gmp-dev)          printf 'libgmp-dev\n' ;;
        bz2-dev)          printf 'libbz2-dev\n' ;;
        pcap-dev)         printf 'libpcap-dev\n' ;;
        mp3lame-dev)      printf 'libmp3lame-dev\n' ;;
        x264-dev)         printf 'libx264-dev\n' ;;
        x265-dev)         printf 'libx265-dev\n' ;;
        vpx-dev)          printf 'libvpx-dev\n' ;;
        fdk-aac-dev)      printf 'libfdk-aac-dev\n' ;;
        opus-dev)         printf 'libopus-dev\n' ;;
        aom-dev)          printf 'libaom-dev\n' ;;
        svtav1-dev)       printf 'libsvtav1enc-dev\n' ;;
        dav1d-dev)        printf 'libdav1d-dev\n' ;;
        vmaf-dev)         printf 'libvmaf-dev\n' ;;
        bluray-dev)       printf 'libbluray-dev\n' ;;
        srt-dev)          printf 'libsrt-gnutls-dev\n' ;;
        placebo-dev)      printf 'libplacebo-dev\n' ;;
        jxl-dev)          printf 'libjxl-dev\n' ;;
        brotli-dev)       printf 'libbrotli-dev\n' ;;
        gif-dev)          printf 'libgif-dev\n' ;;
        jpeg-dev)         printf 'libjpeg-dev\n' ;;
        png-dev)          printf 'libpng-dev\n' ;;
        webp-dev)         printf 'libwebp-dev\n' ;;
        zstd-dev)         printf 'libzstd-dev\n' ;;
        openexr-dev)      printf 'libopenexr-dev\n' ;;
        *)                printf '%s\n' "$key" ;;
        esac
        ;;
    brew)
        case "$key" in
        build-tools | build-essential) printf '' ;;
        autotools | autotools-dev)     printf '' ;;
        bzip2 | bz2-dev | libbz2-dev)  printf '' ;;
        zlib-dev | zlib1g-dev)         printf '' ;;
        numa-dev | libnuma-dev)        printf '' ;;
        pcap-dev | libpcap-dev)        printf '' ;;
        autopoint)                     printf 'gettext\n' ;;
        ninja | ninja-build)           printf 'ninja\n' ;;
        pkg-config)                    printf 'pkgconf\n' ;;
        xz | xz-utils)                 printf 'xz\n' ;;
        openssl-dev | libssl-dev)      printf 'openssl@3\n' ;;
        gnutls-dev | libgnutls28-dev)  printf 'gnutls\n' ;;
        libass-dev)                    printf 'libass\n' ;;
        freetype-dev | libfreetype6-dev) printf 'freetype\n' ;;
        fontconfig-dev | libfontconfig1-dev) printf 'fontconfig\n' ;;
        vorbis-dev | libvorbis-dev)    printf 'libvorbis\n' ;;
        unistring-dev | libunistring-dev) printf 'libunistring\n' ;;
        libxml2-dev)                   printf 'libxml2\n' ;;
        cppunit-dev | libcppunit-dev)  printf 'cppunit\n' ;;
        cares-dev | libc-ares-dev)     printf 'c-ares\n' ;;
        sqlite3-dev | libsqlite3-dev)  printf 'sqlite\n' ;;
        libssh2-dev | libssh2-1-dev)   printf 'libssh2\n' ;;
        gmp-dev | libgmp-dev)          printf 'gmp\n' ;;
        mp3lame-dev | libmp3lame-dev)  printf 'lame\n' ;;
        x264-dev | libx264-dev)        printf 'x264\n' ;;
        x265-dev | libx265-dev)        printf 'x265\n' ;;
        vpx-dev | libvpx-dev)          printf 'libvpx\n' ;;
        fdk-aac-dev | libfdk-aac-dev)  printf 'fdk-aac\n' ;;
        opus-dev | libopus-dev)        printf 'opus\n' ;;
        aom-dev | libaom-dev)          printf 'aom\n' ;;
        svtav1-dev | libsvtav1enc-dev | libsvtav1-dev) printf 'svt-av1\n' ;;
        dav1d-dev | libdav1d-dev)      printf 'dav1d\n' ;;
        vmaf-dev | libvmaf-dev)        printf 'libvmaf\n' ;;
        bluray-dev | libbluray-dev)    printf 'libbluray\n' ;;
        srt-dev | libsrt-gnutls-dev | libsrt-dev) printf 'srt\n' ;;
        placebo-dev | libplacebo-dev)  printf 'libplacebo\n' ;;
        jxl-dev | libjxl-dev)          printf 'jpeg-xl\n' ;;
        brotli-dev | libbrotli-dev)    printf 'brotli\n' ;;
        gif-dev | libgif-dev)          printf 'giflib\n' ;;
        jpeg-dev | libjpeg-dev)        printf 'jpeg-turbo\n' ;;
        png-dev | libpng-dev)          printf 'libpng\n' ;;
        webp-dev | libwebp-dev)        printf 'webp\n' ;;
        zstd-dev | libzstd-dev)        printf 'zstd\n' ;;
        openexr-dev | libopenexr-dev)  printf 'openexr\n' ;;
        *)                             printf '%s\n' "$key" ;;
        esac
        ;;
    dnf | yum)
        case "$key" in
        build-tools | build-essential) printf 'gcc gcc-c++ make\n' ;;
        autotools | autotools-dev)     printf '' ;;
        autopoint)                     printf 'gettext-devel\n' ;;
        ninja | ninja-build)           printf 'ninja-build\n' ;;
        pkg-config)                    printf 'pkgconf-pkg-config\n' ;;
        xz | xz-utils)                 printf 'xz\n' ;;
        zlib-dev | zlib1g-dev)         printf 'zlib-devel\n' ;;
        openssl-dev | libssl-dev)      printf 'openssl-devel\n' ;;
        gnutls-dev | libgnutls28-dev)  printf 'gnutls-devel\n' ;;
        libass-dev)                    printf 'libass-devel\n' ;;
        freetype-dev | libfreetype6-dev) printf 'freetype-devel\n' ;;
        fontconfig-dev | libfontconfig1-dev) printf 'fontconfig-devel\n' ;;
        vorbis-dev | libvorbis-dev)    printf 'libvorbis-devel\n' ;;
        unistring-dev | libunistring-dev) printf 'libunistring-devel\n' ;;
        numa-dev | libnuma-dev)        printf 'numactl-devel\n' ;;
        libxml2-dev)                   printf 'libxml2-devel\n' ;;
        cppunit-dev | libcppunit-dev)  printf 'cppunit-devel\n' ;;
        cares-dev | libc-ares-dev)     printf 'c-ares-devel\n' ;;
        sqlite3-dev | libsqlite3-dev)  printf 'sqlite-devel\n' ;;
        libssh2-dev | libssh2-1-dev)   printf 'libssh2-devel\n' ;;
        gmp-dev | libgmp-dev)          printf 'gmp-devel\n' ;;
        bz2-dev | libbz2-dev)          printf 'bzip2-devel\n' ;;
        pcap-dev | libpcap-dev)        printf 'libpcap-devel\n' ;;
        mp3lame-dev | libmp3lame-dev)  printf 'lame-devel\n' ;;
        x264-dev | libx264-dev)        printf 'x264-devel\n' ;;
        x265-dev | libx265-dev)        printf 'x265-devel\n' ;;
        vpx-dev | libvpx-dev)          printf 'libvpx-devel\n' ;;
        fdk-aac-dev | libfdk-aac-dev)  printf 'fdk-aac-devel\n' ;;
        opus-dev | libopus-dev)        printf 'opus-devel\n' ;;
        aom-dev | libaom-dev)          printf 'libaom-devel\n' ;;
        svtav1-dev | libsvtav1enc-dev | libsvtav1-dev) printf 'svt-av1-devel\n' ;;
        dav1d-dev | libdav1d-dev)      printf 'libdav1d-devel\n' ;;
        vmaf-dev | libvmaf-dev)        printf 'libvmaf-devel\n' ;;
        bluray-dev | libbluray-dev)    printf 'libbluray-devel\n' ;;
        srt-dev | libsrt-gnutls-dev | libsrt-dev) printf 'srt-devel\n' ;;
        placebo-dev | libplacebo-dev)  printf 'libplacebo-devel\n' ;;
        jxl-dev | libjxl-dev)          printf 'libjxl-devel\n' ;;
        brotli-dev | libbrotli-dev)    printf 'brotli-devel\n' ;;
        gif-dev | libgif-dev)          printf 'giflib-devel\n' ;;
        jpeg-dev | libjpeg-dev)        printf 'libjpeg-turbo-devel\n' ;;
        png-dev | libpng-dev)          printf 'libpng-devel\n' ;;
        webp-dev | libwebp-dev)        printf 'libwebp-devel\n' ;;
        zstd-dev | libzstd-dev)        printf 'libzstd-devel\n' ;;
        openexr-dev | libopenexr-dev)  printf 'openexr-devel\n' ;;
        *)                             printf '%s\n' "$key" ;;
        esac
        ;;
    *)
        printf '%s\n' "$key"
        ;;
    esac
}

# Check if a pure CLI tool package is already satisfied on PATH
_cli_pkg_satisfied() {
    case "$1" in
    build-essential | build-tools)
        command -v gcc >/dev/null 2>&1 && command -v g++ >/dev/null 2>&1 && command -v make >/dev/null 2>&1
        ;;
    git | curl | unzip | cmake | meson | nasm | yasm | autoconf | automake | bzip2 | texinfo | autopoint)
        command -v "$1" >/dev/null 2>&1
        ;;
    ninja | ninja-build)
        command -v ninja >/dev/null 2>&1
        ;;
    pkg-config | pkgconf | pkgconf-pkg-config)
        command -v pkg-config >/dev/null 2>&1 || command -v pkgconf >/dev/null 2>&1
        ;;
    xz | xz-utils)
        command -v xz >/dev/null 2>&1
        ;;
    libtool)
        command -v libtoolize >/dev/null 2>&1 || command -v glibtoolize >/dev/null 2>&1
        ;;
    *)
        return 1
        ;;
    esac
}

pkg_is_installed() {
    local pm="$1"
    local pkg="$2"

    if _cli_pkg_satisfied "$pkg"; then
        return 0
    fi

    case "$pm" in
    brew)
        brew list --formula "$pkg" >/dev/null 2>&1
        ;;
    apt)
        local status
        status="$(dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null || true)"
        [[ "$status" == "install ok installed" ]]
        ;;
    dnf)
        dnf list installed "$pkg" >/dev/null 2>&1
        ;;
    yum)
        yum list installed "$pkg" >/dev/null 2>&1
        ;;
    *)
        return 1
        ;;
    esac
}

_collect_missing_pkgs() {
    local pm="$1"
    shift
    MISSING_PKGS=()
    local key mapped word
    for key in "$@"; do
        mapped="$(map_package "$pm" "$key")"
        [[ -z "$mapped" ]] && continue
        for word in $mapped; do
            if ! pkg_is_installed "$pm" "$word"; then
                # Avoid duplicate entries
                local seen=false existing
                for existing in ${MISSING_PKGS[@]+"${MISSING_PKGS[@]}"}; do
                    if [[ "$existing" == "$word" ]]; then
                        seen=true
                        break
                    fi
                done
                if [[ "$seen" == false ]]; then
                    MISSING_PKGS+=("$word")
                fi
            fi
        done
    done
}

pkg_check() {
    local pm
    pm="$(detect_pkg_manager)"
    _collect_missing_pkgs "$pm" "$@"
    printf '%s\n' "${#MISSING_PKGS[@]}"
}

pkg_install() {
    local pm
    pm="$(detect_pkg_manager)"
    _collect_missing_pkgs "$pm" "$@"

    if (( ${#MISSING_PKGS[@]} == 0 )); then
        return 0
    fi

    if [[ "$DRY" == true ]]; then
        info "[dry-run] Would install missing packages ($pm): ${MISSING_PKGS[*]}"
        return 0
    fi

    case "$pm" in
    brew)
        info "Installing packages via Homebrew: ${MISSING_PKGS[*]}"
        HOMEBREW_NO_AUTO_UPDATE=1 run brew install "${MISSING_PKGS[@]}"
        ;;
    apt)
        info "Installing packages via apt-get: ${MISSING_PKGS[*]}"
        if [[ "$_TFS_APT_UPDATED" != true ]]; then
            run_as_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq
            _TFS_APT_UPDATED=true
        fi
        run_as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${MISSING_PKGS[@]}"
        ;;
    dnf)
        info "Installing packages via dnf: ${MISSING_PKGS[*]}"
        run_as_root dnf install -y "${MISSING_PKGS[@]}"
        ;;
    yum)
        info "Installing packages via yum: ${MISSING_PKGS[*]}"
        run_as_root yum install -y "${MISSING_PKGS[@]}"
        ;;
    *)
        error "Unsupported package manager. Please install manually: ${MISSING_PKGS[*]}"
        ;;
    esac
}

pkg_remove() {
    local pm
    pm="$(detect_pkg_manager)"
    case "$pm" in
    brew) run brew uninstall "$@" ;;
    apt)  run_as_root env DEBIAN_FRONTEND=noninteractive apt-get remove -y "$@" ;;
    dnf)  run_as_root dnf remove -y "$@" ;;
    yum)  run_as_root yum remove -y "$@" ;;
    *)    error "Unsupported package manager. Please remove manually: $*" ;;
    esac
}

# On macOS, expose a Homebrew formula's include/lib/pkgconfig (and optional bin) paths.
brew_use_prefix() {
    local formula="$1"
    local add_bin="${2:-false}"
    [[ "$(detect_os)" == "macos" ]] || return 0
    command -v brew >/dev/null 2>&1 || return 0

    local prefix
    prefix="$(brew --prefix "$formula" 2>/dev/null || true)"
    [[ -n "$prefix" && -d "$prefix" ]] || return 0

    if [[ "$add_bin" == true && -d "$prefix/bin" ]]; then
        prepend_path "$prefix/bin"
    fi
    if [[ -d "$prefix/lib/pkgconfig" ]]; then
        export PKG_CONFIG_PATH="$prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    fi
    if [[ -d "$prefix/include" ]]; then
        export CPPFLAGS="-I$prefix/include${CPPFLAGS:+ $CPPFLAGS}"
    fi
    if [[ -d "$prefix/lib" ]]; then
        export LDFLAGS="-L$prefix/lib${LDFLAGS:+ $LDFLAGS}"
    fi
}

# ---------------------------------------------------------------------------
# Git & network helpers
# ---------------------------------------------------------------------------

download_file() {
    local url="$1"
    local dest="$2"
    run curl -fsSL --retry 3 --retry-delay 2 -o "$dest" "$url"
}

# Clone or update a git repository cleanly with shallow depth by default.
# Usage: git_sync <url> <path> [submodules_mode]
#   submodules_mode: "none" (default), "recursive", or space-separated submodule paths
git_sync() {
    local url="$1"
    local path="$2"
    local submodules="${3:-none}"

    if [[ -d "$path/.git" ]]; then
        run git -C "$path" fetch --depth 1 origin HEAD
        run git -C "$path" reset --hard FETCH_HEAD
    else
        if [[ -e "$path" ]]; then
            run rm -rf "$path"
        fi
        run git clone --depth 1 "$url" "$path"
    fi

    if [[ "$submodules" == "recursive" ]]; then
        run git -C "$path" submodule update --init --recursive --depth 1
    elif [[ "$submodules" != "none" && -n "$submodules" ]]; then
        local sub_paths=()
        local sub
        for sub in $submodules; do
            sub_paths+=("$sub")
        done
        if (( ${#sub_paths[@]} > 0 )); then
            run git -C "$path" submodule update --init --depth 1 -- "${sub_paths[@]}"
        fi
    fi
}

git_clone_or_pull() {
    git_sync "$1" "$2" "recursive"
}

# ---------------------------------------------------------------------------
# Environment file helpers
# ---------------------------------------------------------------------------

prepend_path() {
    local dir="$1"
    [[ -n "$dir" ]] || return 0
    case ":$PATH:" in
    *":$dir:"*) ;;
    *) export PATH="$dir:$PATH" ;;
    esac
}

# Safely single-quote a string for POSIX sh
_sh_quote() {
    local val="$1"
    printf "'%s'" "${val//\'/\'\\\'\'}"
}

# Write a clean POSIX-compatible env file that prepends bin_dir to PATH
# (deduplicated) and optionally exports KEY=VALUE pairs.
# Usage: write_tool_env <env_file> <bin_dir> [KEY=VALUE ...]
write_tool_env() {
    local file="$1"
    local bin_dir="$2"
    shift 2

    if [[ "$DRY" == true ]]; then
        info "[dry-run] Would write env file: $file (PATH+=$bin_dir)"
        return 0
    fi

    mkdir -p "$(dirname "$file")"
    local q_dir
    q_dir="$(_sh_quote "$bin_dir")"

    {
        printf '# Generated by tools-from-sauce\n'
        if [[ -n "$bin_dir" ]]; then
            printf 'case ":$PATH:" in\n'
            printf '    *:%s:*) ;;\n' "$q_dir"
            printf '    *) export PATH=%s":$PATH" ;;\n' "$q_dir"
            printf 'esac\n'
        fi
        local kv key val
        for kv in "$@"; do
            key="${kv%%=*}"
            val="${kv#*=}"
            printf 'export %s=%s\n' "$key" "$(_sh_quote "$val")"
        done
    } >"$file"
}

# Backward-compatible write_env / append_env without eval
write_env() {
    local file="$1"
    local key="$2"
    local value="$3"
    if [[ "$DRY" == true ]]; then
        info "[dry-run] Would write $key to $file"
        return 0
    fi
    mkdir -p "$(dirname "$file")"
    printf '%s="%s"\n' "$key" "$value" >"$file"
}

append_env() {
    local file="$1"
    local key="$2"
    local value="$3"
    if [[ "$DRY" == true ]]; then
        info "[dry-run] Would append $key to $file"
        return 0
    fi
    mkdir -p "$(dirname "$file")"
    printf '%s="%s"\n' "$key" "$value" >>"$file"
}

# ---------------------------------------------------------------------------
# Portable ownership helpers (GNU Linux & BSD macOS)
# ---------------------------------------------------------------------------

user_owns() {
    local file="$1"
    if [[ "$(detect_os)" == "macos" ]]; then
        stat -f '%Su' "$file" 2>/dev/null || true
    else
        stat -c '%U' "$file" 2>/dev/null || true
    fi
}

group_own() {
    local file="$1"
    if [[ "$(detect_os)" == "macos" ]]; then
        stat -f '%Sg' "$file" 2>/dev/null || true
    else
        stat -c '%G' "$file" 2>/dev/null || true
    fi
}

who_owns() {
    local file="$1"
    if [[ "$(detect_os)" == "macos" ]]; then
        stat -f '%Su:%Sg' "$file" 2>/dev/null || printf ':\n'
    else
        stat -c '%U:%G' "$file" 2>/dev/null || printf ':\n'
    fi
}

correct_ownership() {
    local path="$1"
    local owner="${2:-$(id -un):$(id -gn)}"
    local old_owner
    old_owner="$(who_owns "$path")"
    if [[ "$owner" != "$old_owner" ]]; then
        run_as_root chown -R "$owner" "$path"
    fi
}
