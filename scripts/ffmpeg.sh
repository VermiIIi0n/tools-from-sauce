#!/usr/bin/env bash
# Build and install FFmpeg (and optionally its codec libraries) from source.
# Available options: -dry/--dry-run, -quiet/--quiet, -source-only/--source-only, [ffmpeg configure opts]

_ff_cmake_build() {
    local src_dir="$1"
    local build_dir="$2"
    shift 2

    local generator="Unix Makefiles"
    if command -v ninja >/dev/null 2>&1; then
        generator="Ninja"
    fi

    run rm -rf "$build_dir"
    run mkdir -p "$build_dir"
    run cmake -S "$src_dir" -B "$build_dir" -G "$generator" \
        -DCMAKE_INSTALL_PREFIX="$TMPDIR" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        "$@"
    run cmake --build "$build_dir" -j"$(cpu_count)"
    run cmake --install "$build_dir"
}

_ff_meson_build() {
    local src_dir="$1"
    local build_dir="$2"
    shift 2

    local meson_cmd=(meson setup)
    if [[ -f "$build_dir/build.ninja" ]]; then
        meson_cmd+=(--reconfigure)
    else
        run rm -rf "$build_dir"
        run mkdir -p "$build_dir"
    fi

    run "${meson_cmd[@]}" "$build_dir" "$src_dir" \
        --prefix="$TMPDIR" \
        --libdir=lib \
        --buildtype=release \
        --default-library=static \
        "$@"
    run ninja -C "$build_dir"
    run ninja -C "$build_dir" install
}

_ff_build_lame() {
    local version="4.0"
    local lame_dir="$SRCDIR/lame-$version"
    local archive="$SRCDIR/lame-$version.tar.gz"
    if [[ ! -d "$lame_dir" ]]; then
        download_file "https://downloads.sourceforge.net/project/lame/lame/$version/lame-$version.tar.gz" "$archive"
        run tar -xzf "$archive" -C "$SRCDIR"
        run rm -f "$archive"
    fi
    (
        run cd "$lame_dir"
        local lame_args=(
            --prefix="$TMPDIR"
            --bindir="$BINDIR"
            --disable-shared
            --enable-static
            --disable-decoder
            --disable-frontend
        )
        if is_x86; then
            lame_args+=(--enable-nasm)
        fi
        # LAME still calls undeclared legacy ID3 APIs that fail under GCC 15 / C23
        ac_cv_prog_cc_c23=no CFLAGS="${CFLAGS:-} -Wno-implicit-function-declaration" \
            run ./configure "${lame_args[@]}"
        run make -j"$(cpu_count)"
        run make install
    )
}

_ff_build_x264() {
    git_sync "https://code.videolan.org/videolan/x264.git" "$SRCDIR/x264"
    (
        run cd "$SRCDIR/x264"
        run ./configure --prefix="$TMPDIR" --bindir="$BINDIR" --enable-static --enable-pic --disable-cli
        run make -j"$(cpu_count)"
        run make install
    )
}

_ff_build_x265() {
    git_sync "https://bitbucket.org/multicoreware/x265_git.git" "$SRCDIR/x265"
    # Disable Git tag lookup so shallow clones still generate and install x265.pc
    _ff_cmake_build "$SRCDIR/x265/source" "$TMPDIR/build-x265" \
        -DCMAKE_DISABLE_FIND_PACKAGE_Git=TRUE \
        -DENABLE_SHARED=OFF \
        -DENABLE_CLI=OFF
}

_ff_build_libvpx() {
    git_sync "https://chromium.googlesource.com/webm/libvpx.git" "$SRCDIR/libvpx"
    (
        run cd "$SRCDIR/libvpx"
        local as_opt="auto"
        is_x86 && as_opt="nasm"
        run ./configure \
            --prefix="$TMPDIR" \
            --disable-examples \
            --disable-unit-tests \
            --enable-vp9-highbitdepth \
            --enable-pic \
            --as="$as_opt"
        run make -j"$(cpu_count)"
        run make install
    )
}

_ff_build_fdk_aac() {
    git_sync "https://github.com/mstorsjo/fdk-aac.git" "$SRCDIR/fdk-aac"
    _ff_cmake_build "$SRCDIR/fdk-aac" "$TMPDIR/build-fdk-aac" \
        -DBUILD_SHARED_LIBS=OFF \
        -DFDK_AAC_INSTALL_PKGCONFIG_MODULE=ON
}

_ff_build_opus() {
    git_sync "https://github.com/xiph/opus.git" "$SRCDIR/opus"
    _ff_cmake_build "$SRCDIR/opus" "$TMPDIR/build-opus" \
        -DBUILD_SHARED_LIBS=OFF \
        -DOPUS_BUILD_TESTING=OFF \
        -DOPUS_BUILD_PROGRAMS=OFF \
        -DOPUS_INSTALL_PKG_CONFIG_MODULE=ON
}

