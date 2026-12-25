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

Bash syntax checks and all three isolated test scripts passed after isolating the regression test's XDG runtime directory. No GPU or real service was used for these automated tests. See [CI](https://github.com/UZMCO/llama-cpp-cuda-mx150/actions) for ongoing runs.

Türkçe: Donanım ölçümleri gerçek ASUS X510 sistemine aittir. Otomatik testler simülasyondur.
