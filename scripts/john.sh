#!/usr/bin/env bash
# Build John the Ripper (jumbo) from source into <repo>/john/run.
# Available options: -dry/--dry-run, -quiet/--quiet, --prefix=DIR, [configure opts]

install_john() {
    local SDIR ROOTDIR SRCDIR BINDIR PREFIX ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    SRCDIR="$ROOTDIR/john"
    BINDIR="$SRCDIR/run"
    PREFIX="$SRCDIR/run"
    ENV_PATH="$ROOTDIR/env/john_env.sh"

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt PREFIX --prefix ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    PREFIX="$(resolve_path "$PREFIX")"

    if has_arg --without-openssl ${opts[@]+"${opts[@]}"}; then
        pkg_install git build-tools
    else
        pkg_install git build-tools pkg-config openssl-dev zlib-dev gmp-dev bz2-dev pcap-dev
    fi

    git_sync "https://github.com/openwall/john.git" "$SRCDIR"

    (
        run cd "$SRCDIR/src"

        if [[ "$(detect_os)" == "macos" ]]; then
            brew_use_prefix openssl@3
            brew_use_prefix gmp
        fi

        local arch_flag
        arch_flag="$(native_arch_flag)"
        local build_cflags="-O3${arch_flag:+ $arch_flag}${CFLAGS:+ $CFLAGS}"

        info "Building John the Ripper..."
        run ./configure --prefix="$PREFIX" CFLAGS="$build_cflags" ${opts[@]+"${opts[@]}"}
        run make -s clean
        run make -j"$(cpu_count)"
        optional_run make strip
    )

    write_tool_env "$ENV_PATH" "$BINDIR"
    prepend_path "$BINDIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_john "$@"
