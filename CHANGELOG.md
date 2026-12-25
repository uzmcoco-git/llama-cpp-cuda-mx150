# Changelog

## Unreleased

- Standardized bilingual documentation, contribution and security guidance, and test reporting.
- Added GitHub Actions for Bash syntax and isolated regression tests.
- Isolated the regression test runtime directory from the host session.
- Removed a hard-coded benchmark reference; benchmark output reports actual measured values.

## 2026-12-25 — Initial development

- Fedora MX150 CUDA 12.8 installer, user-level systemd service and GPU/CPU tuning.
- Verified matched binary/runtime downloads, rollback, self-update, real inference benchmark and confirmation-based removal.
- Recorded actual CUDA/Vulkan measurements on ASUS X510.

Project releases use semantic versioning once tagged. Upstream llama.cpp build IDs (such as b13710) are separate from project versions.
