import base64
import contextlib
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import sys
import unittest
from unittest.mock import patch

PROJECT=Path(__file__).resolve().parents[1]
loader=importlib.machinery.SourceFileLoader("mx150",str(PROJECT/"llama-mx150-manager"))
m=importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name,loader)); loader.exec_module(m)
RAW=(PROJECT/"llama-server.service").read_text()
REAL_RUN=m.run


class UnitTests(unittest.TestCase):
    def test_exact_default_parameters(self):
        cfg=m.parse_unit(RAW)
        self.assertEqual(cfg["params"],m.DEFAULTS)
        self.assertEqual(cfg["model"],m.DEFAULT_MODEL)
        self.assertEqual(cfg["alias"],"qwen3.5-4b")

    def test_render_roundtrip(self):
        cfg=m.parse_unit(RAW); params=dict(cfg["params"],context=16384,kv_offload="off",gpu_layers=17)
        new=m.render_unit(RAW,cfg["model"],params,cfg["alias"])
        self.assertEqual(m.parse_unit(new)["params"],params)
        self.assertIn("--no-kv-offload",new);self.assertIn("WantedBy=default.target",new)
        self.assertIn("RestartSec=10",new)

    def test_unsupported_and_external_commands(self):
        for raw in (RAW.replace("/opt/llama.cpp-cuda/llama-server","/usr/bin/evil"),
                    RAW.replace("--port 8080","--port 8081"),
                    RAW.replace("--device CUDA0","--device Vulkan1"),
                    RAW.replace("--reasoning off","--reasoning off --custom value"),
                    RAW.replace("--reasoning off","--reasoning off\nExecStart=/bin/true")):
            with self.assertRaises(m.Error): m.parse_unit(raw)

    def test_params_validation(self):
        for bad in [dict(context=65536),dict(batch=10,ubatch=128),dict(flash_attn="off"),dict(gpu_layers=-1)]:
            with self.assertRaises(m.Error): m.validate(dict(m.DEFAULTS,**bad))

    def test_model_id_rejects_command_injection(self):
        for value in ["owner/repo:Q4_K_M;id","https://example.com/model:Q4_K_M","owner/..:Q4_K_M","owner/repo:Q4_K_M\n"]:
            with self.assertRaises(m.Error): m.model_id(value)

    def test_hardware_detection_only_mx150(self):
        row="NVIDIA GeForce MX150, 580.196.07, 2048, 35, 1910, 77, 0\nNVIDIA GeForce RTX 4060, 580, 8192, 40, 500, 7000, 2"
        with patch.object(m,"run",return_value=subprocess.CompletedProcess([],0,row,"")):
            self.assertEqual(len(m.hw()),1)
        with patch.object(m,"run",return_value=subprocess.CompletedProcess([],0,row.splitlines()[1],"")):
            with self.assertRaisesRegex(m.Error,"requires"):m.hw()

    def test_dry_run_works_without_hardware(self):
        with patch.object(m,"guard",side_effect=AssertionError("must not inspect GPU")):
            with contextlib.redirect_stdout(io.StringIO()): self.assertEqual(m.main(["--install","--dry-run"]),0)

    def test_grouped_help_and_concise_usage(self):
        result=subprocess.run([sys.executable,str(PROJECT/"llama-mx150-manager"),"--help"],
                              capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn("usage: llama-mx150-manager COMMAND [arguments] [--dry-run]",result.stdout)
        for heading in ("Installation","Service","Models","Parameters and configuration",
                        "Maintenance and diagnostics","Options"):
            self.assertIn(heading+":",result.stdout)
        self.assertNotIn("--apply",result.stdout)
        for option in ("--install","--update","--test","--set-params","--set-model","--status"):
            self.assertIn(option,result.stdout)

    def test_removed_commands_are_rejected_by_cli(self):
        for option in ("--compare","--apply","--list-models","--set-context","--idle-timeout","--disk-usage"):
            with self.subTest(option=option):
                result=subprocess.run([sys.executable,str(PROJECT/"llama-mx150-manager"),option,"--dry-run"],
                                      capture_output=True,text=True)
                self.assertEqual(result.returncode,2)
                self.assertIn("unrecognized arguments",result.stderr)
                self.assertNotIn("Dry run",result.stdout)

    def test_exactly_one_command_across_groups(self):
        for args in (["--dry-run"],["--install","--status","--dry-run"],
                     ["--set-model","--update","--dry-run"],
                     ["--set-params","context=8192","--test","--dry-run"]):
            with self.subTest(args=args):
                result=subprocess.run([sys.executable,str(PROJECT/"llama-mx150-manager"),*args],
                                      capture_output=True,text=True)
                self.assertEqual(result.returncode,2)
                self.assertIn("exactly one command",result.stderr)
        for args in (["--set-model"],["--set-params","context=8192"],["--update"]):
            result=subprocess.run([sys.executable,str(PROJECT/"llama-mx150-manager"),*args,"--dry-run"],
                                  capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertIn("Dry run (no changes)",result.stdout)

    def test_source_integrity(self):
        data=(PROJECT/"llama-mx150-manager").read_bytes()
        doc=dict(type="file",path="llama-mx150-manager",encoding="base64",size=len(data),
                 content=base64.b64encode(data).decode(),sha=hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest())
        with patch.object(m,"github_json",return_value=doc):
            self.assertEqual(m.fetch_source("llama-mx150-manager","a"*40),data)
        doc["sha"]="0"*40
        with patch.object(m,"github_json",return_value=doc):
            with self.assertRaisesRegex(m.Error,"mismatch"):m.fetch_source("llama-mx150-manager","a"*40)

    def test_invalid_source_rejected(self):
        with self.assertRaises((SyntaxError,m.Error)): m.verify_code("llama-mx150-manager",b"# GeForce MX150 CUDA 12.8 manager\nif =")
        with self.assertRaises(m.Error): m.verify_code("install.sh",b"#!/bin/bash\nif then\n")


class ManagerTests(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory();self.addCleanup(tmp.cleanup);self.base=Path(tmp.name)
        home=self.base/"home";home.mkdir();root=self.base/"opt"/"llama.cpp-cuda";root.mkdir(parents=True)
        state=home/".local/share/llama-mx150-manager";unit=home/".config/systemd/user/llama-server.service"
        for k,v in dict(HOME=home,ROOT=root,UNITFILE=unit,STATE=state,BIN=home/".local/bin",
                       COMMAND=home/".local/bin/llama-mx150-manager",UPDATER=home/".local/bin/llama-cuda-update",
                       TOOLS=state/"tools",PREVIOUS=state/"previous.json",HISTORY=state/"benchmarks.jsonl").items():
            self.mock(k,v)
        self.env=patch.dict(os.environ,{"XDG_RUNTIME_DIR":str(self.base)}); self.env.start();self.addCleanup(self.env.stop)
        m.UNITFILE.parent.mkdir(parents=True)
        self.raw=RAW.replace("/opt/llama.cpp-cuda",str(m.ROOT))
        m.UNITFILE.write_text(self.raw);(m.ROOT/".release-tag").write_text("b13710\n")
        (m.ROOT/"llama-server").write_text("#!/bin/sh\nexit 0\n");(m.ROOT/"llama-server").chmod(0o755)
        (m.ROOT/"libggml-cuda.so").write_text("fixture")
        self.active=True;self.enabled=True;self.busy=False;self.fail_smoke=False;self.external=False
        self.dropins="";self.port=True;self.calls=[];self.next_build=None
        self.mock("guard",lambda **kwargs:None); self.mock("run",self.fake_run);self.mock("api",self.fake_api)
        self.mock("port_free",lambda:self.port);self.mock("smoke",self.fake_smoke)
        self.mock("hw",lambda:[{"gpu":"NVIDIA GeForce MX150","temperature_c":"40","vram_used_mib":"1900"}])
        self.mock("helper_file",lambda name:PROJECT/name)
        self.mock("probe",lambda root=None:m.build_tag(root))
        self.weight=home/".cache/huggingface/hub/model.gguf";self.weight.parent.mkdir(parents=True);self.weight.write_bytes(b"GGUFtest")
        self.mock("validate_backup",self.validate_backup)

    def mock(self,name,value):
        p=patch.object(m,name,value);p.start();self.addCleanup(p.stop)

    def validate_backup(self,path,tag):
        p=Path(path)
        if p.parent!=m.ROOT.parent or p.is_symlink() or not p.is_dir() or m.build_tag(p)!=tag:
            m.die("Invalid backup")
        return p

    def fake_run(self,*cmd,check=True,capture=True,env=None):
        cmd=tuple(map(str,cmd));self.calls.append(cmd)
        def r(code=0,out="",err=""):
            if code and check: m.die("mock failure")
            return subprocess.CompletedProcess(cmd,code,out,err)
        if cmd[0]=="systemctl":
            op=cmd[2]
            if op=="show":
                if not m.UNITFILE.exists(): return r(1,"LoadState=not-found\nFragmentPath=\nDropInPaths=\nExecStart=\n")
                cfg=m.parse_unit(m.UNITFILE.read_text())
                fragment="/etc/systemd/user/foreign.service" if self.external else str(m.UNITFILE)
                return r(0,"LoadState=loaded\nFragmentPath="+fragment+"\nDropInPaths="+self.dropins+"\nExecStart={ path="+cfg["argv"][0]+" ; argv[]="+" ".join(cfg["argv"])+" ; ignore_errors=no ; }\n")
            if op=="is-active":return r(0 if self.active else 3)
            if op=="is-enabled":return r(0 if self.enabled else 1)
            if op=="start":self.active=True;return r()
            if op=="stop":self.active=False;return r()
            if op=="enable":self.enabled=True;return r()
            if op=="disable":self.enabled=False;return r()
            if op=="daemon-reload":return r()
        if cmd[0]=="sudo":
            if cmd[1]=="-v" or cmd[1]=="restorecon":return r()
            if cmd[1]=="mv": Path(cmd[-2]).rename(cmd[-1]);return r()
        if cmd[0]=="bash" and cmd[-1]=="--apply":
            if self.next_build:
                old=m.build_tag();p=m.ROOT.parent/(m.ROOT.name+".previous-"+old+"-20261225-220100")
                m.ROOT.rename(p);shutil.copytree(p,m.ROOT);(m.ROOT/".release-tag").write_text(self.next_build+"\n")
            return r()
        if cmd[0]=="bash" and cmd[-1] in ("--uninstall","--check"):return r()
        if cmd[0]=="bash" and cmd[1]=="-n": return REAL_RUN(*cmd,check=check,capture=capture,env=env)
        if cmd[0]=="journalctl":return r()
        raise AssertionError(cmd)

    def fake_api(self,path,data=None,timeout=10):
        if path=="/health":return {"status":"ok" if self.active else "loading"}
        if path=="/props":return {"model_path":str(self.weight)}
        if path=="/slots":return [{"is_processing":self.busy}]
        if path=="/tokenize":return {"tokens":list(range(6000))}
        if path=="/completion":return {"timings":{"cache_n":0,"prompt_n":len(data["prompt"]),"predicted_n":data["n_predict"],"prompt_ms":10000,"predicted_ms":6400,"prompt_per_second":100,"predicted_per_second":10}}
        raise AssertionError(path)

    def fake_smoke(self,*a,**kw):
        if self.fail_smoke:
            self.fail_smoke=False;m.die("mock OOM")
        if not self.active:m.die("mock inactive")

    def cli(self,*args,error=None):
        with contextlib.redirect_stdout(io.StringIO()) as o,contextlib.redirect_stderr(io.StringIO()):
            if error:
                with self.assertRaisesRegex(m.Error,error):m.main(list(args))
            else:self.assertEqual(m.main(list(args)),0)
        return o.getvalue()

    def test_install_adopts_without_restart(self):
        contents={n:(PROJECT/n).read_bytes() for n in ("llama-mx150-manager","install.sh","llama-cuda-update.sh","llama-server.service")}
        contents["llama-server.service"]=self.raw.encode()
        with patch.object(m,"package_bytes",return_value=contents):
            self.cli("--install")
        self.assertTrue(m.COMMAND.is_file());self.assertTrue(m.UPDATER.is_file())
        self.assertEqual(m.UNITFILE.read_text(),self.raw)
        self.assertTrue(self.active)
        self.assertFalse(any(c[:3]==("systemctl","--user","stop") or c[:3]==("systemctl","--user","start") for c in self.calls))

    def test_fresh_install_invokes_existing_installer(self):
        m.UNITFILE.unlink();self.active=False;self.enabled=False
        contents={n:(PROJECT/n).read_bytes() for n in ("llama-mx150-manager","install.sh","llama-cuda-update.sh","llama-server.service")}
        contents["llama-server.service"]=self.raw.encode()
        old_run=self.fake_run
        def fake(*cmd,**kw):
            if str(cmd[0])=="bash" and cmd[-1]=="--install":
                m.UNITFILE.write_text(self.raw);self.active=True;self.enabled=True
                return subprocess.CompletedProcess(cmd,0,"","")
            return old_run(*cmd,**kw)
        with patch.object(m,"package_bytes",return_value=contents),patch.object(m,"run",fake):
            self.cli("--install")
        self.assertTrue(m.COMMAND.exists());self.assertTrue(self.active);self.assertTrue(self.enabled)

    def test_stop_start_separate_enable_disable(self):
        self.cli("--stop");self.assertFalse(self.active);self.assertTrue(self.enabled)
        self.cli("--disable");self.assertFalse(self.enabled);self.assertFalse(self.active)
        self.cli("--start");self.assertTrue(self.active);self.assertFalse(self.enabled)
        self.cli("--enable");self.assertTrue(self.enabled);self.assertTrue(self.active)

    def test_enable_does_not_start(self):
        self.active=False;self.enabled=False
        self.cli("--enable");self.assertTrue(self.enabled);self.assertFalse(self.active)

    def test_get_set_reset_params(self):
        self.assertIn("32768",self.cli("--get-params"))
        self.cli("--set-params","context=8192","gpu_layers=12")
        cfg=m.parse_unit(m.UNITFILE.read_text());self.assertEqual(cfg["params"]["context"],8192)
        self.assertTrue(self.active);self.assertTrue(self.enabled)
        self.cli("--reset-params");self.assertEqual(m.parse_unit(m.UNITFILE.read_text())["params"],m.DEFAULTS)

    def test_failed_parameter_change_restores_exact_unit(self):
        self.fail_smoke=True;self.cli("--set-params","gpu_layers=17",error="previous unit restored")
        self.assertEqual(m.UNITFILE.read_text(),self.raw);self.assertTrue(self.active);self.assertTrue(self.enabled)

    def test_busy_change_refuses(self):
        self.busy=True
        self.cli("--set-params","gpu_layers=17",error="busy")
        self.assertEqual(m.UNITFILE.read_text(),self.raw);self.assertTrue(self.active)

    def test_rollback_settings(self):
        self.cli("--set-params","context=4096")
        self.cli("--rollback"); self.assertEqual(m.UNITFILE.read_text(),self.raw)

    def test_set_model_retains_alias(self):
        self.cli("--set-model","unsloth/Qwen3.5-2B-GGUF:Q4_K_M")
        new=m.parse_unit(m.UNITFILE.read_text())
        self.assertEqual(new["model"],"unsloth/Qwen3.5-2B-GGUF:Q4_K_M")
        self.assertEqual(new["alias"],"qwen3.5-4b")
        self.cli("--rollback");self.assertEqual(m.UNITFILE.read_text(),self.raw)

    def test_stopped_parameter_change_and_pending_start_failure(self):
        self.active=False;self.enabled=False
        self.cli("--set-params","context=8192");self.assertFalse(self.active)
        self.assertTrue(m.load_json(m.PREVIOUS)["pending"])
        self.fail_smoke=True;self.cli("--start",error="previous configuration restored")
        self.assertFalse(self.active);self.assertEqual(m.UNITFILE.read_text(),self.raw)
        self.assertFalse(self.enabled)

    def test_external_effective_service_rejected(self):
        self.external=True;self.cli("--set-params","context=8192",error="Different service")
        self.assertEqual(m.UNITFILE.read_text(),self.raw)

    def test_custom_dropin_rejected_but_generic_fedora_allowed(self):
        self.dropins="/usr/lib/systemd/user/service.d/10-timeout-abort.conf";self.cli("--get-params")
        self.dropins="/home/coskun/.config/systemd/user/llama-server.service.d/custom.conf"
        self.cli("--set-params","context=8192",error="Custom service drop-in")

    def test_update_and_build_rollback(self):
        self.next_build="b13712";self.cli("--update");self.assertEqual(m.build_tag(),"b13712")
        self.cli("--rollback");self.assertEqual(m.build_tag(),"b13710");self.assertTrue(self.active)

    def test_update_stopped_refused_before_download(self):
        self.active=False;self.cli("--update",error="Start the service")
        self.assertFalse(any(c[-1]=="--apply" for c in self.calls))

    def test_rollback_failure_recovers_current_build(self):
        self.next_build="b13712";self.cli("--update");self.fail_smoke=True
        self.cli("--rollback",error="original build recovered")
        self.assertEqual(m.build_tag(),"b13712");self.assertTrue(self.active)

    def test_benchmark_matches_previous(self):
        self.cli("--test")
        self.assertIn("Previous matching build",self.cli("--test"))
        self.cli("--set-params","context=8192")
        self.assertIn("No verified matching prior test",self.cli("--test"))
        self.assertEqual(len(m.HISTORY.read_text().splitlines()),3)

    def test_benchmark_rejects_cached(self):
        orig=self.fake_api
        def api(path,data=None,timeout=10):
            r=orig(path,data,timeout)
            if path=="/completion":r["timings"]["cache_n"]=1
            return r
        with patch.object(m,"api",api):
            self.cli("--test",error="Incomplete/cached")
        self.assertFalse(m.HISTORY.exists())

    def test_model_identity_rejects_outside_cache(self):
        p=self.base/"secret";p.write_bytes(b"GGUFsecret")
        self.assertIsNone(m.verified_model_identity(str(p)))
        self.assertIsNotNone(m.verified_model_identity(str(self.weight)))

    def test_self_update_preserves_service(self):
        initial=m.UNITFILE.read_bytes();data={n:(PROJECT/n).read_bytes() for n in ("llama-mx150-manager","install.sh","llama-cuda-update.sh","llama-server.service")}
        with patch.object(m,"github_json",return_value={"sha":"a"*40}),patch.object(m,"fetch_source",side_effect=lambda n,r:data[n].replace(b"/opt/llama.cpp-cuda",str(m.ROOT).encode()) if n.endswith(".service") else data[n]):
            self.cli("--self-update")
        self.assertTrue(m.COMMAND.exists());self.assertTrue(m.UPDATER.exists());self.assertEqual(m.UNITFILE.read_bytes(),initial)

    def test_no_writes_dry_run_invalid(self):
        self.cli("--set-params","context=999999","--dry-run")
        self.assertEqual(m.UNITFILE.read_text(),self.raw)
        self.cli("--set-params","context=999999",error="Invalid context")
        self.assertFalse(m.PREVIOUS.exists())

    def test_port_conflict(self):
        self.active=False;self.port=False
        self.cli("--start",error="occupied");self.assertFalse(self.active)

if __name__=="__main__":unittest.main(verbosity=2)
