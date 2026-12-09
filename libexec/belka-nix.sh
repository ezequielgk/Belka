#!/bin/sh

belka_nix_call() {
    belka_state_init || return "$BELKA_EX_DEP"
    env BELKA_PREFIX="$BELKA_PREFIX" BELKA_STATE_DIR="$BELKA_STATE_DIR" \
        BELKA_CACHE_DIR="$BELKA_CACHE_DIR" BELKA_TMPDIR="$BELKA_TMPDIR" \
        BELKA_OFFLINE="${BELKA_DC_OFFLINE:-$BELKA_OFFLINE}" \
        BELKA_NIX_REFRESH="${BELKA_NIX_REFRESH:-0}" \
        python3 "$BELKA_NIX_MODULE_DIR/belka_nix.py" "$@"
}

belka_nix_is_source() {
    case $1 in
        nix:*|flake:*|github:*\#*|git+https:*|https://github.com/*\#*) return 0 ;;
    esac
    return 1
}

belka_nix_resolve() {
    _belka_nxr_source=$1
    _belka_nxr_name=$2
    _belka_nxr_exec=${3:-}
    set -- resolve "$_belka_nxr_source" "$_belka_nxr_name"
    [ "${BELKA_NATIVE:-0}" -eq 0 ] || set -- "$@" --native
    [ -z "$_belka_nxr_exec" ] || set -- "$@" --bin "$_belka_nxr_exec"
    belka_nix_call "$@"
}

belka_nix_resolve_imperative() {
    _belka_nxi_source=$1
    BELKA_R_NAME=$(belka_nix_call name "$_belka_nxi_source") || return $?
    [ -z "${BELKA_UPD_PKG:-}" ] || BELKA_R_NAME=$BELKA_UPD_PKG
    _belka_nxi_row=$(belka_nix_resolve "$_belka_nxi_source" "$BELKA_R_NAME" "${BELKA_OPT_EXEC:-}") || return $?
    IFS=$BELKA_TAB read -r BELKA_R_VERSION BELKA_R_URL BELKA_R_SHA BELKA_R_EXEC <<EOF
$_belka_nxi_row
EOF
    BELKA_R_SIG=''
    BELKA_R_CAT=Utility
    BELKA_R_TERM=Y
    BELKA_R_TYPE=tar
    BELKA_R_LOCAL=''
}

belka_nix_update() {
    _belka_nxu_name=$1
    _belka_nxu_source=$(belka_nix_call source "$BELKA_M_URL") || return $?
    BELKA_NIX_REFRESH=1
    _belka_nxu_row=$(belka_nix_resolve "$_belka_nxu_source" "$_belka_nxu_name") || return $?
    IFS=$BELKA_TAB read -r _belka_nxu_ver _belka_nxu_url _belka_nxu_sha _belka_nxu_exec <<EOF
$_belka_nxu_row
EOF
    BELKA_NIX_REFRESH=0
    if [ "$_belka_nxu_url" = "$BELKA_M_URL" ]; then
        BELKA_U_RESULT=unchanged
        return 0
    fi
    cp -p "$BELKA_STATE_DIR/$_belka_nxu_name/manifest" "$BELKA_STATE_DIR/$_belka_nxu_name/manifest.bak" || return 1
    [ ! -f "$BELKA_STATE_DIR/$_belka_nxu_name/files" ] ||
        cp -p "$BELKA_STATE_DIR/$_belka_nxu_name/files" "$BELKA_STATE_DIR/$_belka_nxu_name/files.bak" || return 1
    _belka_nxu_force=$BELKA_FORCE
    BELKA_FORCE=1
    if belka_perform_install "$_belka_nxu_name" "$_belka_nxu_ver" "$_belka_nxu_url" \
        "$_belka_nxu_sha" '' '' "$_belka_nxu_exec" Utility Y tar ''; then
        BELKA_U_RESULT=updated
        _belka_nxu_rc=0
    else
        BELKA_U_RESULT=failed
        _belka_nxu_rc=1
    fi
    BELKA_FORCE=$_belka_nxu_force
    return "$_belka_nxu_rc"
}
