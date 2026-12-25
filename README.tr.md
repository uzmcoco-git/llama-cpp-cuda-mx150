# llama.cpp MX150 Yöneticisi

[English](README.md) | **Türkçe** · **Yönetici v0.3.0 · ön sürüm adayı · orijinal CUDA kurulumu donanımda test edildi**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE) [![Tests](https://github.com/uzmcoco-git/llama-cpp-cuda-mx150/actions/workflows/tests.yml/badge.svg)](https://github.com/uzmcoco-git/llama-cpp-cuda-mx150/actions/workflows/tests.yml)

[Değişiklikler](CHANGELOG.md) · [Katkı](CONTRIBUTING.md) · [Güvenlik](SECURITY.md) · [Test sonuçları](TEST_RESULTS.md)

## Genel bakış

Bu proje Fedora 45 üzerinde doğrulanmış MX150 2 GB CUDA kurulumunu yeniden oluşturmak için hazırlanmıştır. NVIDIA 580.196.07 sürücüsüyle CUDA 12.8.2 runtime kullanır. CUDA 13 Toolkit, Pascal 6.1 için uygun derleme hedefi değildir.

- `llama-mx150-manager`: MX150 için yeni sade komut; mevcut kurulum koruma, model ve ayar yönetimi, servis ve test. Yeni yönetici simülasyon testlerinden geçti; gerçek donanım testi bekliyor.
- `install.sh`: Sistemi kontrol eder, yoksa doğrulanmış b13710 CUDA 12.8 paketini indirir, servis dosyasını ve güncelleme aracını kurar; onayla tam kaldırma yapabilir.
- `llama-server.service`: İngilizce açıklamalı, tek dosyada toplanmış systemd kullanıcı servisi.
- `llama-cuda-update.sh`: Kurulumdan sonra `~/.local/bin/llama-cuda-update` adıyla kullanılacak kontrol, güncelleme, test ve yardım aracı.
- `README.tr.md`: Bu belge; ölçümler ve kurtarma adımları.

Proje **çevrimiçi kurulum paketidir**. Büyük CUDA arşivleri ve model ağırlıkları içine konmadı. İlk kurulumda yaklaşık 800 MB CUDA paketleri, model bulunmuyorsa yaklaşık 2,74 GB model indirilir. Mevcut CUDA kurulumunu ve model önbelleğini tekrar indirmez.

## Gereksinimler

- Linux x86_64, Fedora (test edilen sürüm Fedora 45).
- NVIDIA GeForce MX150, çalışır durumdaki 580 serisi sürücü ve `nvidia-smi`.
- `curl`, `python3`, `tar`, `sha256sum`, `systemctl`, `sudo`, `flock` gibi normal Fedora araçları.
- Yaklaşık 5–10 GB boş disk alanı (kurulum arşivleri, model, yedekler için).
- İnternet bağlantısı yalnızca ilk indirme ve sürüm kontrolü/güncelleme için gerekir. `-hf` kullanılan mevcut servis bağlantı kurmayı deneyebilir; indirilmiş model önbelleği korunur.

Bu paket yalnızca llama.cpp CUDA sunucusunu, kullanıcı servisini ve güncelleme aracını kurar. Başka bir yapay zekâ asistanı veya Node.js gerekmez. NVIDIA sürücüsü ve CUDA Toolkit değiştirilmez. CUDA Toolkit/GCC yeniden kurmak gerekmez.

## Hızlı başlangıç

Repo klasöründe, Fedora terminalinde:

```bash
python3 ./llama-mx150-manager --install
export PATH="$HOME/.local/bin:$PATH"
llama-mx150-manager --status
```

Mevcut doğrulanmış MX150 kurulumunda yalnızca yönetici ve eski yardımcı komutlar kurulur/güncellenir; servis, model, parametreler, CUDA derlemesi ve otomatik başlatma ayarı değiştirilmez. Özel servis override dosyaları varsa yönetici üzerine yazmaz. İlk kurulumda eski kurucu doğrulanmış b13710 paketini kurar. `./install.sh` ve `llama-cuda-update` kullanımda kalır.

## Komutlar

| Kategori | Komut | İşlev |
|---|---|---|
| Kurulum | `--install`, `--uninstall` | Kurulum/mevcut kurulumu koruyarak geçiş, onaylı kaldırma. |
| Servis | `--start`, `--stop`, `--restart` | Servisi şimdi başlat/durdur/boşta yeniden başlat; otomatik başlatma değişmez. |
| Servis | `--enable`, `--disable` | Otomatik başlatmayı aç/kapat; mevcut servis durumunu değiştirmez. |
| Servis | `--status` | Model, servis, build, runtime, VRAM, sıcaklık ve API sağlığı. |
| Modeller | `--set-model [MODEL]` | Menü veya `OWNER/REPO:QUANT` ile seçim; mevcut API takma adı korunur. |
| Parametreler ve yapılandırma | `--get-params`, `--set-params KEY=VALUE ...`, `--reset-params` | Parametreleri gör/değiştir veya test edilen varsayılanlara dön. |
| Bakım ve tanılama | `--check`, `--update` | En yeni uygun resmi CUDA 12.8 paketinin kontrolü/güncellemesi. Güncellemeden önce servis açık ve boşta olmalı. |
| Bakım ve tanılama | `--self-update` | Sabit Git commitinden yönetici ve yardımcıları güncelle; blob SHA ve sözdizimi kontrolü, yeni kodu çalıştırma yok. |
| Bakım ve tanılama | `--rollback` | Son yönetilen model/parametre ayarına veya saklanan CUDA derlemesine dönüş. |
| Bakım ve tanılama | `--test` | Gerçek üretim ölçümü ve doğrulanmış eşleşen eski testle otomatik karşılaştırma. |
| Bakım ve tanılama | `--logs`, `--version` | Kayıtlar ve sürüm. |
| Seçenekler | `--help`, `--dry-run` | Gruplanmış yardım; dosya değişikliği, indirme veya servis işlemi yapmadan önizleme. |

Her çalıştırmada yalnızca tek bir komut kullan. v0.3.0 itibarıyla güncelleme için yalnızca `--update` kullanılabilir; yöneticinin yinelenen `--apply` seçeneği kaldırıldı. Ayrı eski güncelleyicinin iç arayüzü değişmedi. Servis, model, parametre ve performans testi davranışı aynen korundu.


PATH'te yoksa `~/.local/bin/llama-mx150-manager` kullan. Eski `llama-cuda-update` komutu korunur; aynı anda işlem yapma. Yönetici güncellemesinde eski CUDA paketi geri dönüş için saklanır. Eski komutla güncelleme/test sonrası eski paketleri silmeden önce onay istenir.

## Yapılandırma

- GPU katmanı: 15; CPU üretim thread: 4; batch thread: 8.
- Context: 32768; batch: 512; ubatch: 256; tek slot.
- Flash Attention açık; K ve V cache q8_0; KV cache offload açık.
- CUDA0: MX150; multimodal projector kapalı; reasoning kapalı.
- Model: unsloth/Qwen3.5-4B-GGUF:Q4_K_M; API alias: qwen3.5-4b.
- API: 127.0.0.1:8080; dış ağa açılmaz.

```bash
llama-mx150-manager --get-params
llama-mx150-manager --set-params gpu_layers=15 context=16384 threads=4 batch_threads=8 batch=512 ubatch=256
llama-mx150-manager --reset-params
llama-mx150-manager --set-model
```

Desteklenen ayarlar: `gpu_layers`, `threads`, `batch_threads`, `context`, `batch`, `ubatch`, `flash_attn`, `cache_k`, `cache_v`, `reasoning`, `kv_offload`. Bağlam 2 GB hedef donanım için en fazla 32K. Aktif ve boşta serviste gerçek üretim ve sağlık testi yapılır; hata olursa eski servis dosyası geri yüklenir. Durdurulan servis durdurulmuş kalır ve sonraki başlatmada doğrulanır. Model değişiminde aynı ayarların VRAM'e sığması garantisi yoktur. Model llama.cpp'nin Hugging Face önbelleği üzerinden indirilir; istemci takma adı değişmez.

Yönetici: `~/.local/bin/llama-mx150-manager`; geçmiş, geri dönüş ve yardımcı dosyalar: `~/.local/share/llama-mx150-manager/`. Mevcut `/opt/llama.cpp-cuda` ve `llama-server.service` korunur.

## Performans

`llama-mx150-manager --test` komutunu boşta çalıştır. 4096 girişe kadar (bağlam küçükse azaltılır) ve 64 çıkış tokenı ölçülür. Aynı doğrulanmış GGUF SHA-256, model, ayarlar ve token sayılarıyla gerçek eski ölçüm karşılaştırılır; upstream build farklı olabilir. İlk testte veya doğrulanmış eşleşme yoksa referans gösterilmez.

**Orijinal MX150 kurulumu üzerinde gerçek ölçümler:**

| llama-bench b13683 | CUDA | Vulkan |
|---|---:|---:|
| 512 giriş token/sn | 114,89 | 54,78 |
| 4096 giriş token/sn | 106,58 | 49,64 |
| 64 çıkış token/sn | 9,50 | 9,14 |

Aynı model, 15 GPU katmanı ve aynı llama.cpp build kullanıldı. CUDA uzun girişte 2,15 kat hızlıydı.

| Gerçek servis 4K testi | b13683 | b13710 |
|---|---:|---:|
| Giriş token/sn | 105,60 | 104,41 |
| 64 çıkış token/sn (4K bağlam sonrası) | 7,33 | 7,24 |
| Toplam süre | 47,39 sn | 47,93 sn |

İkinci b13710 servis ölçümü: 104,68 giriş ve 7,10 üretim t/s, toplam 48,01 sn. GPU test sonunda 86°C gösterdi. Uzun arka arkaya ölçümler arasında soğumaya izin ver. Yaklaşık %1 prompt farkı tek koşuda anlamlı bir değişiklik olarak değerlendirilmedi. 17 GPU katmanı 32K bağlamda bellek hatası verdi. 16 GPU katmanı ve ubatch 128 ile 31 MiB boş VRAM kaldı ve prompt testi daha yavaştı. KV cache'i RAM'e almak 296 MiB VRAM açmış fakat üretimi yavaşlatmıştı. Bu nedenle 15 katman, ubatch 256 ve GPU KV cache seçildi.

## Yerel API ve istemciler

Sunucu başka bir yazılıma ihtiyaç duymadan çalışır. Yerel OpenAI uyumlu API adresi `http://127.0.0.1:8080/v1`, model adı `qwen3.5-4b`.

Örnek sohbet isteği:

```bash
curl -fsS http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.5-4b","messages":[{"role":"user","content":"Merhaba!"}],"max_tokens":64}'
```

Başka bir bilgisayardan erişim gerekiyorsa sunucuyu dış ağa açmak yerine yetkili bir SSH tüneli kullanabilirsin. Sunucu varsayılan olarak yalnızca localhost'ta dinler.

## Sorun giderme

```bash
llama-mx150-manager --status
llama-mx150-manager --logs
llama-mx150-manager --rollback
```

`--enable`/`--disable` otomatik başlangıcı; `--start`/`--stop` mevcut çalışma durumunu yönetir. Oturum olmadan çalışmasını istiyorsan kendi tercihinle lingering aç. Özel systemd override dosyaları varsa yönetici değişiklik yapmaz. Eski doğrudan güncelleyici yedeği sildiyse ikili dosya geri dönüşü mümkün olmaz.

## Kaldırma

```bash
llama-mx150-manager --uninstall --dry-run
llama-mx150-manager --uninstall
```

Silinecek yollar gösterilir ve açık onay istenir; varsayılan Hayır. Yönetilen servis, CUDA derlemeleri, zaman damgalı paket yedekleri, iki yönetici/güncelleyici komutu, yönetici dosyaları ve varsayılan Qwen3.5-4B Hugging Face önbelleği kaldırılır. Başka modeller, özel override dosyaları, sürücüler ve uygulamalar korunur. Varsayılan modeli başka uygulama kullanıyorsa yeniden indirmek gerekebilir. Eski `./install.sh --uninstall` ve `llama-cuda-update --uninstall` komutları da yönetici dosyalarını kaldırır.

## Testler

Donanım gerektirmeyen kontroller:

```bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
python3 -m unittest discover -s tests -p 'test_mx150_manager.py' -v
python3 -m py_compile llama-mx150-manager
```

[TESTING.md](TESTING.md) ve [TEST_RESULTS.md](TEST_RESULTS.md) dosyalarına bak. Otomatik testler gerçek CUDA donanımı kullanmaz.

## İlgili projeler ve kaynaklar

- https://github.com/ggml-org/llama.cpp/releases/tag/b13710
- https://github.com/ggml-org/llama.cpp/releases
- https://huggingface.co/unsloth/Qwen3.5-4B-GGUF

Paketin kurulum komutları ve güncelleme/test akışı simülasyonda kontrol edilmiştir. CUDA ve servis performansı yukarıdaki gerçek Fedora ortamına aittir; yeni paketle sıfırdan kurulumun fiziksel GPU üzerinde doğrulanması kullanıcıya kalır.

- [Genel Linux Yöneticisi (birden fazla GPU ve Vulkan)](https://github.com/uzmcoco-git/llama-cpp-linux-manager)
- [Apple Silicon Yöneticisi](https://github.com/uzmcoco-git/llama-cpp-macos-manager)

## Lisans

Bu projedeki scriptler, servis yapılandırması, testler ve belgeler
[MIT Lisansı](LICENSE) ile sunulur. Harici ikili dosyalar, CUDA kütüphaneleri
ve model ağırlıkları kendi lisanslarına tabidir.
