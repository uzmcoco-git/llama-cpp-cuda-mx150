import tempfile, subprocess, os, pathlib
project=pathlib.Path(__file__).resolve().parents[1]
src=""
def test(mode):
    with tempfile.TemporaryDirectory(prefix="llama-uninstall-test-") as t:
        p=pathlib.Path(t); h=p/"home"; h.mkdir()
        root=p/"opt/llama.cpp-cuda"; root.mkdir(parents=True)
        unit=h/".config/systemd/user/llama-server.service"; unit.parent.mkdir(parents=True)
        unit.write_text(f"ExecStart={root}/llama-server\n" if mode!="foreign" else "ExecStart=/other/server\n")
        drop=pathlib.Path(str(unit)+".d"); drop.mkdir()
        custom=drop/"custom.conf"; custom.write_text("# user setting\n")
        wants=unit.parent/"default.target.wants"; wants.mkdir()
        link=wants/unit.name; link.symlink_to(unit)
        paths=[root, pathlib.Path(str(root)+".previous-b13683-20261225-102817"),
               pathlib.Path(str(root)+".failed-b13710-12345"), pathlib.Path(str(root)+".new.Ab12Cd"),
               h/".cache/huggingface/hub/models--unsloth--Qwen3.5-4B-GGUF",
               h/".cache/huggingface/hub/.locks/models--unsloth--Qwen3.5-4B-GGUF"]
        for d in paths:
            d.mkdir(parents=True,exist_ok=True); (d/"test").write_text("x")
        updater=h/".local/bin/llama-cuda-update"; updater.parent.mkdir(parents=True); updater.touch()
        manager=h/".local/bin/llama-mx150-manager"; manager.touch()
        manager_state=h/".local/share/llama-mx150-manager"; manager_state.mkdir(parents=True); (manager_state/"history.jsonl").touch()
        backups=h/".local/share/llama-cpp-backups"; backups.mkdir(parents=True)
        package_backup=backups/"llama-cuda-update.20261225-102817"; package_backup.write_text("package backup")
        unrelated_backup=backups/"notes.txt"; unrelated_backup.write_text("keep me")
        other=h/".cache/huggingface/hub/models--other--model"; other.mkdir()
        otheropt=pathlib.Path(str(root)+".previous-unrelated"); otheropt.mkdir()
        bin=p/"bin"; bin.mkdir()
        log=p/"log"; state=p/"state"; state.write_text("active")
        script=p/"install.sh"; script.write_text(src.replace("ROOT=/opt/llama.cpp-cuda",f"ROOT={root}"))
        def mock(name,s):
            q=bin/name; q.write_text("#!/bin/bash\nset -eu\n"+s); q.chmod(0o755)
        mock("uname", '[[ "$1" == -m ]] || exit 2; echo x86_64')
        mock("readlink", '[[ "$1" == -m && "$2" == "$UNIT_FILE" ]] || exit 2; echo "$UNIT_FILE"')
        mock("flock", '[[ "$1" == -n && "$2" == 9 ]]')
        mock("systemctl",'''echo "$*" >> "$LOG"
case "$2" in
 show)
   case "$5" in
     LoadState) if [[ -f "$UNIT_FILE" ]]; then echo loaded; else echo not-found; fi ;;
     FragmentPath) echo "$UNIT_FILE" ;;
     ExecStart) if [[ "$TEST_CASE" == foreign ]]; then echo /other/server; else echo "$CUDA_ROOT/llama-server"; fi ;;
     ActiveState) cat "$STATE" ;;
   esac ;;
 is-active) [[ "$(cat "$STATE")" == active ]] ;;
 disable) echo inactive > "$STATE" ;;
 reset-failed|daemon-reload) : ;;
 *) exit 99 ;;
esac
''')
        mock("curl",'''if [[ "$TEST_CASE" == busy ]]; then echo '[{"is_processing":true}]'; else echo '[{"is_processing":false}]'; fi
''')
        mock("sudo",'''[[ "$1" != -v ]] || exit 0
[[ "$1" == rm && "$2" == -rf && "$3" == -- ]] || exit 98
for d in "${@:4}"; do [[ "$d" == "$CUDA_ROOT"* ]] || exit 97; done
"$@"
''')
        env=dict(os.environ,HOME=str(h),XDG_CACHE_HOME=str(h/".cache"),XDG_RUNTIME_DIR=t,PATH=str(bin)+":"+os.environ['PATH'],LOG=str(log),STATE=str(state),UNIT_FILE=str(unit),CUDA_ROOT=str(root),TEST_CASE=mode)
        r=subprocess.run(["bash",str(script),"--uninstall"],input="N\n" if mode=="cancel" else "e\n",text=True,capture_output=True,env=env)
        print(mode, "exit",r.returncode, r.stdout.splitlines()[-1:] , r.stderr)
        if mode=="success":
            assert r.returncode==0 and all(not d.exists() for d in paths+[unit,link,updater,manager,manager_state,package_backup])
            assert custom.exists() and unrelated_backup.read_text()=="keep me" and backups.exists()
            assert "disable --now" in log.read_text()
            r2=subprocess.run(["bash",str(script),"--uninstall"],input="e\n",text=True,capture_output=True,env=env)
            assert r2.returncode==0, r2.stderr
        else:
            assert all(d.exists() for d in paths+[unit,drop,link,updater,manager,manager_state,package_backup,unrelated_backup])
            assert "disable --now" not in log.read_text()
            assert (r.returncode==0)==(mode=="cancel")
        assert other.exists() and otheropt.exists()
for name in ("install.sh", "llama-cuda-update.sh"):
    print("Testing", name)
    src=(project/name).read_text()
    for mode in ("cancel","foreign","busy","success"):
        test(mode)
