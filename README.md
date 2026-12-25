# llama.cpp MX150 Manager

**English** | [Türkçe](README.tr.md) · **Manager v0.3.0 · pre-release candidate · original CUDA setup hardware-tested**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE) [![Tests](https://github.com/uzmcoco-git/llama-cpp-cuda-mx150/actions/workflows/tests.yml/badge.svg)](https://github.com/uzmcoco-git/llama-cpp-cuda-mx150/actions/workflows/tests.yml)

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Test results](TEST_RESULTS.md)

## Overview

A standalone llama.cpp setup for the **NVIDIA GeForce MX150 (Pascal, compute capability 6.1, 2 GB VRAM)** on Fedora Linux. It uses official prebuilt CUDA 12.8 packages and a tuned hybrid CPU/GPU configuration, avoiding a local CUDA Toolkit or source compilation.

Older Pascal GPUs cannot be targeted by CUDA 13 Toolkit builds. The official llama.cpp Linux CUDA 12.8 build still works on the MX150 and processes long prompts substantially faster than the Vulkan backend on the tested laptop.

The project downloads official release assets, not modified binaries. It provides an installer, systemd user service, updater, repeatable benchmark, and confirmation-based uninstaller. No third-party AI agent or Node.js is required.

> Independent community setup, not an official llama.cpp or NVIDIA project. Command-line output and service comments are in English. The original CUDA setup was tested on MX150; the new manager has isolated regression tests, with real hardware validation pending. Results are from one laptop, not a universal performance guarantee.

## Requirements

- Fedora Linux x86_64 (tested on Fedora 45).
- Working MX150 NVIDIA driver (tested with 580.196.07).
- Bash, systemd user services, curl, Python 3, tar, sha256sum, sudo, flock, awk and normal GNU utilities.
- Internet connection for initial downloads and release checks; 5–10 GB of free disk space.

The installer downloads approximately 800 MB of CUDA packages and the 2.74 GB model if it is not already cached. The NVIDIA driver is not installed or changed. The CUDA version shown by nvidia-smi describes the driver API, not the packaged runtime.

## Quick start

From a repository checkout on Fedora:

```bash
python3 ./llama-mx150-manager --install
export PATH="$HOME/.local/bin:$PATH"
llama-mx150-manager --status
```

For an existing verified MX150 installation, this installs the manager and refreshed legacy helper scripts without replacing the working service, model, parameters, CUDA build, or startup setting. Custom unit overrides are refused rather than overwritten. For a new setup the legacy installer fetches the verified b13710 package, configures the service and waits for health. The previous `./install.sh` and `llama-cuda-update` commands remain available.

## Commands

| Category | Command | Purpose |
|---|---|---|
| Installation | `--install`, `--uninstall` | Install/adopt setup or remove it after explicit confirmation. |
| Service | `--start`, `--stop`, `--restart` | Current service state only; does not change automatic login startup. Restart requires idle service. |
| Service | `--enable`, `--disable` | Enable/disable automatic startup only; does not start/stop immediately. |
| Service | `--status` | Model, alias, runtime/build, API health, service/autostart, GPU temperature and VRAM. |
| Models | `--set-model [MODEL]` | Interactive menu or explicit public `OWNER/REPO:QUANT`. Existing client alias is retained. |
| Parameters and configuration | `--get-params`, `--set-params KEY=VALUE ...`, `--reset-params` | Read/change parameters or restore tested MX150 defaults without changing model. |
| Maintenance and diagnostics | `--check`, `--update` | Check or stage the newest matched official CUDA 12.8 build. Start service first; busy service is preserved. |
| Maintenance and diagnostics | `--self-update` | Update manager and helper scripts from a pinned repository commit; check blob SHA and syntax without executing downloaded code. |
| Maintenance and diagnostics | `--rollback` | Restore the previous managed parameter/model change or retained CUDA build. |
| Maintenance and diagnostics | `--test` | Uncached real benchmark; automatic comparison with a verified matching previous test. |
| Maintenance and diagnostics | `--logs`, `--version` | Journal and manager/build/runtime versions. |
| Options | `--help`, `--dry-run` | Grouped command reference; preview an operation without downloads, file writes or service changes. |

Run exactly one command at a time. Since v0.3.0, the manager accepts only `--update` for updates; its duplicate `--apply` alias was removed. The separate legacy updater's internal interface is unchanged. No service, model, parameter or benchmark behavior has changed.


If the command is not on your PATH use `~/.local/bin/llama-mx150-manager`. The legacy updater remains available; avoid simultaneous operations. Manager-driven updates keep the previous build for rollback. Direct legacy updates/tests retain their existing confirmation-based backup cleanup behavior.

## Configuration

| Setting | Value |
|---|---|
| Model | unsloth/Qwen3.5-4B-GGUF:Q4_K_M |
| GPU device | CUDA0 (MX150) |
| GPU layers | 15 |
| CPU threads / batch threads | 4 / 8 |
| Context | 32,768 tokens |
| Batch / microbatch | 512 / 256 |
| Parallel slots | 1 |
| Flash Attention | Enabled |
| KV cache | q8_0 K/V, GPU offload enabled |
| Vision / reasoning | Disabled |
| API | http://127.0.0.1:8080/v1 |

The server remains loopback-only with one slot, fixed CUDA0/MX150 and CUDA 12.8. Set parameters explicitly:

```bash
llama-mx150-manager --get-params
llama-mx150-manager --set-params gpu_layers=15 context=16384 threads=4 batch_threads=8 batch=512 ubatch=256
llama-mx150-manager --reset-params
llama-mx150-manager --set-model
```

Supported keys: `gpu_layers`, `threads`, `batch_threads`, `context`, `batch`, `ubatch`, `flash_attn`, `cache_k`, `cache_v`, `reasoning`, `kv_offload`. Context is capped at 32K for the targeted 2 GB setup. Changes to an active idle service are tested with health, correct alias and real token generation; on failure the previous unit is restored. A stopped server stays stopped and is validated at its next start. With a different model the same parameters are not guaranteed to fit. A new model is fetched via llama.cpp's Hugging Face cache. The current API alias is preserved for existing clients.

Manager command: `~/.local/bin/llama-mx150-manager`; manager tools/history/rollback state: `~/.local/share/llama-mx150-manager/`. Existing `/opt/llama.cpp-cuda` and `llama-server.service` paths remain unchanged.

## Performance

Run `llama-mx150-manager --test` when the service is idle. The manager measures up to 4,096 input tokens (reduced if context is smaller) and 64 generated tokens, and compares only repeated measured results with the same verified GGUF SHA-256, model, parameters and token counts. Build changes may be compared; first or unverified tests report no matching baseline.

**Historical measurements from the original hardware-tested setup:**

Test system: ASUS X510, Intel Core i7-8550U, 16 GB RAM, GeForce MX150 2 GB, Fedora 45. Same Qwen3.5-4B Q4_K_M model and 15 GPU layers; llama.cpp b13683, one measurement per run.

| llama-bench test | CUDA 12.8 | Vulkan |
|---|---:|---:|
| Prompt processing (512 tokens) | 114.89 t/s | 54.78 t/s |
| Prompt processing (4,096 tokens) | 106.58 t/s | 49.64 t/s |
| Token generation (64 tokens) | 9.50 t/s | 9.14 t/s |

CUDA processed the 4,096-token prompt about **2.15× faster** than Vulkan. In a real HTTP service benchmark (4,096 input, 64 generated tokens), b13683 reached 105.60 / 7.33 t/s; b13710 reached 104.41 / 7.24 t/s. Results depend on hardware, configuration, temperatures and workload.

Example formatted GPU status after a test:

~~~text
GPU model           : NVIDIA GeForce MX150
GPU temperature     : 83 °C
VRAM used           : 1918 MiB
VRAM free           : 77 MiB
GPU utilization     : 56%
~~~

The GPU reached 86 °C during repeated testing. Allow the laptop to cool between long tests. Attempts to offload 17 layers with a 32K context ran out of VRAM; 16 layers with a smaller microbatch left little free memory. The default 15-layer configuration is the tested balance.

## Local API and clients

~~~bash
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8080/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.5-4b","messages":[{"role":"user","content":"Hello!"}],"max_tokens":64}'
~~~

Use a trusted SSH tunnel for remote clients instead of exposing the unauthenticated endpoint.

## Troubleshooting

```bash
llama-mx150-manager --status
llama-mx150-manager --logs
llama-mx150-manager --rollback
```

The service uses systemd user startup. `--enable`/`--disable` affect login startup; `--start`/`--stop` affect current runtime. Enable lingering only if you want the service to run without an interactive user login. If a custom systemd override is detected, the manager refuses mutating operations; review the unit yourself. If the older direct updater deleted a saved build, binary rollback is unavailable.

## Uninstall

```bash
llama-mx150-manager --uninstall --dry-run
llama-mx150-manager --uninstall
```

After displaying exact paths and confirmation, removal stops and disables the owned service, removes CUDA binaries, timestamped package backups, both manager and legacy updater commands, manager-managed files and the default Qwen3.5-4B Hugging Face cache. Other models/caches, drivers, custom overrides and unrelated data remain. An application sharing the default model cache may need to redownload it. Default confirmation is No. Legacy `./install.sh --uninstall` and `llama-cuda-update --uninstall` also remove manager-owned paths. Do not delete a backup you need for rollback.

## Tests

Run these checks without an NVIDIA GPU:

~~~bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
python3 -m unittest discover -s tests -p 'test_mx150_manager.py' -v
python3 -m py_compile llama-mx150-manager
~~~

The 33 manager tests and three legacy test scripts use temporary files and fake systemd/download commands. They cover cancellation, foreign services, busy inference, successful and repeated removal, unchanged service rollback, rejection of missing or invalid archive digests before downloads, and updater self-update success and failure cases. They do not change the host system. A real CUDA GPU is required to validate inference performance.

See [TESTING.md](TESTING.md) and [TEST_RESULTS.md](TEST_RESULTS.md).

## Related projects and upstream

- [llama.cpp official releases](https://github.com/ggml-org/llama.cpp/releases)
- [Verified b13710 release](https://github.com/ggml-org/llama.cpp/releases/tag/b13710)
- [Qwen3.5-4B-GGUF](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF)
- [NVIDIA CUDA architecture support guidance](https://developer.nvidia.com/blog/navigating-gpu-architecture-support-a-guide-for-nvidia-cuda-developers)

Original CUDA libraries, llama.cpp binaries and model weights are downloaded from their respective upstream sources, not redistributed here. Their upstream licenses apply.
- [General Linux Manager (multiple GPUs and Vulkan)](https://github.com/uzmcoco-git/llama-cpp-linux-manager)
- [Apple Silicon Manager](https://github.com/uzmcoco-git/llama-cpp-macos-manager)

## License

The scripts, service configuration, tests and documentation in this repository
are available under the [MIT License](LICENSE). Upstream binaries, libraries
and model weights remain subject to their own licenses.
