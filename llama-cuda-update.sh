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

if [[ "$MODE" == --uninstall ]]; then
    [[ $# -eq 1 && $EUID -ne 0 ]] || { echo 'Normal kullanıcıyla, tek seçenekle çalıştır.' >&2; exit 2; }
    uninstall
    exit $?
fi

if [[ "$MODE" == --help || "$MODE" == -h ]]; then
    cat <<'HELP'
llama.cpp CUDA 12.8 Güncelleme ve Test Aracı
ASUS X510 | NVIDIA GeForce MX150 (Pascal 6.1)

KULLANIM
  llama-cuda-update [SEÇENEK]
  Seçenek verilmezse --check çalışır.

KOMUTLAR
  --check
    Kurulu b... etiketini ve en yeni uyumlu resmi llama.cpp yayınını
    gösterir. Yalnızca CUDA 12.8 Linux x64 ve eşleşen runtime paketi
    bulunan yayınlar değerlendirilir. Dosya ve servis değiştirilmez.

  --apply
    Yeni sürümü ve runtime paketini indirir, yayımlanmış SHA256
    özetlerini, bağımlılıkları ve MX150 cihaz algılamasını kontrol eder.
    Model meşgulse güncellemez. Eski sürümü /opt altında yedekler,
    sadece llama-server.service servisini yeniden başlatır.
    Sağlık ve gerçek model yanıtı doğrulamasından biri başarısızsa
    eski sürümü geri yükler. Başarılıysa yedek temizliği için sorar.

  --test
    Mevcut çalışan sunucuyu durdurmadan performans testi yapar.
    4096 giriş / 64 üretim tokenı, temperature=0, prompt cache kapalı.
    Prompt ve üretim sürelerini, token/sn değerlerini, toplam süreyi,
    b13683 referansına göre yüzde farkını ve test sonrası GPU durumunu
    gösterir. Test eksik veya başarısızsa yedek temizliği yapılmaz.

  --uninstall
    Tam kaldırma: servis ve otomatik başlatma, CUDA derlemeleri,
    yedekler, güncelleme aracı ve Qwen3.5-4B model önbelleği.
    Silinecek yolları gösterir ve açık onay ister. Varsayılan Hayır.
    NVIDIA sürücüsü, diğer modeller ve uygulamalar korunur.

  --help, -h
    Bu yardım ekranını gösterir.

ÖRNEKLER
  llama-cuda-update --check
  llama-cuda-update --apply
  llama-cuda-update --test
  llama-cuda-update --uninstall

KURULUM VE GÜVENLİK
  Yürütülebilirler : /opt/llama.cpp-cuda
  Servis          : llama-server.service (systemd --user)
  API             : http://127.0.0.1:8080
  --check, --apply ve --test model ve servis ayarlarını değiştirmez.
  Aracı normal kullanıcıyla çalıştır; gerekli işlemler sudo ister.
  Eski derlemeler ve tam kaldırma yalnızca açık onayla silinir.
  Onay verilmezse yedek korunur.
HELP
    exit 0
fi

offer_cleanup() {
    local dir answer
    for dir in "$ROOT".previous-b*; do
        [[ -d "$dir" && ! -L "$dir" ]] || continue
        [[ "$dir" =~ ^/opt/llama\.cpp-cuda\.previous-b[0-9]+-[0-9]{8}-[0-9]{6}$ ]] || continue
        [[ -t 0 ]] || continue
        echo "Eski derleme: $dir"
        if read -r -p "Silinsin mi? [e/H]: " answer; then
            case "$answer" in
                e|E|evet|EVET|y|Y|yes)
                    sudo rm -rf -- "$dir" && echo "Eski derleme silindi."
                    ;;
                *) echo "Yedek korundu." ;;
            esac
        fi
    done
    return 0
}

if [[ $# -eq 1 && "$MODE" == --test ]]; then
    curl -fsS --max-time 5 "$API/health" >/dev/null
    curl -fsS --max-time 5 "$API/slots" | python3 -c 'import json,sys; slots=json.load(sys.stdin); sys.exit("Model meşgul.") if any(x.get("is_processing",True) for x in slots) else None'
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
    sys.exit('Test tamamlanmadı; yedek temizliği yapılmayacak.')
print('\n========== CUDA PERFORMANS TESTİ ==========')
print('Sürüm:', version.read_text().strip() if version.exists() else 'b13683')
print(f"Giriş tokenı       : {t['prompt_n']}")
print(f"Cache tokenı       : {t['cache_n']}")
print(f"Prompt süresi      : {t['prompt_ms']/1000:.2f} sn")
print(f"Prompt hızı        : {t['prompt_per_second']:.2f} t/s")
print(f"Üretilen token     : {t['predicted_n']}")
print(f"Üretim süresi      : {t['predicted_ms']/1000:.2f} sn")
print(f"Üretim hızı        : {t['predicted_per_second']:.2f} t/s")
print(f"Toplam süre        : {(t['prompt_ms']+t['predicted_ms'])/1000:.2f} sn")
print('--- b13683 referansı (aynı servis ayarlarıyla) ---')
print(f"Prompt farkı       : {(t['prompt_per_second']/105.604-1)*100:+.2f}%")
print(f"Üretim farkı       : {(t['predicted_per_second']/7.3255-1)*100:+.2f}%")
print('--- GPU durumu (test sonrası) ---')
BENCH
    nvidia-smi --query-gpu=name,temperature.gpu,memory.used,memory.free,utilization.gpu --format=csv,noheader,nounits |
        awk -F, '
        {
            for (i=1; i<=NF; i++) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i) }
            if (NR>1) print ""
            printf "GPU modeli         : %s\n", $1
            printf "GPU sıcaklığı      : %s °C\n", $2
            printf "Kullanılan VRAM    : %s MiB\n", $3
            printf "Boş VRAM           : %s MiB\n", $4
            printf "GPU kullanımı      : %s%%\n", $5
        }'
    offer_cleanup
    exit 0
