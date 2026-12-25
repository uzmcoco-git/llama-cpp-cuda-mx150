# Test results / Test sonuçları

## Hardware — 2026-12-25

ASUS X510, Intel i7-8550U, 16 GB RAM, NVIDIA MX150 2 GB, Fedora 45, driver 580.196.07. Qwen3.5-4B Q4_K_M, 15 GPU layers. Same build b13683 for CUDA/Vulkan comparison.

| Test | CUDA | Vulkan |
|---|---:|---:|
| pp512 (tokens/s) | 114.89 | 54.78 |
| pp4096 (tokens/s) | 106.58 | 49.64 |
| tg64 (tokens/s) | 9.50 | 9.14 |

HTTP server benchmark, 4096 uncached input / 64 output tokens: b13683 105.60 / 7.33 t/s; b13710 104.41 / 7.24 t/s. Repeat b13710: 104.68 / 7.10 t/s, 48.01 s. GPU reached 86 °C.

Single-machine observations, not guarantees. Full fresh-install testing on other machines is pending.

## Automated — 2026-12-25

Bash syntax checks and all three isolated test scripts passed after isolating the regression test's XDG runtime directory. No GPU or real service was used for these automated tests. See [CI](https://github.com/uzmcoco-git/llama-cpp-cuda-mx150/actions) for ongoing runs.

Türkçe: Donanım ölçümleri gerçek ASUS X510 sistemine aittir. Otomatik testler simülasyondur.

## MX150 manager v0.1.0 candidate — 2026-12-25

- 30 new isolated manager tests passed: factory defaults, dedicated MX150 hardware gate, install/adoption preserving existing service, parameters, stopped-state preservation, model change, failure recovery, settings/build rollback, independent startup/enable state, port/override safeguards, benchmark comparison, integrity-checked self-update and dry run.
- All three original mock test scripts passed again, including uninstall paths for the new manager.
- Python compilation and CLI dry run passed.
- Actual `systemd-analyze --user verify` passed for the factory and a customized service using temporary paths/runtime directory.
- No actual MX150 is available in this development environment. Real model inference, service lifecycle, self-update from public repository, and rollback on the MX150 are pending. The historical hardware timings above belong to the original tested setup, not this candidate.

Türkçe: Yeni yönetici 30 otomatik testten ve eski üç test dosyasından başarıyla geçti. Gerçek MX150 üzerinde yeni yönetici henüz denenmedi.

## MX150 manager v0.3.0 candidate — 2026-12-25

- 33 isolated manager tests and all three original mock test scripts passed.
- New subprocess CLI tests cover grouped help and concise usage; rejection of `--apply`, `--compare`, `--list-models`, `--set-context`, `--idle-timeout` and `--disk-usage`; and one-command-per-invocation validation across help groups. Only `--apply` previously existed as a manager alias.
- Bash syntax, Python compilation, CLI version and dry-run checks passed.
- Existing legacy helper files and systemd service template are unchanged. No real service operations or GPU inference were performed; physical MX150 testing remains pending.

Türkçe: 33 yönetici testi ve üç eski simülasyon test dosyası başarılı. Gruplanmış yardım ve kaldırılan seçenekler doğrulandı. Gerçek MX150 donanımı ve servis işlemleri henüz test edilmedi.
