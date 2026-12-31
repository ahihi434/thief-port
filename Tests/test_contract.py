import hashlib
import json
import struct
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[1]
CONTRACTS = ROOT / "Contracts"


def read(name):
    return json.loads((CONTRACTS / name).read_text(encoding="utf-8"))


def test_schema_and_refs():
    for name in ("manifest", "scene"):
        doc = read(name + ".schema.json")
        Draft202012Validator.check_schema(doc)
        assert doc["properties"]["version"] == {"const": 1}
        assert not Draft202012Validator(doc).is_valid({})
        stack = [doc]
        while stack:
            node = stack.pop()
            if isinstance(node, list):
                stack.extend(node)
            if isinstance(node, dict):
                if "$ref" in node:
                    assert node["$ref"].startswith("#/$defs/")
                    assert node["$ref"][8:] in doc["$defs"]
                if node.get("type") == "object":
                    assert node["additionalProperties"] is False
                    assert set(node["required"]) == set(node["properties"])
                stack.extend(node.values())


def test_paths_and_identity():
    defs = read("manifest.schema.json")["$defs"]
    valid = Draft202012Validator(defs["path"]).is_valid
    for path in ("../", "/level2", "level2", "heists/../scene.json",
                 "heists/2/scene.json\n", "C:\\", "heists//scene.json"):
        assert not valid(path)
    assert valid("heists/2/scene.json")
    assert valid("objects/" + hashlib.sha256(b"").hexdigest() + ".mesh")
    identity = Draft202012Validator(read("scene.schema.json")["$defs"]["id"])
    assert identity.is_valid("0:9223372036854775807")
    for bad in (None, 1, "0:0", "01:1", "1:00", "1:+2"):
        assert not identity.is_valid(bad)


def test_binary_abi():
    spec = read("mesh.layout.json")
    for key, fmt, size in (("header", "<4sHH8I6f", 64),
                           ("vertex", "<8f", 32), ("range", "<III", 12)):
        table = spec[key]
        assert table["format"] == fmt
        offset = 0
        for field in table["fields"]:
            assert field["offset"] == offset
            offset += struct.calcsize("<" + field["format"])
        assert offset == struct.calcsize(fmt) == table["bytes"] == size
    assert spec["magic"] == "GDM1" and spec["version"] == 1


def test_integrity_lock():
    files = sorted(CONTRACTS.glob("*.json"))
    assert len(files) == 3
    assert (ROOT / "contracts.sha256").read_text().splitlines() == [
        hashlib.sha256(p.read_bytes()).hexdigest() + "  Contracts/" + p.name
        for p in files
    ]


def test_project_boundary():
    project = yaml.safe_load((ROOT / "project.yml").read_text())
    target = project["targets"]["ContractProbe"]
    assert target["platform"] == "iOS"
    assert [item["path"] for item in target["sources"]] == ["Probe", "Contracts"]
    assert sorted(p.name for p in (ROOT / "Probe").iterdir()) == ["Probe.swift"]
    assert len(list(CONTRACTS.iterdir())) == 3
    workflow = yaml.safe_load((ROOT / ".github/workflows/ios-build.yml").read_text())
    assert workflow["permissions"] == {"contents": "read"}
    job = workflow["jobs"]["probe"]
    assert job["runs-on"].startswith("macos-")
    assert job["steps"][-1]["with"]["if-no-files-found"] == "error"