fi

if [[ $# -gt 1 || ( "$MODE" != --check && "$MODE" != --apply ) ]]; then
    echo "Kullanım: $0 [--check|--apply|--test|--uninstall|--help]" >&2; exit 2
fi
if [[ $EUID == 0 ]]; then
    echo "Scripti sudo ile değil, normal kullanıcı olarak çalıştır." >&2; exit 2
fi
[[ -x "$ROOT/llama-server" ]] || { echo "Mevcut CUDA kurulumu bulunamadı: $ROOT" >&2; exit 1; }

# First installation is the verified b13683 build. Later upgrades write a marker.
CURRENT=$(cat "$ROOT/.release-tag" 2>/dev/null || printf '%s\n' b13683)
[[ "$CURRENT" =~ ^b[0-9]+$ ]] || { echo "Geçersiz sürüm etiketi." >&2; exit 1; }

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
    sys.exit("Uyumlu CUDA 12.8 paketi bulunamadı.")
_,tag,binary,runtime = max(candidates,key=lambda x:x[0])
print("\t".join([tag,binary["browser_download_url"],binary.get("digest") or "-",runtime["browser_download_url"],runtime.get("digest") or "-"]))
')
IFS=$'\t' read -r TAG BIN_URL BIN_DIGEST RT_URL RT_DIGEST <<< "$SELECTION"
[[ "$TAG" =~ ^b[0-9]+$ && "$BIN_URL" == https://github.com/ggml-org/llama.cpp/releases/download/* && "$RT_URL" == https://github.com/ggml-org/llama.cpp/releases/download/* ]] || { echo "Beklenmeyen kaynak." >&2; exit 1; }

echo "Kurulu: $CURRENT | Uyumlu en yeni: $TAG"
if (( ${TAG#b} <= ${CURRENT#b} )); then echo "Güncelleme gerekmiyor."; exit 0; fi
if [[ "$MODE" == --check ]]; then echo "Kurmak için: $0 --apply"; exit 0; fi

command -v flock >/dev/null
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/llama-cuda-update-$UID.lock"
flock -n 9 || { echo "Başka bir güncelleme çalışıyor." >&2; exit 1; }

WORK=$(mktemp -d)
STAGE_OPT=
BACKUP=
STOPPED=0
SUCCESS=0
cleanup() {
    rc=$?
    trap - EXIT
    if (( STOPPED && ! SUCCESS )); then
        echo "Güncelleme başarısız; önceki CUDA sürümü geri yükleniyor." >&2
        systemctl --user stop "$SERVICE" || true
        if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then
            if [[ -d "$ROOT" ]]; then
                sudo mv -- "$ROOT" "$ROOT.failed-$TAG-$(date +%s)" || { echo "Otomatik geri dönüş başarısız: $BACKUP" >&2; exit 1; }
            fi
            sudo mv -- "$BACKUP" "$ROOT" || { echo "Otomatik geri dönüş başarısız: $BACKUP" >&2; exit 1; }
        fi
        systemctl --user reset-failed "$SERVICE" || true
        systemctl --user start "$SERVICE" || true
        if curl -fsS --max-time 5 --retry 8 --retry-delay 2 --retry-all-errors "$API/health" >/dev/null; then
            echo "Önceki sürüm tekrar sağlıklı."
        else
            echo "Önceki sürüm başlatıldı fakat sağlık kontrolü başarısız." >&2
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
    if [[ "$digest" =~ ^sha256:[a-fA-F0-9]{64}$ ]]; then
        printf '%s  %s\n' "${digest#sha256:}" "$file" | sha256sum -c -
    else
        echo "GitHub bu dosya için SHA256 özeti yayımlamamış; HTTPS kaynağı kullanıldı."
    fi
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
if grep -q 'not found' <<< "$DEPS"; then echo "Eksik CUDA kütüphanesi." >&2; exit 1; fi
DEVICES=$(LD_LIBRARY_PATH="$STAGE" "$STAGE/llama-server" --list-devices 2>&1)
printf '%s\n' "$DEVICES"
grep -Eq 'CUDA0:.*MX150' <<< "$DEVICES" || { echo "MX150 tanınmadı." >&2; exit 1; }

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
    sys.exit("Model meşgul veya durum doğrulanamadı; güncellemeyi daha sonra çalıştır.")
'

BACKUP="$ROOT.previous-$CURRENT-$(date +%Y%m%d-%H%M%S)"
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
curl -fsS --max-time 120 "$API/v1/chat/completions" \
    -H 'Content-Type: application/json' \
    -d '{"model":"qwen3.5-4b","messages":[{"role":"user","content":"Sadece OK yaz."}],"max_tokens":8,"temperature":0}' |
    python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["choices"][0]["message"].get("content"), "Model boş yanıt verdi"; print("Model yanıt testi başarılı.")'

SUCCESS=1
echo "CUDA güncellendi: $CURRENT -> $TAG"
echo "Önceki sürüm: $BACKUP"
offer_cleanup
