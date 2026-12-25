# Testing / Test

Run as a regular user without GPU, systemd session or sudo:

```bash
bash -n install.sh
bash -n llama-cuda-update.sh
python3 tests/test-uninstall.py
python3 tests/test-regressions.py
python3 tests/test-self-update.py
python3 -m unittest discover -s tests -p 'test_mx150_manager.py' -v
python3 -m py_compile llama-mx150-manager
python3 llama-mx150-manager --help
python3 llama-mx150-manager --version
python3 llama-mx150-manager --install --dry-run
python3 llama-mx150-manager --update --dry-run
```

The legacy tests and manager suite use temporary files and simulated service operations. New subprocess tests check the grouped help, removed command aliases, and the one-command-per-invocation rule. Hardware inference is not tested by CI.

## Hardware acceptance / Donanım doğrulaması

1. On the original MX150 Fedora machine, inspect `nvidia-smi`, the running unit and port. Leave busy services untouched.
2. Run the manager dry run, then install/adopt. Verify that the original service, model, parameters and autostart state did not change. Run `--status`, `--version`, `--get-params`.
3. Verify `--start`/`--stop` are independent of `--enable`/`--disable`. Restore the original startup preference.
4. When idle, test a conservative parameter change (e.g. context=16384), real generation, reset and settings rollback. Avoid deliberately exhausting VRAM on a productive system.
5. Select a small model if desired; verify actual generation and stable API alias. Return to the original model/parameters.
6. Run `--test` twice with the same model, parameters and token counts. Verify the report compares actual measured results and GPU status; allow the laptop to cool.
7. With a compatible newer build and explicit owner approval for the update, test `--check`, `--update`, and `--rollback` on the idle service. Verify self-update separately once repository code is public.
8. Test uninstall preview, cancellation, and actual removal only in a disposable installation or with explicit permission. Preserve other applications, drivers and shared model caches except the explicitly displayed default model cache.

Türkçe: Yeni MX150 yöneticisinin gerçek servis/model testi bekleniyor. İlk kurulumun çalışıyor olması yeni yönetici için fiziksel test yerine geçmez.
