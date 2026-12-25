import json
import os
import pathlib
import subprocess
import tempfile

PROJECT = pathlib.Path(__file__).resolve().parents[1]


def write_executable(path, body):
    path.write_text("#!/bin/bash\nset -eu\n" + body)
    path.chmod(0o755)


def test_unchanged_service_is_not_removed():
    with tempfile.TemporaryDirectory(prefix="llama-install-regression-") as tmp:
        base = pathlib.Path(tmp)
        home = base / "home"
        home.mkdir()
        root = base / "opt/llama.cpp-cuda"
        root.mkdir(parents=True)
        server = root / "llama-server"
        write_executable(server, 'echo "CUDA0: NVIDIA GeForce MX150"')
        unitdir = home / ".config/systemd/user"
        unitdir.mkdir(parents=True)
        unit = unitdir / "llama-server.service"
        unit.write_bytes((PROJECT / "llama-server.service").read_bytes())
        before = unit.read_bytes()

        bindir = base / "bin"
        bindir.mkdir()
        log = base / "systemctl.log"
        write_executable(bindir / "nvidia-smi", 'echo "NVIDIA GeForce MX150, 580.0, 2048 MiB"')
        write_executable(bindir / "flock", 'exit 0')
        write_executable(bindir / "sudo", 'exit 99')
        write_executable(
            bindir / "systemctl",
            'echo "$*" >> "$SYSTEMCTL_LOG"\n'
            'case "$2" in\n'
            '  is-active) exit 1 ;;\n'
            '  daemon-reload) exit 1 ;;\n'
            '  *) exit 0 ;;\n'
            'esac',
        )

        script = base / "install.sh"
        script.write_text(
            (PROJECT / "install.sh").read_text().replace("ROOT=/opt/llama.cpp-cuda", f"ROOT={root}")
        )
        (base / "llama-server.service").write_bytes((PROJECT / "llama-server.service").read_bytes())
        (base / "llama-cuda-update.sh").write_bytes((PROJECT / "llama-cuda-update.sh").read_bytes())
        env = dict(
            os.environ,
            HOME=str(home),
            XDG_RUNTIME_DIR=str(base),
            PATH=f"{bindir}:{os.environ['PATH']}",
            SYSTEMCTL_LOG=str(log),
        )
        result = subprocess.run(["bash", str(script), "--install"], text=True, capture_output=True, env=env)
        assert result.returncode != 0, result.stdout
        assert unit.exists() and unit.read_bytes() == before
        calls = log.read_text() if log.exists() else ""
        assert "disable --now" not in calls
        assert "stop llama-server.service" not in calls


def test_updater_requires_and_verifies_archive_digests():
    digest = "sha256:" + "a" * 64
    names = [
        "llama-b13710-bin-ubuntu-cuda-12.8-x64.tar.gz",
        "cudart-llama-b13710-bin-ubuntu-cuda-12.8-x64.tar.gz",
    ]
    cases = [
        ("-", digest, 0),
        (digest, "sha256:invalid", 0),
        (digest, digest, 1),
        (digest, digest, 2),
    ]
    for bad_binary, bad_runtime, fail_checksum_number in cases:
        with tempfile.TemporaryDirectory(prefix="llama-digest-regression-") as tmp:
            base = pathlib.Path(tmp)
            root = base / "opt/llama.cpp-cuda"
            root.mkdir(parents=True)
            write_executable(root / "llama-server", 'exit 0')
            (root / ".release-tag").write_text("b13683\n")
            assets = [
                {
                    "name": names[0],
                    "browser_download_url": f"https://github.com/ggml-org/llama.cpp/releases/download/b13710/{names[0]}",
                    "digest": bad_binary,
                },
                {
                    "name": names[1],
                    "browser_download_url": f"https://github.com/ggml-org/llama.cpp/releases/download/b13710/{names[1]}",
                    "digest": bad_runtime,
                },
            ]
            release_file = base / "release.json"
            release_file.write_text(json.dumps([{"tag_name": "b13710", "assets": assets}]))
            bindir = base / "bin"
            bindir.mkdir()
            curl_log = base / "curl.log"
            checksum_count = base / "checksum-count"
            tar_log = base / "tar.log"
            systemctl_log = base / "systemctl.log"
            write_executable(
                bindir / "curl",
                'output=\n'
                'while (($#)); do\n'
                '  if [[ "$1" == -o ]]; then shift; output=$1; fi\n'
                '  shift\n'
                'done\n'
                'if [[ -n "$output" ]]; then echo download >> "$CURL_LOG"; printf "archive bytes" > "$output"; exit 0; fi\n'
                'cat "$RELEASE_JSON"',
            )
            write_executable(
                bindir / "sha256sum",
                'IFS= read -r _\n'
                'count=0; [[ ! -f "$CHECKSUM_COUNT" ]] || count=$(cat "$CHECKSUM_COUNT")\n'
                'count=$((count + 1)); echo "$count" > "$CHECKSUM_COUNT"\n'
                '[[ "$FAIL_CHECKSUM_NUMBER" == 0 || "$count" != "$FAIL_CHECKSUM_NUMBER" ]]',
            )
            write_executable(bindir / "tar", 'echo called >> "$TAR_LOG"; exit 99')
            write_executable(bindir / "systemctl", 'echo called >> "$SYSTEMCTL_LOG"; exit 99')
            write_executable(bindir / "flock", 'exit 0')
            script = base / "llama-cuda-update.sh"
            script.write_text(
                (PROJECT / "llama-cuda-update.sh").read_text().replace("ROOT=/opt/llama.cpp-cuda", f"ROOT={root}")
            )
            env = dict(
                os.environ,
                HOME=str(base / "home"),
                XDG_RUNTIME_DIR=str(base),
                PATH=f"{bindir}:{os.environ['PATH']}",
                RELEASE_JSON=str(release_file),
                CURL_LOG=str(curl_log),
                CHECKSUM_COUNT=str(checksum_count),
                FAIL_CHECKSUM_NUMBER=str(fail_checksum_number),
                TAR_LOG=str(tar_log),
                SYSTEMCTL_LOG=str(systemctl_log),
            )
            result = subprocess.run(["bash", str(script), "--apply"], text=True, capture_output=True, env=env)
            assert result.returncode != 0, result.stdout
            if fail_checksum_number == 0:
                assert "Valid SHA256 digests" in result.stderr
                assert not curl_log.exists() or "download" not in curl_log.read_text()
            else:
                expected_downloads = 1 if fail_checksum_number == 1 else 2
                assert curl_log.exists(), result.stdout + result.stderr
                assert curl_log.read_text().count("download") == expected_downloads, result.stdout + result.stderr
                assert int(checksum_count.read_text()) == fail_checksum_number
            assert not tar_log.exists()
            assert not systemctl_log.exists()
            assert (root / ".release-tag").read_text() == "b13683\n"


test_unchanged_service_is_not_removed()
test_updater_requires_and_verifies_archive_digests()
print("Regression tests passed.")
