#!/usr/bin/env bash
# Build and install rav1e (CLI binary or C-ABI library via -cinstall).
# Available options: -dry/--dry-run, -quiet/--quiet, -cinstall, --prefix=DIR, --target-dir=DIR, [cargo opts]

_ensure_rust_toolchain() {
    local cargo_bin="${CARGO_HOME:-$HOME/.cargo}/bin"
    prepend_path "$cargo_bin"

    if ! command -v cargo >/dev/null 2>&1; then
        info "Installing Rust toolchain via rustup..."
        if [[ "$DRY" == true ]]; then
            info "[dry-run] Would install rustup and stable toolchain"
            return 0
        fi
        local installer
        installer="$(mktemp "${TMPDIR:-/tmp}/rustup-init.XXXXXX")"
        download_file "https://sh.rustup.rs" "$installer"
        run sh "$installer" -y --default-toolchain stable --profile minimal --no-modify-path
        rm -f "$installer"
        prepend_path "$cargo_bin"
    fi

    # rav1e 0.8+ requires Rust >= 1.85.0
    if [[ "$DRY" != true ]] && command -v rustc >/dev/null 2>&1 && command -v rustup >/dev/null 2>&1; then
        local cur_ver min_ver="1.85.0"
        cur_ver="$(rustc --version | awk '{print $2}' | cut -d'-' -f1)"
        if [[ "$(printf '%s\n%s\n' "$min_ver" "$cur_ver" | sort -V | head -n 1)" != "$min_ver" ]]; then
            info "Updating Rust toolchain ($cur_ver < $min_ver)..."
            run rustup update stable
        fi
    fi
}

_ensure_cargo_c() {
    local cargo_bin="${CARGO_HOME:-$HOME/.cargo}/bin"
    prepend_path "$cargo_bin"
    if command -v cargo-cinstall >/dev/null 2>&1; then
        return 0
    fi

    info "Installing cargo-c..."
    local os arch
    os="$(detect_os)"
    arch="$(detect_arch)"

    if [[ "$os" == "macos" ]] && command -v brew >/dev/null 2>&1; then
        pkg_install cargo-c
        return 0
    fi

    if [[ "$os" == "linux" ]] && [[ "$arch" == "x86_64" || "$arch" == "arm64" ]]; then
        local musl_arch="$arch"
        [[ "$arch" == "arm64" ]] && musl_arch="aarch64"
        local url="https://github.com/lu-zero/cargo-c/releases/latest/download/cargo-c-${musl_arch}-unknown-linux-musl.tar.gz"
        local workdir archive
        workdir="$(mktemp -d "${TMPDIR:-/tmp}/cargo-c.XXXXXX")"
        archive="$workdir/cargo-c.tar.gz"

        if optional_run curl -fsSL --retry 3 --retry-delay 2 -o "$archive" "$url"; then
            run mkdir -p "$cargo_bin"
            run tar -xzf "$archive" -C "$cargo_bin"
            rm -rf "$workdir"
            prepend_path "$cargo_bin"
            if [[ "$DRY" == true ]] || command -v cargo-cinstall >/dev/null 2>&1; then
                return 0
            fi
        fi
        rm -rf "$workdir"
    fi

    # Fallback: compile cargo-c from crates.io
    pkg_install openssl-dev pkg-config
    run cargo install --locked cargo-c
}

install_rav1e() {
    local SDIR ROOTDIR SRCDIR PREFIX TGTDIR BINDIR ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    SRCDIR="$ROOTDIR/rav1e"
    PREFIX="/usr/local"
    TGTDIR="$SRCDIR/target"
    ENV_PATH="$ROOTDIR/env/rav1e_env.sh"

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})

    local cinstall=false
    if has_arg -cinstall ${opts[@]+"${opts[@]}"} || has_arg --cinstall ${opts[@]+"${opts[@]}"}; then
        cinstall=true
        strip_flag -cinstall ${opts[@]+"${opts[@]}"}; opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
        strip_flag --cinstall ${opts[@]+"${opts[@]}"}; opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    fi

    extract_opt PREFIX --prefix ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt TGTDIR --target-dir ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})

    PREFIX="$(resolve_path "$PREFIX")"
    TGTDIR="$(resolve_path "$TGTDIR")"
    BINDIR="$TGTDIR/release"

    pkg_install git curl build-tools pkg-config
    _ensure_rust_toolchain

    # rav1e uses NASM assembly on x86/x86_64 only
    if is_x86 && ! command -v nasm >/dev/null 2>&1; then
        local nasm_args=()
        [[ "$DRY" == true ]] && nasm_args+=(-dry)
        [[ "$QUIET" == true ]] && nasm_args+=(-quiet)
        run bash "$SDIR/nasm.sh" ${nasm_args[@]+"${nasm_args[@]}"}
        if [[ -f "$ROOTDIR/env/nasm_env.sh" ]]; then
            # shellcheck disable=SC1090
            source "$ROOTDIR/env/nasm_env.sh"
        fi
    fi

    git_sync "https://github.com/xiph/rav1e.git" "$SRCDIR"

    local rustflags="${RUSTFLAGS:-}"
    if [[ " $rustflags " != *"target-cpu="* ]]; then
        rustflags="${rustflags:+$rustflags }-C target-cpu=$(native_rust_target_cpu)"
    fi

    if [[ "$cinstall" == true ]]; then
        _ensure_cargo_c
        info "Building and installing rav1e C library to $PREFIX..."
        (
            export RUSTFLAGS="$rustflags"
            run cd "$SRCDIR"
            if is_writable_target "$PREFIX"; then
                run cargo cinstall --release --prefix="$PREFIX" --libdir="$PREFIX/lib" \
                    --target-dir="$TGTDIR" ${opts[@]+"${opts[@]}"}
            else
                # Never run cargo as root; stage to a temp directory, then install
                local stage
                stage="$(mktemp -d "${TMPDIR:-/tmp}/rav1e-stage.XXXXXX")"
                run cargo cinstall --release --prefix="$PREFIX" --libdir="$PREFIX/lib" \
                    --destdir="$stage" --target-dir="$TGTDIR" ${opts[@]+"${opts[@]}"}
                run_as_root cp -a "$stage/." /
                rm -rf "$stage"
            fi
        )
        info "Installed rav1e C library to $PREFIX"
    else
        info "Building rav1e CLI..."
        (
            export RUSTFLAGS="$rustflags"
            run cd "$SRCDIR"
            run cargo build --release --target-dir="$TGTDIR" ${opts[@]+"${opts[@]}"}
        )
        write_tool_env "$ENV_PATH" "$BINDIR"
        prepend_path "$BINDIR"
    fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_rav1e "$@"
