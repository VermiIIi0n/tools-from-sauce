#!/usr/bin/env bash
# Build and install aria2 (aria2-unlimited fork) from source.
# Available options: -dry/--dry-run, -quiet/--quiet, --prefix=DIR, [configure opts]

install_aria2() {
    local SDIR ROOTDIR SRCDIR PREFIX BINDIR ENV_PATH
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    SRCDIR="$ROOTDIR/aria2_src"
    PREFIX="$ROOTDIR/aria2"
    ENV_PATH="$ROOTDIR/env/aria2_env.sh"

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    extract_opt PREFIX --prefix ${opts[@]+"${opts[@]}"} || true
    opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    PREFIX="$(resolve_path "$PREFIX")"
    BINDIR="$PREFIX/bin"

    pkg_install \
        git \
        build-tools \
        pkg-config \
        autoconf \
        automake \
        autotools \
        autopoint \
        libtool \
        zlib-dev \
        openssl-dev \
        libxml2-dev \
        cppunit-dev \
        cares-dev \
        sqlite3-dev \
        libssh2-dev

    git_sync "https://github.com/VermiIIi0n/aria2-unlimited.git" "$SRCDIR"

    (
        run cd "$SRCDIR"

        local extra_cfg=()
        if [[ "$(detect_os)" == "macos" ]]; then
            # Homebrew gettext provides autopoint; openssl@3 avoids OpenSSL 4 breakage in aria2 1.37
            brew_use_prefix gettext true
            brew_use_prefix openssl@3
            brew_use_prefix sqlite
            brew_use_prefix libxml2
            brew_use_prefix libssh2
            brew_use_prefix c-ares
            brew_use_prefix cppunit
            export LIBS="-framework Security${LIBS:+ $LIBS}"
            extra_cfg+=(
                --without-appletls
                --without-gnutls
                --with-openssl
                --with-libssh2
            )
        else
            extra_cfg+=(
                --with-openssl
                --with-libssh2
            )
        fi

        info "Building aria2..."
        run autoreconf -fi
        run ./configure --prefix="$PREFIX" --disable-silent-rules \
            ${extra_cfg[@]+"${extra_cfg[@]}"} ${opts[@]+"${opts[@]}"}
        run make -j"$(cpu_count)"
        run_for_path "$PREFIX" make install
    )

    write_tool_env "$ENV_PATH" "$BINDIR"
    prepend_path "$BINDIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_aria2 "$@"
