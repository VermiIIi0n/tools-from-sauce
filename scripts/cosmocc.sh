#!/usr/bin/env bash
# Download and install the latest Cosmopolitan C compiler (cosmocc) release.
# Available options: -dry/--dry-run, -quiet/--quiet, --prefix=DIR

install_cosmocc() {
    local SDIR ROOTDIR INSTALL_DIR ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    INSTALL_DIR="$ROOTDIR/cosmocc"
    ENV_PATH="$ROOTDIR/env/cosmocc_env.sh"

    if [[ -f "$ENV_PATH" ]]; then
        # shellcheck disable=SC1090
        source "$ENV_PATH"
    fi

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt INSTALL_DIR --prefix ${opts[@]+"${opts[@]}"} || true
    INSTALL_DIR="$(resolve_path "$INSTALL_DIR")"

    pkg_install curl unzip

    local url_prefix="https://github.com/jart/cosmopolitan"
    local latest_url="$url_prefix/releases/latest"
    local effective_url version
    effective_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$latest_url" 2>/dev/null || true)"
    version="${effective_url##*/}"

    if [[ -z "$version" || "$version" == "latest" ]]; then
        version="$({ curl -fsSL "https://api.github.com/repos/jart/cosmopolitan/releases/latest" 2>/dev/null \
            | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1; } || true)"
    fi

    if [[ -z "$version" ]]; then
        if [[ "$DRY" == true ]]; then
            warn "Failed to query latest cosmocc version (offline?); using placeholder 4.0.2 for dry-run."
            version="4.0.2"
        else
            error "Failed to determine the latest cosmocc version."
        fi
    fi
    info "cosmocc latest version: $version"

    if [[ "$DRY" != true && "${COSMOCC_VERSION:-}" == "$version" && -x "$INSTALL_DIR/bin/cosmocc" ]]; then
        info "cosmocc $version is already installed in $INSTALL_DIR."
        prepend_path "$INSTALL_DIR/bin"
        return 0
    fi

    local download_url="$url_prefix/releases/download/$version/cosmocc-$version.zip"
    local workdir archive stage_dir
    workdir="$(mktemp -d "${TMPDIR:-/tmp}/cosmocc-build.XXXXXX")"
    archive="$workdir/cosmocc-$version.zip"
    stage_dir="$workdir/stage"

    run mkdir -p "$stage_dir"
    download_file "$download_url" "$archive"
    run unzip -q "$archive" -d "$stage_dir"

    if [[ "$DRY" != true ]]; then
        run_for_path "$INSTALL_DIR" rm -rf "$INSTALL_DIR"
        run_for_path "$INSTALL_DIR" mkdir -p "$(dirname "$INSTALL_DIR")"
        run_for_path "$INSTALL_DIR" mv "$stage_dir" "$INSTALL_DIR"
    else
        info "[dry-run] Would install cosmocc $version into $INSTALL_DIR"
    fi

    rm -rf "$workdir"

    write_tool_env "$ENV_PATH" "$INSTALL_DIR/bin" "COSMOCC_VERSION=$version"
    prepend_path "$INSTALL_DIR/bin"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_cosmocc "$@"
