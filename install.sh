#!/usr/bin/env bash
# ASUS X510 / MX150 — CUDA 12.8 kurulumu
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
    command -v flock >/dev/null || { echo 'flock gerekli.' >&2; exit 1; }
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/llama-cuda-update-$UID.lock"
    flock -n 9 || { echo 'Başka bir kurulum veya güncelleme çalışıyor.' >&2; exit 1; }
}

uninstall() {
    local d answer state fragment effective
    local -a system_paths=() user_paths=()
    local backup_dir="$HOME/.local/share/llama-cpp-backups"
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/huggingface/hub"
    local model="models--unsloth--Qwen3.5-4B-GGUF"

    for cmd in systemctl sudo flock curl python3; do
        command -v "$cmd" >/dev/null || { echo "Eksik komut: $cmd" >&2; return 1; }
    done
    lock_installation
    # Never remove a different installation using the same service name.
    state=$(systemctl --user show "$UNIT" -p LoadState --value) || {
        [[ "$state" == not-found ]] || { echo 'Kullanıcı servis yöneticisine erişilemedi.' >&2; return 1; }
    }
    case "$state" in
        loaded)
            fragment=$(systemctl --user show "$UNIT" -p FragmentPath --value)
            effective=$(systemctl --user show "$UNIT" -p ExecStart --value)
            if [[ "$fragment" != "$UNITDIR/$UNIT" || "$effective" != *"$ROOT/llama-server"* ]]; then
                echo 'Bu isimde başka bir servis mevcut; kaldırma yapılmadı.' >&2
                return 1
            fi
            ;;
        not-found) ;;
        *) echo "Servis durumu doğrulanamadı: $state" >&2; return 1 ;;
    esac
    if [[ -e "$UNITDIR/$UNIT" || -L "$UNITDIR/$UNIT" ]]; then
        if ! grep -Fq "$ROOT/llama-server" "$UNITDIR/$UNIT"; then
            echo 'Servis dosyası bu pakete ait değil; kaldırma yapılmadı.' >&2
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

    echo '========== TAM KALDIRMA =========='
    echo 'Sunucu durdurulacak, otomatik başlatma kapatılacak.'
    echo 'Silinecek paket dosyaları ve model önbelleği:'
    if (( ${#system_paths[@]} + ${#user_paths[@]} )); then
        printf '  %s\n' "${system_paths[@]}" "${user_paths[@]}"
    else
        echo '  (Dosya bulunamadı.)'
    fi
    echo 'Modeli başka bir uygulama da kullanıyorsa yeniden indirmesi gerekebilir.'
    echo 'NVIDIA sürücüsü, diğer modeller, başka uygulamalar ve kullanıcı ayarları korunur.'
    if ! read -r -p 'Tam kaldırma yapılsın mı? [e/H]: ' answer ||
        [[ ! "$answer" =~ ^(e|E|evet|EVET|y|Y|yes)$ ]]; then
        echo 'Kaldırma iptal edildi. Hiçbir dosya silinmedi.'
        return 0
    fi
    # Refuse to interrupt a confirmed active inference; require idle slots.
    if systemctl --user is-active --quiet "$UNIT"; then
        curl -fsS --max-time 5 "$API/slots" | python3 -c '
import json,sys
s=json.load(sys.stdin)
if not isinstance(s,list) or not s or any(x.get("is_processing",True) for x in s):
    sys.exit("Model meşgul veya durum doğrulanamadı; kaldırma yapılmadı.")
'
    fi
    if (( ${#system_paths[@]} )); then sudo -v; fi
    if [[ "$state" == loaded ]]; then
        systemctl --user disable --now "$UNIT"
        local active
        active=$(systemctl --user show "$UNIT" -p ActiveState --value)
        [[ "$active" == inactive || "$active" == failed ]] || {
            echo 'Servis durdurulamadı; dosyalar silinmedi.' >&2; return 1;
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
            [[ ! -e "$d" && ! -L "$d" ]] || { echo "Silinemedi: $d" >&2; return 1; }
        done
    fi
    rmdir "$backup_dir" 2>/dev/null || true
    if [[ -d "$UNITDIR/$UNIT.d" ]]; then
        echo "Özel servis ayarları korundu: $UNITDIR/$UNIT.d"
    fi
    echo 'llama.cpp CUDA kurulumu, model önbelleği ve paket yedekleri kaldırıldı.'
    echo 'Kurulum arşivi ve çıkarılan paket klasörü elle silinebilir.'
}

case "$MODE" in
 --help|-h)
    cat <<'HELP'
Kullanım: ./install.sh [--check|--install|--uninstall|--help]
  --check    Gerekli komutları, MX150'yi ve mevcut kurulumu kontrol eder.
             Dosya yazmaz veya servis başlatmaz.
  --install  Eksik CUDA paketini resmi b13710 yayınından indirir,
             doğrular; servis ve güncelleme komutunu kurar.
             Mevcut çalışan CUDA paketini değiştirmez.
             Farklı bir servis dosyasını değiştirmeden önce onay sorar.
  --uninstall Tam kaldırma: servis, CUDA paketleri, güncelleme aracı,
              paket yedekleri ve Qwen3.5-4B model önbelleği.
              Önce silinecek dosyaları gösterir, açık onay ister.
Varsayılan: --check
NVIDIA sürücüsünü ve mevcut modeli değiştirmez.
HELP
    exit 0 ;;
 --check|--install|--uninstall) ;;
 *) echo 'Geçersiz seçenek. ./install.sh --help' >&2; exit 2 ;;
esac
[[ $# -le 1 && $EUID -ne 0 ]] || { echo 'Normal kullanıcıyla çalıştır.' >&2; exit 2; }
[[ $(uname -m) == x86_64 ]] || { echo 'Bu paket Linux x86_64 içindir.' >&2; exit 1; }
if [[ "$MODE" == --uninstall ]]; then
    uninstall
    exit $?
fi
for cmd in curl python3 tar sha256sum systemctl nvidia-smi ldd sudo install flock; do
    command -v "$cmd" >/dev/null || { echo "Eksik komut: $cmd" >&2; exit 1; }
done
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv
nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'MX150' || { echo 'MX150 bulunamadı; bu donanım için test edilmedi.' >&2; exit 1; }
echo "CUDA hedefi: $ROOT"
echo "İlk kurulum için test edilmiş paket: $TAG"
if [[ -x "$ROOT/llama-server" ]]; then
    echo 'Mevcut CUDA kurulumu bulundu; korunacak.'
    LD_LIBRARY_PATH="$ROOT" "$ROOT/llama-server" --version
else
    [[ ! -e "$ROOT" ]] || { echo "Hedef dizin var fakat kurulum eksik: $ROOT" >&2; exit 1; }
    echo 'CUDA kurulumu yok; --install ile resmi paket indirilecek.'
fi
if [[ "$MODE" == --check ]]; then exit 0; fi
lock_installation

# Refuse to overwrite active drop-ins. They may have custom parameters.
if [[ -d "$UNITDIR/$UNIT.d" ]] && compgen -G "$UNITDIR/$UNIT.d/*.conf" >/dev/null; then
    echo "Aktif özel servis ayarları var: $UNITDIR/$UNIT.d" >&2
    echo 'Mevcut override dosyalarını incelemeden kurulum yapılmadı.' >&2; exit 1
fi
CHANGED=1
if [[ -f "$UNITDIR/$UNIT" ]]; then
    if cmp -s "$UNITDIR/$UNIT" "$DIR/$UNIT"; then CHANGED=0
    else
        echo "Mevcut $UNIT dosyası farklı."
        if ! read -r -p 'Yedekleyip paketteki 15 katman/32K ayarlarıyla değiştirilsin mi? [e/H]: ' ans || [[ ! "$ans" =~ ^(e|E|evet|EVET|y|Y|yes)$ ]]; then
            echo 'Kurulum iptal edildi; ayarlar değişmedi.'; exit 0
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
if r.get("tag_name")!=tag: sys.exit("Beklenen yayın bulunamadı.")
a={x["name"]:x for x in r.get("assets",[])}
for name in (f"llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz", f"cudart-llama-{tag}-bin-ubuntu-cuda-12.8-x64.tar.gz"):
    x=a.get(name)
    if not x or not re.fullmatch(r"sha256:[0-9a-fA-F]{64}",x.get("digest") or ""):
        sys.exit("Resmi SHA256 özeti bulunamadı.")
    if x["browser_download_url"] != f"https://github.com/ggml-org/llama.cpp/releases/download/{tag}/{name}":
        sys.exit("Beklenmeyen indirme adresi.")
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
    ! grep -q 'not found' <<< "$DEPS" || { echo 'Eksik CUDA kütüphanesi.' >&2; exit 1; }
    DEVICES=$(LD_LIBRARY_PATH="$STAGE" "$STAGE/llama-server" --list-devices 2>&1)
    printf '%s\n' "$DEVICES"
    grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo 'MX150 tanınmadı.' >&2; exit 1; }
    sudo -v
    STAGE_OPT=$(sudo mktemp -d /opt/llama.cpp-cuda.new.XXXXXX)
    sudo cp -a "$STAGE"/. "$STAGE_OPT/"
    sudo chown -R root:root "$STAGE_OPT"
    sudo chmod 755 "$STAGE_OPT"
    if command -v restorecon >/dev/null; then sudo restorecon -RF "$STAGE_OPT"; fi
    [[ ! -e "$ROOT" ]] || { echo 'Hedef bu sırada oluşturulmuş; değiştirilmedi.' >&2; exit 1; }
    sudo mv -- "$STAGE_OPT" "$ROOT"
    STAGE_OPT=
    if command -v restorecon >/dev/null; then sudo restorecon -RF "$ROOT"; fi
fi

# Validate even an existing installation; do not overwrite it.
DEVICES=$(LD_LIBRARY_PATH="$ROOT" "$ROOT/llama-server" --list-devices 2>&1)
printf '%s\n' "$DEVICES"
grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo 'Mevcut CUDA paketi MX150 tanımadı.' >&2; exit 1; }

ACTIVE=0
if systemctl --user is-active --quiet "$UNIT"; then
    ACTIVE=1
    if (( CHANGED )); then
        curl -fsS --max-time 5 "$API/slots" | python3 -c '
import json,sys
s=json.load(sys.stdin)
if not isinstance(s,list) or not s or any(x.get("is_processing",True) for x in s):
    sys.exit("Model meşgul veya durum doğrulanamadı.")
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
    if [[ -n "$UNITBACKUP" ]]; then
        echo 'Önceki servis dosyası geri yükleniyor.' >&2
        systemctl --user stop "$UNIT" || true
        cp -a "$UNITBACKUP" "$UNITDIR/$UNIT"
        systemctl --user daemon-reload
        if (( ACTIVE )); then
            systemctl --user restart "$UNIT" || true
        fi
    else
        echo 'İlk kurulum geri alınıyor.' >&2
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
echo "Model ilk kez indiriliyorsa biraz sürebilir."
for i in $(seq 1 60); do
    if curl -fsS --max-time 3 "$API/health" >/dev/null 2>&1; then
        echo 'CUDA servisi sağlıklı.'
        echo 'Güncelleme aracı: ~/.local/bin/llama-cuda-update --help'
        exit 0
    fi
    sleep 5
done
if (( CHANGED )); then
    restore_unit
fi
echo 'Servis bu sürede hazır olmadı. İlk kurulumda model indiriliyor olabilir.' >&2
echo "Kontrol: journalctl --user -u $UNIT -n 50 --no-pager" >&2
if [[ -n "$UNITBACKUP" ]]; then echo "Önceki servis yedeği: $UNITBACKUP" >&2; fi
exit 1