_ff_build_aom() {
    git_sync "https://aomedia.googlesource.com/aom" "$SRCDIR/aom"
    local aom_args=(
        -DBUILD_SHARED_LIBS=OFF
        -DENABLE_DOCS=0
        -DENABLE_EXAMPLES=0
        -DENABLE_TESTS=0
        -DENABLE_TOOLS=0
    )
    is_x86 && aom_args+=(-DENABLE_NASM=ON)
    _ff_cmake_build "$SRCDIR/aom" "$TMPDIR/build-aom" "${aom_args[@]}"
}

_ff_build_svtav1() {
    git_sync "https://gitlab.com/AOMediaCodec/SVT-AV1.git" "$SRCDIR/svt-av1"
    _ff_cmake_build "$SRCDIR/svt-av1" "$TMPDIR/build-svt-av1" \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_APPS=OFF \
        -DBUILD_TESTING=OFF
}

_ff_build_dav1d() {
    git_sync "https://code.videolan.org/videolan/dav1d.git" "$SRCDIR/dav1d"
    _ff_meson_build "$SRCDIR/dav1d" "$TMPDIR/build-dav1d" \
        -Denable_tools=false \
        -Denable_tests=false \
        -Denable_examples=false \
        -Denable_docs=false
}

_ff_build_vmaf() {
    git_sync "https://github.com/Netflix/vmaf.git" "$SRCDIR/vmaf"
    _ff_meson_build "$SRCDIR/vmaf/libvmaf" "$TMPDIR/build-vmaf" \
        -Denable_tests=false \
        -Denable_docs=false \
        -Denable_tools=false
}

_ff_build_libbluray() {
    git_sync "https://code.videolan.org/videolan/libbluray.git" "$SRCDIR/libbluray" recursive
    _ff_meson_build "$SRCDIR/libbluray" "$TMPDIR/build-libbluray" \
        -Dbdj_jar=disabled \
        -Denable_docs=false \
        -Denable_tools=false \
        -Denable_examples=false \
        -Dembed_udfread=true \
        -Dlibxml2=disabled
}

_ff_build_srt() {
    git_sync "https://github.com/Haivision/srt.git" "$SRCDIR/srt"
    _ff_cmake_build "$SRCDIR/srt" "$TMPDIR/build-srt" \
        -DUSE_ENCLIB=gnutls \
        -DENABLE_C_DEPS=ON \
        -DENABLE_SHARED=OFF \
        -DENABLE_STATIC=ON \
        -DENABLE_APPS=OFF \
        -DENABLE_TESTING=OFF
}

_ff_build_libplacebo() {
    git_sync "https://code.videolan.org/videolan/libplacebo.git" "$SRCDIR/libplacebo" recursive
    _ff_meson_build "$SRCDIR/libplacebo" "$TMPDIR/build-libplacebo" \
        -Ddemos=false \
        -Dtests=false
}

_ff_build_libjxl() {
    pkg_install brotli-dev gif-dev jpeg-dev png-dev webp-dev zstd-dev
    git_sync "https://github.com/libjxl/libjxl.git" "$SRCDIR/libjxl" \
        "third_party/highway third_party/skcms"
    _ff_cmake_build "$SRCDIR/libjxl" "$TMPDIR/build-libjxl" \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_TESTING=OFF \
        -DJPEGXL_FORCE_SYSTEM_BROTLI=ON \
        -DJPEGXL_ENABLE_SKCMS=ON \
        -DJPEGXL_ENABLE_TOOLS=OFF \
        -DJPEGXL_ENABLE_MANPAGES=OFF \
        -DJPEGXL_ENABLE_DOXYGEN=OFF \
        -DJPEGXL_ENABLE_BENCHMARK=OFF \
        -DJPEGXL_ENABLE_EXAMPLES=OFF \
        -DJPEGXL_ENABLE_JNI=OFF \
        -DJPEGXL_ENABLE_SJPEG=OFF \
        -DJPEGXL_ENABLE_OPENEXR=OFF
}

_ff_build_nv_codec_headers() {
    git_sync "https://github.com/FFmpeg/nv-codec-headers.git" "$SRCDIR/nv-codec-headers"
    run make -C "$SRCDIR/nv-codec-headers" PREFIX="$TMPDIR" install
}

