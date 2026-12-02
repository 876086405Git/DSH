#!/usr/bin/env python3
"""Build the desktop task fixture from this checkout, without an Android SDK."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
PHONE = "app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/"
BENCHMARK = "app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/phone/benchmark/"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--part", choices=("native", "dart", "all"), default="all")
    parser.add_argument("--kotlinc", default="kotlinc")
    parser.add_argument("--kotlin-heap-mib", type=int, default=384)
    parser.add_argument("--dart", default="dart")
    parser.add_argument("--packages", type=Path)
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=REPO, text=True).strip()

    def source(path):
        local = REPO / path
        return local.read_bytes() if local.exists() else subprocess.check_output(["git", "show", f"{head}:{path}"], cwd=REPO)

    def record(path, data):
        return {"path": path, "sha256": hashlib.sha256(data).hexdigest()}

    if args.part in ("native", "all"):
        dest = out / "native"
        dest.mkdir(exist_ok=True)
        paths = HERE.joinpath("native-inputs.txt").read_text().splitlines()
        paths += [BENCHMARK + name + ".kt" for name in (
            "BenchmarkClock", "ScriptedPhoneDriver", "PhoneDeviceBenchmarks", "PhonePlanRequests",
            "PhoneBenchmarkFixture", "PhoneTaskBenchmarkPeer", "PhoneDelayBenchmark",
        )]
        files, manifest = [], []
        for path in paths:
            data = source(path)
            if "/src/main/" in path:
                assert data == subprocess.check_output(["git", "show", f"{head}:{path}"], cwd=REPO), path
            target = dest / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            files.append(str(target))
            manifest.append(record(path, data))
        # This leaf object has no Android dependency. Keep its actual source;
        # the platform transport types elsewhere in its file are not exercised.
        reasons_path = PHONE + "background/PrivilegedProtocol.kt"
        text = source(reasons_path).decode()
        block = text[text.index("object Reasons {"):]
        block = block[:re.search(r"(?m)^}", block).end()]
        reasons = "package io.github.ccch1mneyyy.dsh_app.phone.background\n\n" + block + "\n"
        reasons_file = dest / "Reasons.kt"
        reasons_file.write_text(reasons)
        files.append(str(reasons_file))
        manifest.append(record(reasons_path + "#Reasons", reasons.encode()))
        # These 25 scenarios do not invoke the Android skill service. Only its
        # client token type is needed by the real task/session interfaces.
        unused = dest / "UnusedPhoneSkillDrafts.kt"
        unused.write_text("package io.github.ccch1mneyyy.dsh_app.phone.skills\n"
                          "internal class PhoneSkillDrafts { class Client internal constructor(internal val issuer: Any) { internal var active = true } }\n")
        files.append(str(unused))
        manifest.append(record("compile-only/UnusedPhoneSkillDrafts.kt", unused.read_bytes()))
        command = [args.kotlinc, *files, "-jvm-target", "17", "-include-runtime", "-d", str(out / "benchmark.jar")]
        java_opts = f"-Xmx{args.kotlin_heap_mib}m -XX:-UsePerfData"
        (out / "native-inputs.json").write_text(json.dumps({"head": head, "inputs": manifest, "command": command, "java_opts": java_opts}, indent=2) + "\n")
        subprocess.run(command, check=True, env={**os.environ, "JAVA_OPTS": java_opts})

    if args.part in ("dart", "all"):
        if args.packages is None:
            parser.error("--packages must point to an existing resolved Dart package configuration")
        dest = out / "dart"
        dest.mkdir(exist_ok=True)
        manifest = []
        for path in HERE.joinpath("dart").glob("*.dart"):
            shutil.copyfile(path, dest / path.name)
            manifest.append(record(str(path.relative_to(REPO)), path.read_bytes()))
        operator = dest / "operator"
        operator.mkdir(exist_ok=True)
        for path in REPO.joinpath("app/lib/phone/operator").glob("*.dart"):
            data = path.read_bytes()
            relative = str(path.relative_to(REPO))
            assert data == subprocess.check_output(["git", "show", f"{head}:{relative}"], cwd=REPO), relative
            (operator / path.name).write_bytes(data)
            manifest.append(record(relative, data))
        packages = json.loads(args.packages.read_text())
        replacements = {
            "flutter": HERE / "dart/flutter",
            "dsh_client": REPO / "packages/dsh_client",
        }
        for name, root in replacements.items():
            entries = [row for row in packages["packages"] if row["name"] == name]
            if not entries:
                entries = [{"name": name, "packageUri": "lib/", "languageVersion": "3.11"}]
                packages["packages"].extend(entries)
            entries[0]["rootUri"] = root.resolve().as_uri() + "/"
        for row in packages["packages"]:
            if not row["rootUri"].startswith("file:"):
                row["rootUri"] = (args.packages.resolve().parent / row["rootUri"]).resolve().as_uri() + "/"
        config = dest / "package_config.json"
        config.write_text(json.dumps(packages, indent=2) + "\n")
        command = [args.dart, "compile", "kernel", "--packages=" + str(config), str(dest / "worker.dart"), "-o", str(out / "worker.dill")]
        manifest.append(record("fixture/flutter/services.dart", (HERE / "dart/flutter/lib/services.dart").read_bytes()))
        (out / "dart-inputs.json").write_text(json.dumps({"head": head, "inputs": manifest, "command": command}, indent=2) + "\n")
        subprocess.run(command, check=True)


if __name__ == "__main__":
    main()
