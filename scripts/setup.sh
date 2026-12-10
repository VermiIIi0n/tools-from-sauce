# shellcheck shell=bash
# shellcheck disable=SC2034
# Shared variables (exported to child installer scripts)
export DRY=false
export QUIET=false

# Variables for install.sh (`export` not needed)
nasm_enable=false # Automatically installed by ffmpeg/rav1e on x86/x86_64 when needed
nasm_opts=()

rav1e_enable=false # Automatically built by ffmpeg when --enable-librav1e is set
rav1e_opts=(-cinstall)

cosmocc_enable=true
cosmocc_opts=()

ffmpeg_enable=true
ffmpeg_source_only=true # Prefer building codec libraries from source
ffmpeg_opts=(
    # Base libraries always enabled in ffmpeg.sh: gnutls, libass, libfreetype, libmp3lame, libvorbis
    --enable-libx264
    --enable-libx265
    --enable-libvpx
    --enable-libfdk-aac
    --enable-libopus
    --enable-libsvtav1
    --enable-libdav1d
    --enable-libvmaf
    --enable-librav1e # Also builds rav1e; finer detail preservation over libsvtav1
    --enable-fontconfig
    --enable-libbluray
    --enable-libsrt
    --enable-libjxl  # JPEG XL image compression
    # --enable-libaom  # Slow to build; prefer librav1e/libsvtav1

    ### Features below may require manually installing extra system dependencies

    ## Extra codecs
    # --enable-libwebp
    # --enable-librsvg
    # --enable-libzimg
    # --enable-libharfbuzz
    # --enable-libgsm
    # --enable-libopencore_amrnb
    # --enable-libopencore_amrwb
    # --enable-libopenjpeg
    # --enable-libspeex
    # --enable-libtheora
    # --enable-libxvid

    ## Extra plugins
    # --enable-gmp
    # --enable-libsnappy
    # --enable-libbs2b
    # --enable-libfribidi
    # --enable-librubberband
    # --enable-libsoxr
    # --enable-libvidstab
    # --enable-frei0r
    # --enable-ladspa
    # --enable-libmodplug
    # --enable-libopenmpt
    # --enable-libiec61883
    # --enable-libdrm
    # --enable-libpulse
    # --enable-libjack
    # --enable-libxml2
    # --enable-libssh
    # --enable-libxcb

    ## OS specific
    # --enable-libv4l2  # Linux Video4Linux2
    # --enable-avisynth  # Windows only

    ## Platform specific (VideoToolbox/AudioToolbox are enabled automatically on macOS)
    # --enable-libplacebo
    # --enable-vulkan
    # --enable-amf
    # --enable-libmfx
    # --enable-nvdec
    # --enable-nvenc
    # --enable-cuda-llvm
    # --enable-opencl
    # --enable-opengl

    ## Misc
    --enable-lto
    --disable-debug
    # --enable-shared
    # --disable-stripping
)

aria2_enable=true
aria2_opts=()

hashcat_enable=true
hashcat_opts=()

john_enable=true
john_opts=()
