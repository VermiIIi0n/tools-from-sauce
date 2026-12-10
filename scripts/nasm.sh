#!/usr/bin/env bash
# Build and install NASM from the latest official release tarball.
# Available options: -dry/--dry-run, -quiet/--quiet, --prefix=DIR, --bindir=DIR, [configure opts]

install_nasm() {
    local SDIR ROOTDIR PREFIX BINDIR ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    PREFIX="$ROOTDIR/nasm"
    BINDIR=""
    ENV_PATH="$ROOTDIR/env/nasm_env.sh"

    if [[ -f "$ENV_PATH" ]]; then
        # shellcheck disable=SC1090
        source "$ENV_PATH"
    fi

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt PREFIX --prefix ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt BINDIR --bindir ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})

    PREFIX="$(resolve_path "$PREFIX")"
    if [[ -z "$BINDIR" ]]; then
        BINDIR="$PREFIX"
    else
        BINDIR="$(resolve_path "$BINDIR")"
    fi

    pkg_install build-tools curl

    local page version
    page="$(curl -fsSL https://www.nasm.us/ 2>/dev/null || true)"
    local re='releasebuilds/([0-9]+\.[0-9]+(\.[0-9]+)?)'
    if [[ "$page" =~ $re ]]; then
        version="${BASH_REMATCH[1]}"
    else
        warn "Failed to detect latest NASM version; falling back to 3.02"
        version="3.02"
    fi
    info "NASM latest version: $version"

    if [[ "$DRY" != true && -x "$BINDIR/nasm" && "${NASM_VERSION:-}" == "$version" ]]; then
        info "NASM $version is already installed in $BINDIR."
        prepend_path "$BINDIR"
        return 0
    fi

    info "Installing NASM $version to $BINDIR (prefix: $PREFIX)"
    run_for_path "$PREFIX" mkdir -p "$PREFIX"
    run_for_path "$BINDIR" mkdir -p "$BINDIR"

    local url="https://www.nasm.us/pub/nasm/releasebuilds/$version/nasm-$version.tar.gz"
    local workdir srcdir archive
    workdir="$(mktemp -d "${TMPDIR:-/tmp}/nasm-build.XXXXXX")"
    archive="$workdir/nasm-$version.tar.gz"
    srcdir="$workdir/nasm-$version"

    download_file "$url" "$archive"
    run tar -xzf "$archive" -C "$workdir"

    (
        run cd "$srcdir"
        if [[ "$DRY" != true && ! -x ./configure ]]; then
            pkg_install autoconf
            run ./autogen.sh
        fi
        run ./configure --prefix="$PREFIX" --bindir="$BINDIR" ${opts[@]+"${opts[@]}"}
        run make -j"$(cpu_count)"
        if is_writable_target "$PREFIX" && is_writable_target "$BINDIR"; then
            run make install
        else
            run_as_root make install
        fi
    ) || {
        rm -rf "$workdir"
        return 1
    }

    rm -rf "$workdir"

    write_tool_env "$ENV_PATH" "$BINDIR" "NASM_VERSION=$version"
    prepend_path "$BINDIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_nasm "$@"
