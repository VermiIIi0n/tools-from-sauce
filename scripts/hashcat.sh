#!/usr/bin/env bash
# Build and install hashcat from source.
# Available options: -dry/--dry-run, -quiet/--quiet, --prefix=DIR, [make opts]

install_hashcat() {
    local SDIR ROOTDIR SRCDIR PREFIX BINDIR ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    SRCDIR="$ROOTDIR/hashcat_src"
    PREFIX="$ROOTDIR/hashcat"
    ENV_PATH="$ROOTDIR/env/hashcat_env.sh"

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt PREFIX --prefix ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    PREFIX="$(resolve_path "$PREFIX")"
    BINDIR="$PREFIX/bin"

    pkg_install git build-tools
    git_sync "https://github.com/hashcat/hashcat.git" "$SRCDIR"

    (
        run cd "$SRCDIR"
        info "Building hashcat (prefix: $PREFIX)..."
        # Clean previous build objects so embedded rpath matches the current PREFIX
        optional_run make clean
        run make -j"$(cpu_count)" PREFIX="$PREFIX" ${opts[@]+"${opts[@]}"}
        run_for_path "$PREFIX" make PREFIX="$PREFIX" ${opts[@]+"${opts[@]}"} install
    )

    write_tool_env "$ENV_PATH" "$BINDIR"
    prepend_path "$BINDIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_hashcat "$@"
