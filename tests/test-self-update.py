import base64
import hashlib
import json
import os
import pathlib
import subprocess
import tempfile

PROJECT = pathlib.Path(__file__).resolve().parents[1]
VALID_CURRENT = b"#!/bin/bash\n# installed version\nprintf 'current\\n'\n"
VALID_NEW = b"#!/bin/bash\n# updated version\nprintf 'updated\\n'\n"
INVALID_BASH = b"#!/bin/bash\nif then\n"


def git_blob_sha(content):
    header = f"blob {len(content)}\0".encode("ascii")
    return hashlib.sha1(header + content).hexdigest()


def write_executable(path, body):
    path.write_text("#!/bin/bash\nset -eu\n" + body)
    path.chmod(0o755)


def response_for(content, bad_sha=False):
    sha = git_blob_sha(content)
    if bad_sha:
        sha = "0" * 40 if sha != "0" * 40 else "1" * 40
    return {
        "type": "file",
        "path": "llama-cuda-update.sh",
        "encoding": "base64",
        "size": len(content),
        "sha": sha,
        "content": base64.b64encode(content).decode("ascii"),
    }


def run_case(name, content, *, bad_sha=False, network_error=False, symlink_target=False):
    with tempfile.TemporaryDirectory(prefix="llama-self-update-test-") as tmp:
        base = pathlib.Path(tmp)
        home = base / "home"
        install_dir = home / ".local/bin"
        install_dir.mkdir(parents=True)
        target = install_dir / "llama-cuda-update"
        original = VALID_NEW if name == "same" else VALID_CURRENT
        if symlink_target:
            sentinel = base / "outside-file"
            sentinel.write_bytes(original)
            target.symlink_to(sentinel)
            original_link = os.readlink(target)
        else:
            target.write_bytes(original)
            target.chmod(0o700)
        original_mode = None if symlink_target else target.stat().st_mode & 0o777

        payload = base / "contents-response.json"
        payload.write_text(json.dumps(response_for(content, bad_sha=bad_sha)))
        bindir = base / "bin"
        bindir.mkdir()
        write_executable(bindir / "flock", '[[ "$1" == -n && "$2" == 9 ]]')
        write_executable(
            bindir / "curl",
            'out=\n'
            'while (($#)); do\n'
            '  if [[ "$1" == -o ]]; then shift; out=$1; fi\n'
            '  shift\n'
            'done\n'
            '[[ "$NETWORK_ERROR" != 1 ]] || exit 22\n'
            'cat "$API_RESPONSE" > "$out"',
        )
        launcher = base / "llama-cuda-update.sh"
        launcher.write_text((PROJECT / "llama-cuda-update.sh").read_text())
        env = dict(
            os.environ,
            HOME=str(home),
            XDG_RUNTIME_DIR=str(base),
            PATH=f"{bindir}:{os.environ['PATH']}",
            API_RESPONSE=str(payload),
            NETWORK_ERROR="1" if network_error else "0",
        )
        result = subprocess.run(["bash", str(launcher), "--self-update"], text=True, capture_output=True, env=env)

        if name == "success":
            assert result.returncode == 0, result.stderr
            assert target.read_bytes() == content
            assert target.stat().st_mode & 0o777 == 0o755
            assert "Updater updated successfully." in result.stdout
        elif name == "same":
            assert result.returncode == 0, result.stderr
            assert target.read_bytes() == original
            assert target.stat().st_mode & 0o777 == original_mode
            assert "already up to date" in result.stdout
        elif symlink_target:
            assert result.returncode != 0
            assert target.is_symlink() and os.readlink(target) == original_link
            assert sentinel.read_bytes() == original
        else:
            assert result.returncode != 0
            assert target.read_bytes() == original
            assert target.stat().st_mode & 0o777 == original_mode
            expected_error = {
                "bad checksum": "GitHub blob SHA verification failed",
                "network error": "Could not download the updater from GitHub",
                "bad bash": "failed bash -n",
            }[name]
            assert expected_error in result.stderr
        assert sorted(path.name for path in install_dir.iterdir()) == [target.name]


run_case("success", VALID_NEW)
run_case("bad checksum", VALID_NEW, bad_sha=True)
run_case("network error", VALID_NEW, network_error=True)
run_case("bad bash", INVALID_BASH)
run_case("same", VALID_NEW)
run_case("symlink target", VALID_NEW, symlink_target=True)
print("Self-update mock tests passed.")
