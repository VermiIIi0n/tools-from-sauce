#!/usr/bin/env bash
# Orchestrate installation of enabled tools configured in <repo>/setup.sh.
# Usage: scripts/install.sh [-dry|--dry-run] [-quiet|--quiet] [tool ...]

_install_usage() {
    cat <<'EOF'
Usage: scripts/install.sh [options] [tool ...]

Options:
  -dry, --dry-run    Print commands without executing them
  -quiet, --quiet    Suppress command output (shows tail on failure)
  -h, --help         Show this help message

Tools (if specified, only the listed tools are installed; otherwise uses setup.sh):
  rav1e, nasm, cosmocc, ffmpeg, aria2, hashcat, john
EOF
}

_run_tool_installer() {
    local sdir="$1"
    local rootdir="$2"
    local name="$3"
    shift 3

    info "Installing $name..."
    local args=()
    [[ "$DRY" == true ]] && args+=(-dry)
    [[ "$QUIET" == true ]] && args+=(-quiet)
    run bash "$sdir/${name}.sh" ${args[@]+"${args[@]}"} "$@"

    if [[ -f "$rootdir/env/${name}_env.sh" ]]; then
        # shellcheck disable=SC1090
        source "$rootdir/env/${name}_env.sh"
    fi
    info "$name installed."
}

auto_install() {
    local SDIR ROOTDIR
    SDIR="$(script_dir "${BASH_SOURCE[0]}")"
    ROOTDIR="$(dirname "$SDIR")"

    parse_common_flags "$@"
    local requested=(${REMAINING_ARGS[@]+"${REMAINING_ARGS[@]}"})

    if has_arg -h ${requested[@]+"${requested[@]}"} || has_arg --help ${requested[@]+"${requested[@]}"}; then
        _install_usage
        return 0
    fi

    if [[ ! -f "$ROOTDIR/setup.sh" ]]; then
        cp "$SDIR/setup.sh" "$ROOTDIR/setup.sh"
        info "setup.sh not found. Copied default setup.sh to $ROOTDIR/setup.sh."
    fi

    if [[ ! -f "$ROOTDIR/env.sh" ]]; then
        cp "$SDIR/env.sh" "$ROOTDIR/env.sh"
        info "env.sh not found. Copied default env.sh to $ROOTDIR/env.sh."
    fi

    mkdir -p "$ROOTDIR/env"

    # Preserve CLI-specified DRY/QUIET over setup.sh defaults
    local cli_dry="$DRY"
    local cli_quiet="$QUIET"

    # shellcheck source=setup.sh
    source "$ROOTDIR/setup.sh"

    [[ "$cli_dry" == true ]] && export DRY=true
    [[ "$cli_quiet" == true ]] && export QUIET=true

    if [[ "$DRY" == true ]]; then
        info "Dry run enabled."
    fi

    local all_tools=(nasm rav1e cosmocc ffmpeg aria2 hashcat john)
    local selected=()

    if (( ${#requested[@]} > 0 )); then
        local t
        for t in "${requested[@]}"; do
            if ! has_arg "$t" "${all_tools[@]}"; then
                error "Unknown tool '$t'. Supported tools: ${all_tools[*]}"
            fi
            selected+=("$t")
        done
    else
        [[ "${nasm_enable:-false}" == true ]]    && selected+=(nasm)
        [[ "${rav1e_enable:-false}" == true ]]   && selected+=(rav1e)
        [[ "${cosmocc_enable:-false}" == true ]] && selected+=(cosmocc)
        [[ "${ffmpeg_enable:-false}" == true ]]  && selected+=(ffmpeg)
        [[ "${aria2_enable:-false}" == true ]]   && selected+=(aria2)
        [[ "${hashcat_enable:-false}" == true ]] && selected+=(hashcat)
        [[ "${john_enable:-false}" == true ]]    && selected+=(john)
    fi

    local tool
    for tool in ${selected[@]+"${selected[@]}"}; do
        case "$tool" in
        nasm)
            _run_tool_installer "$SDIR" "$ROOTDIR" nasm ${nasm_opts[@]+"${nasm_opts[@]}"}
            ;;
        rav1e)
            _run_tool_installer "$SDIR" "$ROOTDIR" rav1e ${rav1e_opts[@]+"${rav1e_opts[@]}"}
            ;;
        cosmocc)
            _run_tool_installer "$SDIR" "$ROOTDIR" cosmocc ${cosmocc_opts[@]+"${cosmocc_opts[@]}"}
            ;;
        ffmpeg)
            local ff_args=(${ffmpeg_opts[@]+"${ffmpeg_opts[@]}"})
            if [[ "${ffmpeg_source_only:-false}" == true ]]; then
                ff_args+=(-source-only)
            fi
            _run_tool_installer "$SDIR" "$ROOTDIR" ffmpeg ${ff_args[@]+"${ff_args[@]}"}
            ;;
        aria2)
            _run_tool_installer "$SDIR" "$ROOTDIR" aria2 ${aria2_opts[@]+"${aria2_opts[@]}"}
            ;;
        hashcat)
            _run_tool_installer "$SDIR" "$ROOTDIR" hashcat ${hashcat_opts[@]+"${hashcat_opts[@]}"}
            ;;
        john)
            _run_tool_installer "$SDIR" "$ROOTDIR" john ${john_opts[@]+"${john_opts[@]}"}
            ;;
        esac
    done

    # shellcheck disable=SC1090
    source "$ROOTDIR/env.sh"
    info "All done."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
fi
# shellcheck source=utils.sh
source "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/utils.sh"
auto_install "$@"
