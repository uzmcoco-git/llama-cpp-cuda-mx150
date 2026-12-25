#!/usr/bin/env bash
# ASUS X510 / MX150 — CUDA 12.8 installer
set -euo pipefail
DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=/opt/llama.cpp-cuda
TAG=b13710
UNIT=llama-server.service
UNITDIR="$HOME/.config/systemd/user"
API=http://127.0.0.1:8080
MODE=${1:---check}

# Both install and uninstall share the updater lock.
lock_installation() {
    command -v flock >/dev/null || { echo 'Required command not found: flock' >&2; exit 1; }
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/llama-cuda-update-$UID.lock"
    flock -n 9 || { echo 'Another install or update is already running.' >&2; exit 1; }
}

uninstall() {
    local d answer state fragment effective
    local -a system_paths=() user_paths=()
    local backup_dir="$HOME/.local/share/llama-cpp-backups"
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/huggingface/hub"
    local model="models--unsloth--Qwen3.5-4B-GGUF"

    for cmd in systemctl sudo flock curl python3; do
        command -v "$cmd" >/dev/null || { echo "Required command not found: $cmd" >&2; return 1; }
    done
    lock_installation
    # Never remove a different installation using the same service name.
    state=$(systemctl --user show "$UNIT" -p LoadState --value) || {
        [[ "$state" == not-found ]] || { echo 'Could not access the user service manager.' >&2; return 1; }
    }
    case "$state" in
        loaded)
            fragment=$(systemctl --user show "$UNIT" -p FragmentPath --value)
            effective=$(systemctl --user show "$UNIT" -p ExecStart --value)
            if [[ "$fragment" != "$UNITDIR/$UNIT" || "$effective" != *"$ROOT/llama-server"* ]]; then
                echo 'A different service with this name exists; nothing was removed.' >&2
                return 1
            fi
            ;;
        not-found) ;;
        *) echo "Could not verify service state: $state" >&2; return 1 ;;
    esac
    if [[ -e "$UNITDIR/$UNIT" || -L "$UNITDIR/$UNIT" ]]; then
        if ! grep -Fq "$ROOT/llama-server" "$UNITDIR/$UNIT"; then
            echo 'The service file does not belong to this package; nothing was removed.' >&2
            return 1
        fi
    fi

    # Only this package's exact paths and its timestamped build directories.
    for d in "$ROOT" "$ROOT".previous-b* "$ROOT".failed-b* "$ROOT".new.*; do
        [[ -e "$d" || -L "$d" ]] || continue
        case "$d" in
            "$ROOT") ;;
            *)
                local suffix="${d#"$ROOT"}"
                [[ "$suffix" =~ ^\.previous-b[0-9]+-[0-9]{8}-[0-9]{6}$ ||
                   "$suffix" =~ ^\.failed-b[0-9]+-[0-9]+$ ||
                   "$suffix" =~ ^\.new\.[[:alnum:]]{6}$ ]] || continue ;;
        esac
        system_paths+=("$d")
    done
    for d in "$UNITDIR/$UNIT" \
             "$HOME/.local/bin/llama-cuda-update" \
             "$HOME/.local/bin/llama-mx150-manager" \
             "$HOME/.local/share/llama-mx150-manager" \
             "$cache/$model" "$cache/.locks/$model"; do
        [[ -e "$d" || -L "$d" ]] || continue
        user_paths+=("$d")
    done
    # Remove only timestamped backups created by this installer.
    for d in "$backup_dir"/llama-cuda-update.* "$backup_dir"/llama-server.service.*; do
        [[ -f "$d" || -L "$d" ]] || continue
        [[ "${d##*/}" =~ ^(llama-cuda-update|llama-server\.service)\.[0-9]{8}-[0-9]{6}$ ]] || continue
        user_paths+=("$d")
    done
    d="$UNITDIR/default.target.wants/$UNIT"
    if [[ -L "$d" ]] && [[ "$(readlink -m "$d")" == "$UNITDIR/$UNIT" ]]; then
        user_paths+=("$d")
    fi
    # Default location on this installation, also check it if XDG_CACHE_HOME differs.
    if [[ "$cache" != "$HOME/.cache/huggingface/hub" ]]; then
        for d in "$HOME/.cache/huggingface/hub/$model" "$HOME/.cache/huggingface/hub/.locks/$model"; do
            [[ -e "$d" || -L "$d" ]] && user_paths+=("$d")
        done
    fi

    echo '========== FULL REMOVAL =========='
    echo 'The server will be stopped and automatic startup disabled.'
    echo 'Package files and model cache to remove:'
    if (( ${#system_paths[@]} + ${#user_paths[@]} )); then
        printf '  %s\n' "${system_paths[@]}" "${user_paths[@]}"
    else
        echo '  (No files found.)'
    fi
    echo 'Another application using this model may need to download it again.'
    echo 'The NVIDIA driver, other models, applications, and user settings will be preserved.'
    if ! read -r -p 'Proceed with full removal? [y/N]: ' answer ||
        [[ ! "$answer" =~ ^(e|E|evet|EVET|y|Y|yes|YES)$ ]]; then
        echo 'Removal cancelled. No files were deleted.'
        return 0
    fi
    # Refuse to interrupt a confirmed active inference; require idle slots.
    if systemctl --user is-active --quiet "$UNIT"; then
        curl -fsS --max-time 5 "$API/slots" | python3 -c '
import json,sys
s=json.load(sys.stdin)
if not isinstance(s,list) or not s or any(x.get("is_processing",True) for x in s):
    sys.exit("Model is busy or its state could not be verified; removal aborted.")
'
    fi
    if (( ${#system_paths[@]} )); then sudo -v; fi
    if [[ "$state" == loaded ]]; then
        systemctl --user disable --now "$UNIT"
        local active
        active=$(systemctl --user show "$UNIT" -p ActiveState --value)
        [[ "$active" == inactive || "$active" == failed ]] || {
            echo 'Could not stop the service; no files were deleted.' >&2; return 1;
        }
        systemctl --user reset-failed "$UNIT" 2>/dev/null || true
    fi
    if (( ${#system_paths[@]} )); then
        sudo rm -rf -- "${system_paths[@]}"
    fi
    if (( ${#user_paths[@]} )); then
        rm -rf -- "${user_paths[@]}"
    fi
    systemctl --user daemon-reload
    if (( ${#system_paths[@]} + ${#user_paths[@]} )); then
        for d in "${system_paths[@]}" "${user_paths[@]}"; do
            [[ ! -e "$d" && ! -L "$d" ]] || { echo "Could not remove: $d" >&2; return 1; }
        done
    fi
    rmdir "$backup_dir" 2>/dev/null || true
    if [[ -d "$UNITDIR/$UNIT.d" ]]; then
        echo "Preserved custom service settings: $UNITDIR/$UNIT.d"
    fi
    echo 'llama.cpp CUDA installation, model cache, and package backups removed.'
    echo 'The installer archive and extracted project directory can be removed manually.'
}

case "$MODE" in
 --help|-h)
    cat <<'HELP'
Usage: ./install.sh [--check|--install|--uninstall|--help]
  --check     Check required commands, the MX150, and the current installation.
              Does not write files or start the service.
  --install   Download and verify the missing CUDA package from official
              release b13710; install the service and update command.
              Keeps an existing working CUDA package unchanged.
              Asks before replacing a different service file.
  --uninstall Full removal of the service, CUDA packages, update command,
              package backups, and Qwen3.5-4B model cache.
              Lists files first and requires explicit confirmation.
Default: --check
Does not change the NVIDIA driver or existing model.
HELP
    exit 0 ;;
 --check|--install|--uninstall) ;;
 *) echo 'Invalid option. Run ./install.sh --help.' >&2; exit 2 ;;
esac
[[ $# -le 1 && $EUID -ne 0 ]] || { echo 'Run this command as a regular user, not root.' >&2; exit 2; }
[[ $(uname -m) == x86_64 ]] || { echo 'This package requires Linux x86_64.' >&2; exit 1; }
if [[ "$MODE" == --uninstall ]]; then
    uninstall
    exit $?
fi
for cmd in curl python3 tar sha256sum systemctl nvidia-smi ldd sudo install flock; do
    command -v "$cmd" >/dev/null || { echo "Required command not found: $cmd" >&2; exit 1; }
done
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'MX150' || { echo 'MX150 not found; this hardware has not been tested.' >&2; exit 1; }
echo "CUDA target: $ROOT"
echo "Verified first-install package: $TAG"
if [[ -x "$ROOT/llama-server" ]]; then
    echo 'Existing CUDA installation found; it will be preserved.'
    LD_LIBRARY_PATH="$ROOT" "$ROOT/llama-server" --version
else
    [[ ! -e "$ROOT" ]] || { echo "Target directory exists but the installation is incomplete: $ROOT" >&2; exit 1; }
    echo 'No CUDA installation found; --install will download the official package.'
fi
if [[ "$MODE" == --check ]]; then exit 0; fi
lock_installation

# Refuse to overwrite active drop-ins. They may have custom parameters.
if [[ -d "$UNITDIR/$UNIT.d" ]] && compgen -G "$UNITDIR/$UNIT.d/*.conf" >/dev/null; then
    echo "Active custom service settings found: $UNITDIR/$UNIT.d" >&2
    echo 'Installation stopped so the existing overrides can be reviewed.' >&2; exit 1
fi
CHANGED=1
if [[ -f "$UNITDIR/$UNIT" ]]; then
    if cmp -s "$UNITDIR/$UNIT" "$DIR/$UNIT"; then CHANGED=0
    else
        echo "Existing $UNIT file is different."
        if ! read -r -p 'Back it up and replace it with the package 15-layer/32K settings? [y/N]: ' ans || [[ ! "$ans" =~ ^(e|E|evet|EVET|y|Y|yes|YES)$ ]]; then
            echo 'Installation cancelled; settings were not changed.'; exit 0
        fi
    fi
fi

WORK=$(mktemp -d)
STAGE_OPT=
cleanup() {
    rc=$?
    if [[ -n "$STAGE_OPT" && -d "$STAGE_OPT" ]]; then sudo rm -rf -- "$STAGE_OPT" || true; fi
    rm -rf -- "$WORK"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ ! -x "$ROOT/llama-server" ]]; then
    # Retrieve SHA256 digests for the exact proven release from the official API.
    ASSETS=$(curl -fsS --retry 3 "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$TAG" |
        python3 -c '
import json,sys,re
r=json.load(sys.stdin)
tag=sys.argv[1]
if r.get("tag_name")!=tag: sys.exit("Expected release was not found.")
a={x["name"]:x for x in r.get("assets",[])}
for name in (f"llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz", f"cudart-llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz"):
    x=a.get(name)
    if not x or not re.fullmatch(r"sha256:[0-9a-fA-F]{64}",x.get("digest") or ""):
        sys.exit("Official SHA256 digest was not found.")
    if x["browser_download_url"] != f"https://github.com/ggml-org/llama.cpp/releases/download/{tag}/{name}":
        sys.exit("Unexpected download URL.")
    print(x["browser_download_url"]+"\t"+x["digest"][7:])
' "$TAG")
    IFS=$'\t' read -r BIN_URL BIN_SHA <<< "$(head -n1 <<< "$ASSETS")"
    IFS=$'\t' read -r RT_URL RT_SHA <<< "$(tail -n1 <<< "$ASSETS")"
    curl -fL --retry 3 "$BIN_URL" -o "$WORK/cuda.tgz"
    curl -fL --retry 3 "$RT_URL" -o "$WORK/runtime.tgz"
    printf '%s  %s\n' "$BIN_SHA" "$WORK/cuda.tgz" | sha256sum -c -
    printf '%s  %s\n' "$RT_SHA" "$WORK/runtime.tgz" | sha256sum -c -
    tar -xzf "$WORK/cuda.tgz" -C "$WORK"
    tar -xzf "$WORK/runtime.tgz" -C "$WORK"
    STAGE="$WORK/llama-$TAG"
    RT="$WORK/cudart-llama-$TAG-bin-ubuntu-cuda-12.8-x64"
    [[ -x "$STAGE/llama-server" && -f "$STAGE/libggml-cuda.so" && -d "$RT" ]]
    cp -a "$RT"/*.so* "$STAGE/"
    printf '%s\n' "$TAG" > "$STAGE/.release-tag"
    DEPS=$(LD_LIBRARY_PATH="$STAGE" ldd "$STAGE/libggml-cuda.so")
    printf '%s\n' "$DEPS"
    ! grep -q 'not found' <<< "$DEPS" || { echo 'A CUDA library is missing.' >&2; exit 1; }
    DEVICES=$(LD_LIBRARY_PATH="$STAGE" "$STAGE/llama-server" --list-devices 2>&1)
    printf '%s\n' "$DEVICES"
    grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo 'MX150 was not detected.' >&2; exit 1; }
    sudo -v
    STAGE_OPT=$(sudo mktemp -d /opt/llama.cpp-cuda.new.XXXXXX)
    sudo cp -a "$STAGE"/. "$STAGE_OPT/"
    sudo chown -R root:root "$STAGE_OPT"
    sudo chmod 755 "$STAGE_OPT"
    if command -v restorecon >/dev/null; then sudo restorecon -RF "$STAGE_OPT"; fi
    [[ ! -e "$ROOT" ]] || { echo 'The target was created during installation; it was not changed.' >&2; exit 1; }
    sudo mv -- "$STAGE_OPT" "$ROOT"
    STAGE_OPT=
    if command -v restorecon >/dev/null; then sudo restorecon -RF "$ROOT"; fi
fi

# Validate even an existing installation; do not overwrite it.
DEVICES=$(LD_LIBRARY_PATH="$ROOT" "$ROOT/llama-server" --list-devices 2>&1)
printf '%s\n' "$DEVICES"
grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo 'The existing CUDA package did not detect the MX150.' >&2; exit 1; }

ACTIVE=0
if systemctl --user is-active --quiet "$UNIT"; then
    ACTIVE=1
    if (( CHANGED )); then
        curl -fsS --max-time 5 "$API/slots" | python3 -c '
import json,sys
s=json.load(sys.stdin)
if not isinstance(s,list) or not s or any(x.get("is_processing",True) for x in s):
    sys.exit("Model is busy or its state could not be verified.")
'
    fi
fi
mkdir -p "$UNITDIR" "$HOME/.local/bin" "$HOME/.local/share/llama-cpp-backups"
STAMP=$(date +%Y%m%d-%H%M%S)
if [[ -f "$HOME/.local/bin/llama-cuda-update" ]]; then
    cp -a "$HOME/.local/bin/llama-cuda-update" "$HOME/.local/share/llama-cpp-backups/llama-cuda-update.$STAMP"
fi
install -m 755 "$DIR/llama-cuda-update.sh" "$HOME/.local/bin/llama-cuda-update"
UNITBACKUP=
if (( CHANGED )); then
    if [[ -f "$UNITDIR/$UNIT" ]]; then
        UNITBACKUP="$HOME/.local/share/llama-cpp-backups/$UNIT.$STAMP"
        cp -a "$UNITDIR/$UNIT" "$UNITBACKUP"
    fi
    install -m 644 "$DIR/$UNIT" "$UNITDIR/$UNIT"
fi
restore_unit() {
    # A matching service file was never changed; leave it and its state alone.
    if (( ! CHANGED )); then
        return 0
    fi
    if [[ -n "$UNITBACKUP" ]]; then
        echo 'Restoring the previous service file.' >&2
        systemctl --user stop "$UNIT" || true
        cp -a "$UNITBACKUP" "$UNITDIR/$UNIT"
        systemctl --user daemon-reload
        if (( ACTIVE )); then
            systemctl --user restart "$UNIT" || true
        fi
    else
        echo 'Rolling back the first installation.' >&2
        systemctl --user disable --now "$UNIT" >/dev/null 2>&1 || true
        rm -f -- "$UNITDIR/$UNIT"
        systemctl --user daemon-reload || true
    fi
}
if ! systemctl --user daemon-reload || ! systemctl --user enable "$UNIT"; then
    restore_unit
    exit 1
fi
if (( ACTIVE && CHANGED )); then
    if ! systemctl --user restart "$UNIT"; then restore_unit; exit 1; fi
elif (( ! ACTIVE )); then
    if ! systemctl --user start "$UNIT"; then restore_unit; exit 1; fi
fi

# First download may take minutes; do not kill the service just for waiting.
echo 'The first model download may take a while.'
for i in $(seq 1 60); do
    if curl -fsS --max-time 3 "$API/health" >/dev/null 2>&1; then
        echo 'CUDA service is healthy.'
        echo 'Update tool: ~/.local/bin/llama-cuda-update --help'
        exit 0
    fi
    sleep 5
done
if (( CHANGED )); then
    restore_unit
fi
echo 'The service did not become ready in time. The model may still be downloading on first install.' >&2
echo "Check: journalctl --user -u $UNIT -n 50 --no-pager" >&2
if [[ -n "$UNITBACKUP" ]]; then echo "Previous service backup: $UNITBACKUP" >&2; fi
exit 1
