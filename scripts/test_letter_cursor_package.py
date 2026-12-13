#!/usr/bin/env python3
"""Verify the independently built letter-cursor package and its registry entry."""
import hashlib
from pathlib import Path
import zipfile
import json

import build_registry
import novaplugin


def main():
    root = Path(__file__).resolve().parent.parent
    source = root / "plugins" / "keymap-letter-cursor"
    package = root / "dist" / "keymap-letter-cursor.novaplugin"
    files, manifest_text, errors = novaplugin.read_folder(source)
    assert not errors, errors
    manifest, errors, warnings = novaplugin.check(
        files, manifest_text, novaplugin.load_syllables(root / "scripts" / "nova_quanpin.txt"),
        folder_name=source.name,
    )
    assert not errors, errors
    assert not warnings, warnings
    assert set(files) == {"README.md", "hook.lua"}, "No helper, DLL, or other payload is allowed"
    assert not manifest.get("capabilities"), "The plugin must not add a capability"
    settings = manifest["settings"]
    assert settings["modifier"]["options"] == "ctrl:Ctrl|alt:Alt|off:关闭"
    for name, value in {"modifier": "ctrl", "mode": "before",
                        "scope": "matched", "hook": "false",
                        "elevated": "false"}.items():
        assert settings[name]["default"] == value, (name, settings[name])
    # 两个开关都默认关闭：普通钩子决定是否接管，高权限开关只负责请求 UAC。
    assert set(settings) == {"modifier", "mode", "scope", "hook",
                             "elevated"}, sorted(settings)
    assert set(manifest["files"]) == set(files)
    for name, data in files.items():
        assert manifest["files"][name] == hashlib.sha256(data).hexdigest(), name
    payload = package.read_bytes()
    with zipfile.ZipFile(package) as archive:
        names = archive.namelist()
        assert len(names) == 3 and set(names) == {"manifest.yaml", *files}
        assert archive.testzip() is None
        assert archive.read("manifest.yaml").decode("utf-8") == manifest_text
        for name, data in files.items():
            assert archive.read(name) == data, name
        for entry in archive.infolist():
            assert entry.date_time == build_registry.FIXED_ZIP_TIME
            assert entry.external_attr >> 16 == 0o644
    assert payload == build_registry.build_deterministic_zip(manifest_text, files)
    registry = json.loads((root / "registry.json").read_text(encoding="utf-8"))
    records = [record for record in registry["plugins"] if record["id"] == source.name]
    expected = build_registry.build_plugin_record(
        manifest, files, "dist/" + package.name, payload,
    )
    assert records == [expected], "The registry must contain exactly the sealed package"
    print("letter cursor package: seal, manifest, exact payload, deterministic ZIP and registry passed")
    print(f"{package.resolve()}\nSHA256 {hashlib.sha256(payload).hexdigest()} ({len(payload)} bytes)")


if __name__ == "__main__":
    main()