install_ffmpeg() {
    local SDIR ROOTDIR ENV_PATH SRCDIR TMPDIR BINDIR
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"
    ENV_PATH="$ROOTDIR/env/ffmpeg_env.sh"
    SRCDIR="$ROOTDIR/ffmpeg_src"
    TMPDIR="$ROOTDIR/ffmpeg_tmp"
    BINDIR="$ROOTDIR/ffmpeg"

    if [[ -f "$ENV_PATH" ]]; then
        # shellcheck disable=SC1090
        source "$ENV_PATH"
    fi

    parse_common_flags "$@"
    local opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})

    local source_only=false
    if has_arg -source-only ${opts[@]+"${opts[@]}"} || has_arg --source-only ${opts[@]+"${opts[@]}"}; then
        source_only=true
        strip_flag -source-only ${opts[@]+"${opts[@]}"}; opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
        strip_flag --source-only ${opts[@]+"${opts[@]}"}; opts=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})
    fi

    run mkdir -p "$SRCDIR" "$TMPDIR" "$BINDIR"

    # Base build & system library dependencies
    local base_pkgs=(
        autoconf
        automake
        build-tools
        bzip2
        cmake
        curl
        git
        libass-dev
        freetype-dev
        libtool
        vorbis-dev
        meson
        ninja
        pkg-config
        texinfo
        zlib-dev
        unistring-dev
        gnutls-dev
    )
    if has_arg --enable-fontconfig ${opts[@]+"${opts[@]}"}; then
        base_pkgs+=(fontconfig-dev)
    fi
    pkg_install "${base_pkgs[@]}"

    # Ensure standard FFmpeg license flags
    has_arg --enable-gpl ${opts[@]+"${opts[@]}"} || opts+=(--enable-gpl)
    has_arg --enable-nonfree ${opts[@]+"${opts[@]}"} || opts+=(--enable-nonfree)
    has_arg --enable-version3 ${opts[@]+"${opts[@]}"} || opts+=(--enable-version3)

    # Isolate compiler/pkg-config environment for the FFmpeg build
    (
        prepend_path "$BINDIR"
        prepend_path "$TMPDIR/bin"
        export PKG_CONFIG_PATH="$TMPDIR/lib/pkgconfig:$TMPDIR/lib64/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

        local os arch_flag
        os="$(detect_os)"
        arch_flag="$(native_arch_flag)"
        if [[ -n "$arch_flag" ]]; then
            export CFLAGS="${CFLAGS:+$CFLAGS }$arch_flag"
            export CXXFLAGS="${CXXFLAGS:+$CXXFLAGS }$arch_flag"
        fi

        if [[ "$os" == "macos" ]]; then
            local brew_prefix
            brew_prefix="$(brew --prefix 2>/dev/null || true)"
            if [[ -n "$brew_prefix" ]]; then
                export PKG_CONFIG_PATH="$PKG_CONFIG_PATH:$brew_prefix/lib/pkgconfig:$brew_prefix/share/pkgconfig"
                export CPPFLAGS="-I$brew_prefix/include${CPPFLAGS:+ $CPPFLAGS}"
                export LDFLAGS="-L$brew_prefix/lib${LDFLAGS:+ $LDFLAGS}"
            fi
        fi

        # NASM (x86/x86_64 only; modern FFmpeg and codecs do not need yasm)
        if is_x86 && ! command -v nasm >/dev/null 2>&1; then
            if [[ "$source_only" == false ]]; then
                pkg_install nasm
            else
                local nasm_args=(--prefix="$TMPDIR" --bindir="$BINDIR")
                [[ "$DRY" == true ]] && nasm_args+=(-dry)
                [[ "$QUIET" == true ]] && nasm_args+=(-quiet)
                run bash "$SDIR/nasm.sh" "${nasm_args[@]}"
            fi
        fi

        # LAME MP3 encoder (always enabled unless disabled)
        if ! has_arg --disable-libmp3lame ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then
                pkg_install mp3lame-dev
            else
                _ff_build_lame
            fi
        fi

        # Optional codecs & libraries
        if has_arg --enable-libx264 ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install x264-dev; else _ff_build_x264; fi
        fi

        if has_arg --enable-libx265 ${opts[@]+"${opts[@]}"}; then
            pkg_install numa-dev
            if [[ "$source_only" == false ]]; then pkg_install x265-dev; else _ff_build_x265; fi
        fi

        if has_arg --enable-libvpx ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install vpx-dev; else _ff_build_libvpx; fi
        fi

        if has_arg --enable-libfdk-aac ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install fdk-aac-dev; else _ff_build_fdk_aac; fi
        fi

        if has_arg --enable-libopus ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install opus-dev; else _ff_build_opus; fi
        fi

        if has_arg --enable-libaom ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install aom-dev; else _ff_build_aom; fi
        fi

        if has_arg --enable-libsvtav1 ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install svtav1-dev; else _ff_build_svtav1; fi
        fi

        if has_arg --enable-libdav1d ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install dav1d-dev; else _ff_build_dav1d; fi
        fi

        if has_arg --enable-libvmaf ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install vmaf-dev; else _ff_build_vmaf; fi
        fi

        if has_arg --enable-librav1e ${opts[@]+"${opts[@]}"}; then
            local rav1e_args=(-cinstall "--prefix=$TMPDIR" "--library-type=staticlib")
            [[ "$DRY" == true ]] && rav1e_args+=(-dry)
            [[ "$QUIET" == true ]] && rav1e_args+=(-quiet)
            run bash "$SDIR/rav1e.sh" "${rav1e_args[@]}"
        fi

        if has_arg --enable-libbluray ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install bluray-dev; else _ff_build_libbluray; fi
        fi

        if has_arg --enable-libsrt ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install srt-dev; else _ff_build_srt; fi
        fi

        if has_arg --enable-libplacebo ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install placebo-dev; else _ff_build_libplacebo; fi
        fi

        if has_arg --enable-libjxl ${opts[@]+"${opts[@]}"}; then
            if [[ "$source_only" == false ]]; then pkg_install jxl-dev; else _ff_build_libjxl; fi
        fi

        if has_arg --enable-nvenc ${opts[@]+"${opts[@]}"} || has_arg --enable-nvdec ${opts[@]+"${opts[@]}"}; then
            _ff_build_nv_codec_headers
        fi

        # Ensure static linking against locally built archives inside TMPDIR
        if [[ "$DRY" != true ]]; then
            local libdir
            for libdir in "$TMPDIR/lib" "$TMPDIR/lib64"; do
                if [[ -d "$libdir" ]]; then
                    find "$libdir" -maxdepth 1 \( -name '*.so*' -o -name '*.dylib' \) -delete 2>/dev/null || true
                fi
            done
        fi

        # Fetch and build FFmpeg snapshot
        local ff_archive="$SRCDIR/ffmpeg-snapshot.tar.bz2"
        run rm -rf "$SRCDIR/ffmpeg"
        download_file "https://ffmpeg.org/releases/ffmpeg-snapshot.tar.bz2" "$ff_archive"
        run tar -xjf "$ff_archive" -C "$SRCDIR"
        run rm -f "$ff_archive"

        local ff_ld="g++"
        local extra_cflags="-I$TMPDIR/include"
        local extra_ldflags="-L$TMPDIR/lib"
        local extra_libs="-lpthread -lm"
        local platform_opts=()

        if [[ "$os" == "macos" ]]; then
            ff_ld="clang++"
            local brew_prefix
            brew_prefix="$(brew --prefix 2>/dev/null || true)"
            if [[ -n "$brew_prefix" ]]; then
                extra_cflags="$extra_cflags -I$brew_prefix/include"
                extra_ldflags="$extra_ldflags -L$brew_prefix/lib"
            fi
            platform_opts+=(--enable-videotoolbox --enable-audiotoolbox)
            has_arg --enable-libxcb ${opts[@]+"${opts[@]}"} || platform_opts+=(--disable-libxcb --disable-xlib)
        fi
        if [[ "$(detect_arch)" == "arm64" ]]; then
            platform_opts+=(--enable-neon)
        fi

        local core_opts=(
            --enable-gnutls
            --enable-libass
            --enable-libfreetype
            --enable-libvorbis
        )
        if [[ "$source_only" == true ]]; then
            core_opts+=(--pkg-config-flags="--static")
        fi
        if ! has_arg --disable-libmp3lame ${opts[@]+"${opts[@]}"}; then
            core_opts+=(--enable-libmp3lame)
        fi

        run cd "$SRCDIR/ffmpeg"
        if ! optional_run ./configure \
            --prefix="$TMPDIR" \
            --bindir="$BINDIR" \
            --extra-cflags="$extra_cflags" \
            --extra-ldflags="$extra_ldflags" \
            --extra-libs="$extra_libs" \
            --ld="$ff_ld" \
            "${core_opts[@]}" \
            ${platform_opts[@]+"${platform_opts[@]}"} \
            ${opts[@]+"${opts[@]}"}; then
            if [[ -f ffbuild/config.log ]]; then
                warn "Last 40 lines of ffbuild/config.log:"
                tail -n 40 ffbuild/config.log >&2 || true
            fi
            error "FFmpeg ./configure failed"
        fi
        run make -j"$(cpu_count)"
        run make install
    )

    local version="unknown"
    if [[ "$DRY" != true && -x "$BINDIR/ffmpeg" ]]; then
        version="$("$BINDIR/ffmpeg" -version 2>/dev/null | awk 'NR==1 {print $3}')"
        [[ -z "$version" ]] && version="unknown"
    fi

    run rm -rf "$TMPDIR"

    write_tool_env "$ENV_PATH" "$BINDIR" "FFMPEG_VERSION=$version"
    prepend_path "$BINDIR"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
install_ffmpeg "$@"
