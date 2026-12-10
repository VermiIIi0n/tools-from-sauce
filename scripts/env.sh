#!/bin/sh
# Source all generated environment scripts in <repo>/env/*.sh.
# Works whether sourced from <repo>/scripts/env.sh or <repo>/env.sh
# in bash, zsh, ksh, dash, and POSIX sh.

_tfs_import_envs() {
    _tfs_spath=""
    if [ -n "${BASH_VERSION:-}" ]; then
        # shellcheck disable=SC2016
        eval '_tfs_spath="${BASH_SOURCE[0]}"'
    elif [ -n "${ZSH_VERSION:-}" ]; then
        # shellcheck disable=SC2296
        eval '_tfs_spath="${(%):-%x}"'
    elif [ -n "${KSH_VERSION:-}" ]; then
        # shellcheck disable=SC2296
        eval '_tfs_spath="${.sh.file}"'
    else
        _tfs_spath="$0"
    fi

    if [ -z "$_tfs_spath" ]; then
        unset _tfs_spath
        return 0
    fi

    _tfs_sdir="$(cd "$(dirname "$_tfs_spath")" 2>/dev/null && pwd -P)" || {
        unset _tfs_spath _tfs_sdir
        return 0
    }

    if [ -d "$_tfs_sdir/env" ]; then
        _tfs_rootdir="$_tfs_sdir"
    elif [ -d "$(dirname "$_tfs_sdir")/env" ]; then
        _tfs_rootdir="$(dirname "$_tfs_sdir")"
    else
        unset _tfs_spath _tfs_sdir
        return 0
    fi

    for _tfs_f in "$_tfs_rootdir/env/"*.sh; do
        if [ -f "$_tfs_f" ]; then
            # shellcheck disable=SC1090
            . "$_tfs_f"
        fi
    done

    unset _tfs_spath _tfs_sdir _tfs_rootdir _tfs_f
}

if [ -n "${ZSH_VERSION:-}" ]; then
    # Avoid nomatch errors in zsh when env/ has no *.sh files yet
    setopt local_options null_glob 2>/dev/null || true
fi

_tfs_import_envs "$@"
unset -f _tfs_import_envs
