#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Collect dependency license evidence; not a legal compatibility verdict."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
from urllib.parse import urljoin, urlsplit, unquote


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    config = Path(".dart_tool/package_config.json").resolve()
    data = json.loads(config.read_text(encoding="utf-8"))
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    entries = []
    for package in sorted(data["packages"], key=lambda p: p["name"]):
        name = package["name"]
        if not re.fullmatch(r"[a-zA-Z0-9_]+", name):
            raise ValueError("Invalid package name")
        uri = urlsplit(urljoin(config.as_uri(), package["rootUri"]))
        if uri.scheme != "file" or uri.netloc:
            raise ValueError("Expected local package")
        root = Path(unquote(uri.path))
        evidence = []
        for source in sorted(root.glob("*")):
            if not source.is_file() or source.is_symlink() or not re.fullmatch(
                r"(LICENSE|LICENCE|COPYING|NOTICE)([._-][A-Za-z0-9._-]+)?", source.name, re.I
            ) or source.stat().st_size > 2 * 1024 * 1024:
                continue
            target = output / "dart" / name / source.name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            evidence.append({
                "file": target.relative_to(output).as_posix(),
                "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
            })
        entries.append({"package": name, "licenseEvidence": evidence,
                        "reviewRequired": not bool(evidence)})
    rpm = subprocess.run(
        ["rpm", "-qa", "--qf", "%{NAME}\t%{VERSION}-%{RELEASE}\t%{LICENSE}\n"],
        check=True, capture_output=True, text=True
    )
    (output / "fedora-rpm.tsv").write_text(
        "package\tversion\tdeclared_license\n" + "".join(sorted(rpm.stdout.splitlines(keepends=True))),
        encoding="utf-8",
    )
    report = {
        "scope": "resolved Dart packages and installed Fedora build-environment RPM declarations",
        "warning": "Evidence only. Does not determine runtime linkage, redistribution obligations, or legal compatibility.",
        "packages": entries,
        "missingEvidence": [entry["package"] for entry in entries if entry["reviewRequired"]],
    }
    (output / "inventory.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"License evidence: {len(entries)} Dart packages; {len(report['missingEvidence'])} need review.")


if __name__ == "__main__":
    main()
