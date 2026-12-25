# llama.cpp CUDA Service Manager for NVIDIA MX150

**English** | [Türkçe](README.tr.md) · **Development · hardware-tested**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE) [![Tests](https://github.com/UZMCO/llama-cpp-cuda-mx150/actions/workflows/tests.yml/badge.svg)](https://github.com/UZMCO/llama-cpp-cuda-mx150/actions/workflows/tests.yml)

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Test results](TEST_RESULTS.md)

## Overview

A standalone llama.cpp setup for the **NVIDIA GeForce MX150 (Pascal, compute capability 6.1, 2 GB VRAM)** on Fedora Linux. It uses official prebuilt CUDA 12.8 packages and a tuned hybrid CPU/GPU configuration, avoiding a local CUDA Toolkit or source compilation.

Older Pascal GPUs cannot be targeted by CUDA 13 Toolkit builds. The official llama.cpp Linux CUDA 12.8 build still works on the MX150 and processes long prompts substantially faster than the Vulkan backend on the tested laptop.

The project downloads official release assets, not modified binaries. It provides an installer, systemd user service, updater, repeatable benchmark, and confirmation-based uninstaller. No third-party AI agent or Node.js is required.

> Independent community setup, not an official llama.cpp or NVIDIA project. Command-line output is in English; comments in the systemd service file are in Turkish. Results are from one laptop, not a universal performance guarantee.

## Requirements

- Fedora Linux x86_64 (tested on Fedora 45).
- Working MX150 NVIDIA driver (tested with 580.196.07).
- Bash, systemd user services, curl, Python 3, tar, sha256sum, sudo, flock, awk and normal GNU utilities.
- Internet connection for initial downloads and release checks; 5–10 GB of free disk space.

The installer downloads approximately 800 MB of CUDA packages and the 2.74 GB model if it is not already cached. The NVIDIA driver is not installed or changed. The CUDA version shown by nvidia-smi describes the driver API, not the packaged runtime.

## Quick start

From the repository folder on Fedora:

~~~bash
chmod +x install.sh llama-cuda-update.sh
./install.sh --check
./install.sh --install
~~~

The installer uses the verified b13710 build when CUDA binaries are absent, preserves an existing valid installation, and asks before replacing a different service file. Existing active service overrides are not overwritten.

## Commands

~~~bash
llama-cuda-update --help
llama-cuda-update --check
llama-cuda-update --apply
llama-cuda-update --test
llama-cuda-update --uninstall
~~~

If the command is not on your PATH, use ~/.local/bin/llama-cuda-update.

| Option | Purpose |
|---|---|
| --check | Find the newest official release with matched Linux x64 CUDA 12.8 executable and runtime archives. |
| --apply | Stage the new build, check dependencies and GPU recognition, restart the idle model service, verify a real response, and roll back on failure. |
| --test | Benchmark 4,096 input and 64 generated tokens with prompt caching disabled; report rates, durations and formatted GPU status. |
| --self-update | Safely update only `~/.local/bin/llama-cuda-update` from this repository's `main` branch. Verify GitHub Contents metadata and Git blob SHA, run `bash -n`, then atomically replace the installed file. |
| --uninstall | List package files and require confirmation before removing them and the default Qwen3.5-4B cache. |
| --help | Display usage information. |

Successful upgrades and tests offer optional removal of timestamped previous builds. Default: No.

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

Service flags are in llama-server.service. The server is restricted to localhost by default.

## Performance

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

~~~bash
systemctl --user status llama-server.service
journalctl --user -u llama-server.service -n 50 --no-pager
watch -n 1 nvidia-smi
~~~

The model service is enabled at user login. Enable lingering only if you want the service to run without an interactive login.

## Uninstall

~~~bash
./install.sh --uninstall
# or
llama-cuda-update --uninstall
~~~

Removes the installed binaries, service and startup configuration, updater, package timestamped backups and default Qwen3.5-4B model cache, after explicit confirmation. Other files in the backup directory and custom service drop-ins are preserved. Other model caches, drivers and applications are preserved. An application using the same model cache may need to download the model again. Custom cache locations, the downloaded repo and installation archive are not removed automatically.

The confirmation prompt is `Proceed with full removal? [y/N]:`; the default is No. Declining prints `Removal cancelled. No files were deleted.` The installer uses the same English prompt and default when replacing a different service file. The previous `e`, `E`, `evet`, and `EVET` confirmation answers remain accepted.

Run `llama-cuda-update --self-update` to refresh only the installed updater. It does not run the downloaded script, use sudo, or change CUDA, the model, or the service. A missing or invalid API response, SHA mismatch, or failed `bash -n` check leaves the installed updater unchanged. No persistent backup is created.

## Tests

Run these checks without an NVIDIA GPU:

~~~bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
~~~

The mock tests use temporary files and fake systemd/download commands. They cover cancellation, foreign services, busy inference, successful and repeated removal, unchanged service rollback, rejection of missing or invalid archive digests before downloads, and updater self-update success and failure cases. They do not change the host system. A real CUDA GPU is required to validate inference performance.

See [TESTING.md](TESTING.md) and [TEST_RESULTS.md](TEST_RESULTS.md).

## Related projects and upstream

- [llama.cpp official releases](https://github.com/ggml-org/llama.cpp/releases)
- [Verified b13710 release](https://github.com/ggml-org/llama.cpp/releases/tag/b13710)
- [Qwen3.5-4B-GGUF](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF)
- [NVIDIA CUDA architecture support guidance](https://developer.nvidia.com/blog/navigating-gpu-architecture-support-a-guide-for-nvidia-cuda-developers)

Original CUDA libraries, llama.cpp binaries and model weights are downloaded from their respective upstream sources, not redistributed here. Their upstream licenses apply.
- [Apple Silicon version](https://github.com/UZMCO/llama-cpp-macos-service)

## License

The scripts, service configuration, tests and documentation in this repository
are available under the [MIT License](LICENSE). Upstream binaries, libraries
and model weights remain subject to their own licenses.
