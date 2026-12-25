# NVIDIA MX150 için llama.cpp CUDA Servis Yöneticisi

[English](README.md) | **Türkçe** · **Geliştirme · donanımda test edildi**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE) [![Tests](https://github.com/UZMCO/llama-cpp-cuda-mx150/actions/workflows/tests.yml/badge.svg)](https://github.com/UZMCO/llama-cpp-cuda-mx150/actions/workflows/tests.yml)

[Değişiklikler](CHANGELOG.md) · [Katkı](CONTRIBUTING.md) · [Güvenlik](SECURITY.md) · [Test sonuçları](TEST_RESULTS.md)

## Genel bakış

Bu proje Fedora 45 üzerinde doğrulanmış MX150 2 GB CUDA kurulumunu yeniden oluşturmak için hazırlanmıştır. NVIDIA 580.196.07 sürücüsüyle CUDA 12.8.2 runtime kullanır. CUDA 13 Toolkit, Pascal 6.1 için uygun derleme hedefi değildir.

- `install.sh`: Sistemi kontrol eder, yoksa doğrulanmış b13710 CUDA 12.8 paketini indirir, servis dosyasını ve güncelleme aracını kurar; onayla tam kaldırma yapabilir.
- `llama-server.service`: Türkçe açıklamalı, tek dosyada toplanmış systemd kullanıcı servisi.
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
chmod +x install.sh llama-cuda-update.sh
./install.sh --check
./install.sh --install
```

Mevcut bir çalışan CUDA kurulumunda ikili dosyalar korunur. Servis dosyası farklı ise değiştirmeden önce onay istenir ve önceki dosya `~/.local/share/llama-cpp-backups` altına yedeklenir. Mevcut etkin override dosyaları varsa kurulum durur; bunları incelemelisin. İlk model yüklenirken sağlık kontrolü hemen başarılı olmayabilir.

## Komutlar

```bash
~/.local/bin/llama-cuda-update --help
~/.local/bin/llama-cuda-update --check
~/.local/bin/llama-cuda-update --apply
~/.local/bin/llama-cuda-update --test
~/.local/bin/llama-cuda-update --self-update
```

- `--check`: Yalnızca yeni uyumlu sürüm var mı kontrol eder. Varsayılan komuttur.
- `--apply`: Resmi numaralı b... yayınları (GitHub'da pre-release olarak işaretlenebilir) arasından CUDA 12.8 x64 ve aynı sürüm runtime paketi olan en yeni yayını seçer. Yeni ikilileri ayrı dizinde doğrular, model boşta ise kısa süreli yalnızca llama-server'ı yeniden başlatır. Sağlık/yanıt başarısız olursa önceki sürüme geri döner.
- `--test`: Çalışan sunucu üzerinde 4096 giriş ve 64 çıkış tokenı, temperature 0 ve prompt cache kapalı olarak ölçüm yapar. Prompt/üretim hızı, süreler ve test sonrası VRAM/sıcaklığı gösterir.
- `--self-update`: Yalnızca `~/.local/bin/llama-cuda-update` dosyasını bu deponun `main` dalındaki sürümden yeniler. GitHub Contents API metadata’sını ve Git blob SHA’sını doğrular, `bash -n` çalıştırır ve dosyayı atomik olarak değiştirir. İndirilen kodu çalıştırmaz; CUDA, model veya servise dokunmaz. Başarısız olursa yüklü dosya korunur.
- `--uninstall`: Onaylı tam kaldırma (kaldırma bölümü).
- `--help`: Detaylı açıklamalar ve örnekler.

Komut satırı mesajları ve performans raporu İngilizcedir. Rapor etiketleri `Prompt speed`, `Generation speed`, `GPU temperature`, `VRAM used` ve `VRAM free` biçimindedir.

Yeni sürüm başarılıysa eski sürüm yedeği için `Remove this backup? [y/N]:` sorulur. Varsayılan Hayır. Yalnızca açık onay ile belirtilen yedek silinir.

## Yapılandırma

- GPU katmanı: 15; CPU üretim thread: 4; batch thread: 8.
- Context: 32768; batch: 512; ubatch: 256; tek slot.
- Flash Attention açık; K ve V cache q8_0; KV cache offload açık.
- CUDA0: MX150; multimodal projector kapalı; reasoning kapalı.
- Model: unsloth/Qwen3.5-4B-GGUF:Q4_K_M; API alias: qwen3.5-4b.
- API: 127.0.0.1:8080; dış ağa açılmaz.

## Performans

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
systemctl --user is-enabled llama-server.service
systemctl --user is-active llama-server.service
systemctl --user show llama-server.service -p ExecStart -p Environment --no-pager
curl -sS http://127.0.0.1:8080/health
watch -n 1 nvidia-smi
journalctl --user -u llama-server.service -n 50 --no-pager
```

`loginctl show-user "$USER" -p Linger` ile kullanıcı oturumu olmadan otomatik başlama durumunu kontrol et. Gerekliyse kullanıcı kendi tercihiyle `loginctl enable-linger "$USER"` çalıştırabilir.

## Kaldırma

```bash
./install.sh --uninstall
# Alternatif olarak kurulu güncelleme aracından:
# llama-cuda-update --uninstall
```

Sadece kaldırma için kullan. Silinecek yolları gösterir, `Proceed with full removal? [y/N]:` istemiyle onay ister. Varsayılan Hayır. Reddetme çıktısı `Removal cancelled. No files were deleted.` şeklindedir. Başka bir servis dosyasını değiştirme isteminde de `[y/N]` kullanılır. Eski `e`, `E`, `evet` ve `EVET` onay yanıtları kabul edilmeye devam eder. Onaylanırsa yalnızca bu paketin kullanıcı servisini durdurur ve otomatik başlatmayı kapatır, `/opt/llama.cpp-cuda` ile zaman damgalı eski/başarısız derlemelerini, güncelleme komutunu, bu paketin oluşturduğu zaman damgalı yedekleri ve varsayılan Hugging Face Qwen3.5-4B-GGUF model önbelleğini siler. Yedek klasöründeki diğer dosyalar ve `llama-server.service.d` altındaki özel ayarlar korunur. Aynı modeli başka bir uygulama kullanıyorsa yeniden indirmek gerekebilir. Başka modellerin önbelleği, NVIDIA sürücüsü ve diğer uygulamalar korunur. Model meşgulse veya servis kimliği doğrulanamazsa kaldırma işlemi durur. Özel model önbelleği konumları kullanıldıysa bunlar ayrıca kontrol edilmelidir. İndirilen kurulum arşivi ve açılmış kaynak klasörü otomatik silinmez.

## Testler

Donanım gerektirmeyen kontroller:

```bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
```

[TESTING.md](TESTING.md) ve [TEST_RESULTS.md](TEST_RESULTS.md) dosyalarına bak. Otomatik testler gerçek CUDA donanımı kullanmaz.

## İlgili projeler ve kaynaklar

- https://github.com/ggml-org/llama.cpp/releases/tag/b13710
- https://github.com/ggml-org/llama.cpp/releases
- https://huggingface.co/unsloth/Qwen3.5-4B-GGUF

Paketin kurulum komutları ve güncelleme/test akışı simülasyonda kontrol edilmiştir. CUDA ve servis performansı yukarıdaki gerçek Fedora ortamına aittir; yeni paketle sıfırdan kurulumun fiziksel GPU üzerinde doğrulanması kullanıcıya kalır.

- [Apple Silicon sürümü](https://github.com/UZMCO/llama-cpp-macos-service)

## Lisans

Bu projedeki scriptler, servis yapılandırması, testler ve belgeler
[MIT Lisansı](LICENSE) ile sunulur. Harici ikili dosyalar, CUDA kütüphaneleri
ve model ağırlıkları kendi lisanslarına tabidir.
