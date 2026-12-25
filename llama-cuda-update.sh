#!/usr/bin/env bash
# ASUS X510 / MX150 (Pascal 6.1) — llama.cpp CUDA 12.8 updater.
set -euo pipefail

ROOT=/opt/llama.cpp-cuda
SERVICE=llama-server.service
API=http://127.0.0.1:8080
RELEASES=https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=30
MODE=${1:---check}
UNIT=$SERVICE
UNITDIR="$HOME/.config/systemd/user"

# Share the same lock for install, update and uninstall.
lock_installation() {
    command -v flock >/dev/null || { echo 'Required command not found: flock' >&2; exit 1; }
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/llama-cuda-update-$UID.lock"
    flock -n 9 || { echo 'Another install or update is already running.' >&2; exit 1; }
}

self_update() {
    local install_dir="$HOME/.local/bin"
    local target="$install_dir/llama-cuda-update"
    local api_tmp='' stage_tmp=''
    local endpoint='https://api.github.com/repos/uzmcoco-git/llama-cpp-cuda-mx150/contents/llama-cuda-update.sh?ref=main'

    cleanup_self_update() {
        [[ -z "$api_tmp" ]] || rm -f -- "$api_tmp"
        [[ -z "$stage_tmp" ]] || rm -f -- "$stage_tmp"
    }

    if [[ $EUID == 0 ]]; then
        echo 'Run self-update as a regular user, not with sudo.' >&2
        return 2
    fi
    if [[ ! -d "$HOME/.local" || -L "$HOME/.local" || ! -d "$install_dir" || -L "$install_dir" ]]; then
        echo 'The installed updater directory is missing or is a symlink; no files were changed.' >&2
        return 1
    fi
    if [[ ! -f "$target" || -L "$target" ]]; then
        echo 'The installed updater is missing or is not a regular file; no files were changed.' >&2
        return 1
    fi

    lock_installation || return $?
    if ! api_tmp=$(mktemp "$install_dir/.llama-cuda-update-api.XXXXXXXX"); then
        echo 'Could not create a secure temporary file; the installed updater was not changed.' >&2
        return 1
    fi
    if ! stage_tmp=$(mktemp "$install_dir/.llama-cuda-update.XXXXXXXX"); then
        cleanup_self_update
        echo 'Could not create a secure staging file; the installed updater was not changed.' >&2
        return 1
    fi
    if ! curl -fLsS --retry 2 -H 'Accept: application/vnd.github+json' "$endpoint" -o "$api_tmp"; then
        cleanup_self_update
        echo 'Could not download the updater from GitHub; the installed file was not changed.' >&2
        return 1
    fi
    if ! python3 - "$api_tmp" "$stage_tmp" <<'PY'
import base64
import hashlib
import json
import re
import sys
from pathlib import Path

response_path, output_path = map(Path, sys.argv[1:])
try:
    response = json.loads(response_path.read_text(encoding="utf-8"))
    if not isinstance(response, dict):
        raise ValueError("GitHub returned an unexpected response shape.")
    if response.get("type") != "file":
        raise ValueError("GitHub did not return a file.")
    if response.get("path") != "llama-cuda-update.sh":
        raise ValueError("GitHub returned an unexpected path.")
    if response.get("encoding") != "base64":
        raise ValueError("GitHub returned an unexpected encoding.")
    size = response.get("size")
    if not isinstance(size, int) or isinstance(size, bool) or not 1 <= size <= 1_000_000:
        raise ValueError("GitHub returned an invalid file size.")
    expected = response.get("sha")
    if not isinstance(expected, str) or not re.fullmatch(r"[0-9a-fA-F]{40}", expected):
        raise ValueError("GitHub returned an invalid blob SHA.")
    encoded = response.get("content")
    if not isinstance(encoded, str):
        raise ValueError("GitHub did not return file content.")
    content = base64.b64decode("".join(encoded.split()), validate=True)
    if len(content) != size:
        raise ValueError("GitHub file size did not match the response metadata.")
    actual = hashlib.sha1(b"blob " + str(size).encode("ascii") + b"\0" + content).hexdigest()
    if actual.lower() != expected.lower():
        raise ValueError("GitHub blob SHA verification failed.")
    output_path.write_bytes(content)
except (OSError, ValueError, TypeError, json.JSONDecodeError) as error:
    print(f"GitHub response validation failed: {error}", file=sys.stderr)
    sys.exit(1)
PY
    then
        cleanup_self_update
        echo 'The downloaded updater failed GitHub metadata or blob SHA validation; the installed file was not changed.' >&2
        return 1
    fi
    if ! bash -n "$stage_tmp"; then
        cleanup_self_update
        echo 'The downloaded updater failed bash -n; the installed file was not changed.' >&2
        return 1
    fi
    if ! chmod 755 "$stage_tmp"; then
        cleanup_self_update
        echo 'Could not set updater permissions; the installed file was not changed.' >&2
        return 1
    fi
    if cmp -s "$target" "$stage_tmp"; then
        cleanup_self_update
        echo 'The installed updater is already up to date.'
        return 0
    fi
    if [[ ! -f "$target" || -L "$target" ]]; then
        cleanup_self_update
        echo 'The installed updater target changed or became a symlink; no files were changed.' >&2
        return 1
    fi
    if ! mv -f -- "$stage_tmp" "$target"; then
        cleanup_self_update
        echo 'Could not atomically replace the installed updater; the previous file was kept.' >&2
        return 1
    fi
    stage_tmp=''
    cleanup_self_update
    echo 'Updater updated successfully.'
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

if [[ "$MODE" == --uninstall ]]; then
    [[ $# -eq 1 && $EUID -ne 0 ]] || { echo 'Run this command as a regular user with exactly one option.' >&2; exit 2; }
    uninstall
    exit $?
fi

if [[ "$MODE" == --help || "$MODE" == -h ]]; then
    cat <<'HELP'
llama.cpp CUDA 12.8 Update and Test Tool
ASUS X510 | NVIDIA GeForce MX150 (Pascal 6.1)

USAGE
  llama-cuda-update [OPTION]
  Runs --check when no option is supplied.

COMMANDS
  --check
    Show the installed b... tag and the newest compatible official llama.cpp
    release. Only releases with matching CUDA 12.8 Linux x64 and runtime
    packages are considered. Does not change files or the service.

  --apply
    Download the new build and runtime package. Require and verify both
    published SHA256 digests, check dependencies, and detect the MX150.
    Does not update while the model is busy. Backs up the old build under
    /opt and restarts only llama-server.service.
    Restores the old build if health or a real model response check fails.
    After success, asks whether to remove the backup.

  --test
    Benchmark without stopping the running server.
    4096 input / 64 generated tokens, temperature=0, prompt cache disabled.
    Show prompt and generation durations and rates, total time, and
    post-test GPU status.
    Does not offer backup cleanup if the test is incomplete or fails.

  --self-update
    Update only ~/.local/bin/llama-cuda-update from this repository's main
    branch using the GitHub Contents API. Verify file metadata and Git blob
    SHA, run bash -n on the staged file, then atomically replace the target.
    Does not run the downloaded code or change CUDA, the model, or the service.
    Keeps the installed file unchanged if any check fails.

  --uninstall
    Remove the service and startup setting, CUDA builds, backups, update
    tool, and Qwen3.5-4B model cache. Lists paths and asks for confirmation.
    Default is No. Preserves the NVIDIA driver, other models, and apps.

  --help, -h
    Show this help.

EXAMPLES
  llama-cuda-update --check
  llama-cuda-update --apply
  llama-cuda-update --test
  llama-cuda-update --self-update
  llama-cuda-update --uninstall

INSTALLATION AND SAFETY
  Executables : /opt/llama.cpp-cuda
  Service     : llama-server.service (systemd --user)
  API         : http://127.0.0.1:8080
  --check, --apply, and --test do not change model or service settings.
  Run as a regular user; privileged operations use sudo.
  Old builds and full removal require explicit confirmation.
  Backups are kept unless removal is confirmed.
HELP
    exit 0
fi

if [[ "$MODE" == --self-update ]]; then
    [[ $# -eq 1 ]] || { echo 'Usage: llama-cuda-update --self-update' >&2; exit 2; }
    self_update
    exit $?
fi

offer_cleanup() {
    [[ "${LLAMA_MX150_KEEP_ROLLBACK:-0}" != 1 ]] || { echo "Previous build kept for manager rollback."; return 0; }
    local dir answer
    for dir in "$ROOT".previous-b*; do
        [[ -d "$dir" && ! -L "$dir" ]] || continue
        [[ "$dir" =~ ^/opt/llama\.cpp-cuda\.previous-b[0-9]+-[0-9]{8}-[0-9]{6}$ ]] || continue
        [[ -t 0 ]] || continue
        echo "Previous build: $dir"
        if read -r -p "Remove this backup? [y/N]: " answer; then
            case "$answer" in
                e|E|evet|EVET|y|Y|yes|YES)
                    sudo rm -rf -- "$dir" && echo "Old build removed."
                    ;;
                *) echo "Backup kept." ;;
            esac
        fi
    done
    return 0
}

if [[ $# -eq 1 && "$MODE" == --test ]]; then
    curl -fsS --max-time 5 "$API/health" >/dev/null
    curl -fsS --max-time 5 "$API/slots" | python3 -c 'import json,sys; slots=json.load(sys.stdin); sys.exit("Model is busy.") if any(x.get("is_processing",True) for x in slots) else None'
    python3 - "$API" <<'BENCH'
import json, sys, urllib.request
api = sys.argv[1]
def post(path, data):
    req = urllib.request.Request(api+path, json.dumps(data).encode(), {'Content-Type':'application/json'})
    with urllib.request.urlopen(req, timeout=600) as r:
        return json.load(r)
tokens = post('/tokenize', {'content':'The quick brown fox jumps over the lazy dog. '*600})['tokens'][:4096]
post('/completion', {'prompt':'Warmup','n_predict':1,'cache_prompt':False})
r = post('/completion', {'prompt':tokens,'n_predict':64,'temperature':0,'ignore_eos':True,'cache_prompt':False})
t = r['timings']
from pathlib import Path
version = Path('/opt/llama.cpp-cuda/.release-tag')
if t['prompt_n'] != 4096 or t['predicted_n'] != 64:
    sys.exit('Test did not complete; backup cleanup was skipped.')
print('\n========== CUDA PERFORMANCE TEST ==========')
print('Version:', version.read_text().strip() if version.exists() else 'b13683')
print(f"Input tokens        : {t['prompt_n']}")
print(f"Cached tokens       : {t['cache_n']}")
print(f"Prompt duration     : {t['prompt_ms']/1000:.2f} sec")
print(f"Prompt speed        : {t['prompt_per_second']:.2f} tok/s")
print(f"Generated tokens    : {t['predicted_n']}")
print(f"Generation duration : {t['predicted_ms']/1000:.2f} sec")
print(f"Generation speed    : {t['predicted_per_second']:.2f} tok/s")
print(f"Total duration      : {(t['prompt_ms']+t['predicted_ms'])/1000:.2f} sec")
print('--- GPU status (after test) ---')
BENCH
    nvidia-smi --query-gpu=name,temperature.gpu,memory.used,memory.free,utilization.gpu --format=csv,noheader,nounits |
        awk -F, '
        {
            for (i=1; i<=NF; i++) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i) }
            if (NR>1) print ""
            printf "GPU model           : %s\n", $1
            printf "GPU temperature     : %s °C\n", $2
            printf "VRAM used           : %s MiB\n", $3
            printf "VRAM free           : %s MiB\n", $4
            printf "GPU utilization     : %s%%\n", $5
        }'
    offer_cleanup
    exit 0
fi

if [[ $# -gt 1 || ( "$MODE" != --check && "$MODE" != --apply ) ]]; then
    echo "Usage: $0 [--check|--apply|--test|--self-update|--uninstall|--help]" >&2; exit 2
fi
if [[ $EUID == 0 ]]; then
    echo "Run this script as a regular user, not with sudo." >&2; exit 2
fi
[[ -x "$ROOT/llama-server" ]] || { echo "CUDA installation not found: $ROOT" >&2; exit 1; }

# First installation is the verified b13683 build. Later upgrades write a marker.
CURRENT=$(cat "$ROOT/.release-tag" 2>/dev/null || printf '%s\n' b13683)
[[ "$CURRENT" =~ ^b[0-9]+$ ]] || { echo "Invalid release tag." >&2; exit 1; }

# Do not substitute CUDA 13 or unmatched runtime packages.
SELECTION=$(curl -fsS --retry 3 "$RELEASES" | python3 -c '
import json, re, sys
candidates = []
for release in json.load(sys.stdin):
    tag = release.get("tag_name", "")
    if release.get("draft") or not re.fullmatch(r"b\d+", tag):
        continue
    assets = {a["name"]:a for a in release.get("assets", [])}
    binary = assets.get(f"llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz")
    runtime = assets.get(f"cudart-llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz")
    if binary and runtime:
        candidates.append((int(tag[1:]),tag,binary,runtime))
if not candidates:
        sys.exit("No compatible CUDA 12.8 package found.")
_,tag,binary,runtime = max(candidates,key=lambda x:x[0])
print("\t".join([tag,binary["browser_download_url"],binary.get("digest") or "-",runtime["browser_download_url"],runtime.get("digest") or "-"]))
')
IFS=$'\t' read -r TAG BIN_URL BIN_DIGEST RT_URL RT_DIGEST <<< "$SELECTION"
[[ "$TAG" =~ ^b[0-9]+$ && "$BIN_URL" == https://github.com/ggml-org/llama.cpp/releases/download/* && "$RT_URL" == https://github.com/ggml-org/llama.cpp/releases/download/* ]] || { echo "Unexpected source URL." >&2; exit 1; }
[[ "$BIN_DIGEST" =~ ^sha256:[a-fA-F0-9]{64}$ && "$RT_DIGEST" =~ ^sha256:[a-fA-F0-9]{64}$ ]] || {
    echo "Valid SHA256 digests are required for both archives; update aborted." >&2
    exit 1
}

echo "Installed: $CURRENT | Newest compatible: $TAG"
if (( ${TAG#b} <= ${CURRENT#b} )); then echo "No update required."; exit 0; fi
if [[ "$MODE" == --check ]]; then echo "To install it, run: $0 --apply"; exit 0; fi

command -v flock >/dev/null
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/llama-cuda-update-$UID.lock"
flock -n 9 || { echo "Another update is already running." >&2; exit 1; }

WORK=$(mktemp -d)
STAGE_OPT=
BACKUP=
STOPPED=0
SUCCESS=0
cleanup() {
    rc=$?
    trap - EXIT
    if (( STOPPED && ! SUCCESS )); then
        echo "Update failed; restoring the previous CUDA build." >&2
        systemctl --user stop "$SERVICE" || true
        if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then
            if [[ -d "$ROOT" ]]; then
                sudo mv -- "$ROOT" "$ROOT.failed-$TAG-$(date +%s)" || { echo "Automatic rollback failed; backup is at: $BACKUP" >&2; exit 1; }
            fi
            sudo mv -- "$BACKUP" "$ROOT" || { echo "Automatic rollback failed; backup is at: $BACKUP" >&2; exit 1; }
        fi
        systemctl --user reset-failed "$SERVICE" || true
        systemctl --user start "$SERVICE" || true
        if curl -fsS --max-time 5 --retry 8 --retry-delay 2 --retry-all-errors "$API/health" >/dev/null; then
            echo "Previous build is healthy again."
        else
            echo "Previous build was started, but its health check failed." >&2
        fi
    fi
    if [[ -n "$STAGE_OPT" && -d "$STAGE_OPT" ]]; then sudo rm -rf -- "$STAGE_OPT" || true; fi
    rm -rf -- "$WORK"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

download() {
    local url=$1 digest=$2 file=$3
    curl -fL --retry 3 "$url" -o "$file"
    printf '%s  %s\n' "${digest#sha256:}" "$file" | sha256sum -c -
}

download "$BIN_URL" "$BIN_DIGEST" "$WORK/cuda.tgz"
download "$RT_URL" "$RT_DIGEST" "$WORK/runtime.tgz"
tar -xzf "$WORK/cuda.tgz" -C "$WORK"
tar -xzf "$WORK/runtime.tgz" -C "$WORK"
STAGE="$WORK/llama-$TAG"
RT="$WORK/cudart-llama-$TAG-bin-ubuntu-cuda-12.8-x64"
[[ -x "$STAGE/llama-server" && -f "$STAGE/libggml-cuda.so" && -d "$RT" ]]
cp -a "$RT"/*.so* "$STAGE/"
printf '%s\n' "$TAG" > "$STAGE/.release-tag"

# Test dependencies and Pascal device detection before interrupting service.
DEPS=$(LD_LIBRARY_PATH="$STAGE" ldd "$STAGE/libggml-cuda.so")
printf '%s\n' "$DEPS"
if grep -q 'not found' <<< "$DEPS"; then echo "A CUDA library is missing." >&2; exit 1; fi
DEVICES=$(LD_LIBRARY_PATH="$STAGE" "$STAGE/llama-server" --list-devices 2>&1)
printf '%s\n' "$DEVICES"
grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo "MX150 was not detected." >&2; exit 1; }

# Stage on the same disk as /opt; files are root-owned and correctly labelled.
sudo -v
STAGE_OPT=$(sudo mktemp -d /opt/llama.cpp-cuda.new.XXXXXX)
sudo cp -a "$STAGE"/. "$STAGE_OPT/"
sudo chown -R root:root "$STAGE_OPT"
sudo chmod 755 "$STAGE_OPT"
sudo restorecon -RF "$STAGE_OPT"

# Never stop an active model request.
systemctl --user is-active --quiet "$SERVICE"
curl -fsS --max-time 5 "$API/slots" | python3 -c '
import json, sys
slots = json.load(sys.stdin)
if not isinstance(slots,list) or not slots or any(s.get("is_processing", True) for s in slots):
    sys.exit("Model is busy or its state could not be verified; try the update later.")
'

BACKUP="$ROOT.previous-$CURRENT-$(date +%Y%m%d-%H%M%S)"
[[ ! -e "$BACKUP" && ! -L "$BACKUP" ]] || { echo "Backup path already exists; update aborted." >&2; exit 1; }
STOPPED=1
systemctl --user stop "$SERVICE"
sudo mv -- "$ROOT" "$BACKUP"
sudo mv -- "$STAGE_OPT" "$ROOT"
STAGE_OPT=
sudo restorecon -RF "$ROOT"
systemctl --user reset-failed "$SERVICE" || true
systemctl --user start "$SERVICE"
curl -fsS --max-time 5 --retry 15 --retry-delay 2 --retry-all-errors "$API/health" >/dev/null

# A healthy endpoint alone is not sufficient: run actual generation.
curl -fsS --max-time 120 "$API/completion" \
    -H 'Content-Type: application/json' \
    -d '{"prompt":"Reply briefly: OK.","n_predict":4,"ignore_eos":true,"temperature":0,"cache_prompt":false}' |
    python3 -c 'import json,sys; r=json.load(sys.stdin); assert r.get("timings",{}).get("predicted_n",0)>0, "Model did not generate tokens"; print("Model response test passed.")'

SUCCESS=1
echo "CUDA updated: $CURRENT -> $TAG"
echo "Previous build backup: $BACKUP"
offer_cleanup
