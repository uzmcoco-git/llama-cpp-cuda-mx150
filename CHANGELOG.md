# Changelog

## Unreleased — manager v0.3.0 candidate

- Simplify and group the MX150 manager help by installation, service, models, parameters/configuration, maintenance/diagnostics and options.
- Remove the duplicate manager `--apply` command. Use `--update`; no compatibility alias is accepted. The separate legacy updater's internal interface remains unchanged.
- Keep the one-command-per-invocation rule and all other manager behavior, including automatic benchmark comparison.
- Add three CLI regression tests (33 total) for grouped help, rejected redundant commands and command exclusivity.

## v0.1.0 — 2026-12-25

- Add `llama-mx150-manager`, preserving initial MX150 CUDA 12.8 defaults and legacy commands.
- Separate service start/stop from login enable/disable; view status, version and journal.
- Model switching, validated get/set/reset parameters, real response check and automatic rollback.
- Keep previous CUDA build for manual rollback; automatic measured benchmark comparison only with matching verified model and parameters.
- Pinned-commit, blob-verified manager self-update; correct legacy updater GitHub owner URL.
- Extend clean uninstall to manager-owned paths; keep other models and applications.
- Add 30 regression tests and retain actual original MX150 hardware measurements. New manager hardware validation pending.

## Earlier changes

- Standardized bilingual documentation, contribution and security guidance, and test reporting.
- Added GitHub Actions for Bash syntax and isolated regression tests.
- Isolated the regression test runtime directory from the host session.
- Removed a hard-coded benchmark reference; benchmark output reports actual measured values.

## 2026-12-25 — Initial development

- Fedora MX150 CUDA 12.8 installer, user-level systemd service and GPU/CPU tuning.
- Verified matched binary/runtime downloads, rollback, self-update, real inference benchmark and confirmation-based removal.
- Recorded actual CUDA/Vulkan measurements on ASUS X510.

Project releases use semantic versioning once tagged. Upstream llama.cpp build IDs (such as b13710) are separate from project versions.
