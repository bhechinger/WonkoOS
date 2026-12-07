import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


makefile, *packs = sys.argv[1:]
profile_root = "/nix/var/nix/profiles/per-user/root/minecraft-"
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    (root / "Makefile").write_text(re.sub(
        r"^override HOST :=.*$", "override HOST := deepthought",
        Path(makefile).read_text(), flags=re.MULTILINE,
    ))
    bin_dir = root / "bin"
    bin_dir.mkdir()
    ssh = bin_dir / "ssh"
    ssh.write_text(f"#!{sys.executable}\n" + '''
import json
import os
from pathlib import Path
import sys

args = sys.argv[sys.argv.index("wonko@bob.4amlunch.net") + 1:]
state_file = Path(os.environ["STATE_FILE"])
state = json.loads(state_file.read_text())
if args[0] == "readlink":
    value = args[2]
    for key, target in state.items():
        if isinstance(target, str) and (value == key or value.startswith(key + "/")):
            value = target + value[len(key):]
            break
    print(Path(value).resolve(strict=True))
elif args[:2] == ["sudo", "nix-env"]:
    profile = args[args.index("--profile") + 1]
    if os.environ.get("FAIL_WEB") and profile.endswith("minecraft-site"):
        sys.exit(23)
    if "--rollback" in args:
        value = os.environ["PREVIOUS_PACK"]
        action = "rollback"
    else:
        value = args[args.index("--set") + 1]
        # nix-env truncates store subpaths; callers must resolve web symlinks first.
        assert not value.startswith("/nix/var/nix/profiles/")
        assert Path(value) == Path(value).resolve(strict=True)
        value = str(Path(value).resolve(strict=True))
        action = "set"
    state[profile] = value
    state["events"].append([action, profile, value])
elif args[:3] == ["sudo", "systemctl", "restart"]:
    state["events"].append(["restart", args[3]])
else:
    raise AssertionError(args)
state_file.write_text(json.dumps(state))
''')
    ssh.chmod(0o755)
    state_file = root / "state.json"
    previous_web = root / "previous-web"
    previous_web.mkdir()
    previous = root / "previous-pack"
    previous.mkdir()
    (previous / "web").symlink_to(previous_web)
    legacy = root / "legacy-pack"
    legacy.mkdir()
    systemctl = root / "systemctl"
    systemctl.write_text('#!/bin/sh\n[ "$MC_ACTIVE" = 1 ]\n')
    systemctl.chmod(0o755)

    for name, pack_path in zip(packs[::2], packs[1::2]):
        pack = Path(pack_path)
        web = str((pack / "web").resolve(strict=True))
        assert "4amlunch Minecraft servers" in (pack / "web/index.html").read_text()
        (root / f"result-minecraft-{name}").symlink_to(pack)

        # Exercise the shipped application with temporary data and mocked service state.
        data = root / name
        data.mkdir()
        stdin = root / f"{name}.stdin"
        application = root / f"apply-{name}"
        application.write_text((pack / "apply-whitelist").read_text()
            .replace(f"/var/lib/minecraft/{name}", str(data))
            .replace(f"/run/minecraft/{name}.stdin", str(stdin))
            .replace("-o minecraft -g minecraft", "")
            .replace("systemctl is-active", f"{systemctl} is-active"))
        application.chmod(0o755)
        for active in ["1", "0"]:
            (data / "whitelist.json").write_text('[{"name":"stale-player"}]')
            stdin.write_text("")
            subprocess.run([application], env=os.environ | {"MC_ACTIVE": active}, check=True)
            assert json.loads((data / "whitelist.json").read_text()) == []
            commands = stdin.read_text().splitlines()
            if active == "1":
                assert commands[0] == "whitelist reload"
                assert all(re.fullmatch(r"whitelist add [A-Za-z0-9_]{3,16}", command)
                           for command in commands[1:]), commands
            else:
                assert commands == [], commands

        profile = profile_root + name
        site_profile = profile_root + "site"

        def run(target, current_pack, current_web, fail_web=False, previous_pack=previous):
            state_file.write_text(json.dumps({
                profile: current_pack, site_profile: current_web, "events": [],
            }))
            result = subprocess.run(
                ["make", "--no-print-directory", "-o", f"stage-{name}", target],
                cwd=root, capture_output=True, text=True,
                env=os.environ | {
                    "PATH": f"{bin_dir}:" + os.environ["PATH"],
                    "STATE_FILE": str(state_file), "PREVIOUS_PACK": str(previous_pack),
                    "FAIL_WEB": "1" if fail_web else "",
                },
            )
            return result, json.loads(state_file.read_text())

        result, state = run(f"deploy-{name}", str(previous), str(previous_web))
        assert result.returncode == 0, result.stderr
        assert state["events"] == [
            ["set", site_profile, web], ["set", profile, str(pack)],
            ["restart", f"minecraft-server-{name}.service"],
        ], state
        result, state = run(f"deploy-{name}", str(pack), web)
        assert result.returncode == 0 and state["events"] == [], (result.stderr, state)
        result, state = run(f"deploy-{name}", str(pack), str(previous_web))
        assert result.returncode == 0 and state["events"] == [["set", site_profile, web]], state
        result, state = run(f"deploy-{name}", str(previous), str(previous_web), fail_web=True)
        assert result.returncode != 0 and state["events"] == [], (result.stderr, state)
        result, state = run(f"rollback-{name}", str(pack), web)
        assert result.returncode == 0, result.stderr
        assert state["events"] == [
            ["rollback", profile, str(previous)], ["set", site_profile, str(previous_web)],
            ["restart", f"minecraft-server-{name}.service"],
        ], state
        result, state = run(f"rollback-{name}", str(pack), web, fail_web=True)
        assert result.returncode != 0, result.stderr
        assert state[profile] == str(pack) and state[site_profile] == web
        assert state["events"] == [
            ["rollback", profile, str(previous)], ["set", profile, str(pack)],
        ], state
        result, state = run(f"rollback-{name}", str(pack), web, previous_pack=legacy)
        assert result.returncode != 0, result.stderr
        assert state[profile] == str(pack) and state[site_profile] == web
        assert state["events"] == [
            ["rollback", profile, str(legacy)], ["set", profile, str(pack)],
        ], state
