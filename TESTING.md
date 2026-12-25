# Testing / Test

Run as a regular user in a disposable Linux checkout (no NVIDIA hardware, service installation, or sudo required):

```bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
```

The mocked tests verify uninstall confirmation and boundaries, service preservation, required download checksums, and updater self-update. They do not install real CUDA libraries or validate a GPU.

## Hardware acceptance / Donanım doğrulaması

On a supported Fedora machine with a working NVIDIA driver, inspect the current service and GPU first. Do not interrupt a busy service. Run the installer check; install only when ready. Confirm the loopback API is healthy, the CUDA device is selected, and a model generates a response. Run `llama-cuda-update --test` when idle, record the build, model, context, parameters, temperatures, prompt/generation speeds and duration. Cool the laptop between runs. See [TEST_RESULTS.md](TEST_RESULTS.md).

Türkçe: İlk kurulum ve kaldırma işlemini ancak uygun, boşta bir Fedora sisteminde dene. Otomatik testler fiziksel CUDA testinin yerine geçmez.
