#!/usr/bin/env python3
"""Check a skill folder against the Agent Skills spec (agentskills.io/specification).
Usage: python3 tests/validate_skill.py flagsmith-run-experiment"""
import pathlib
import re
import sys

d = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "flagsmith-run-experiment").resolve()
text = (d / "SKILL.md").read_text()
m = re.match(r"^---\n(.*?)\n---\n(.*)$", text, re.S)
if not m:
    sys.exit("✗ SKILL.md must start with YAML frontmatter between --- lines")
front, body = m.group(1), m.group(2)

fields, key = {}, None
for line in front.splitlines():
    if re.match(r"^[a-z-]+:", line):
        key, _, val = line.partition(":")
        fields[key] = val.strip()
    elif key == "metadata" and line.startswith("  "):
        k, _, v = line.strip().partition(":")
        fields.setdefault("_metadata", {})[k] = v.strip()

name, desc = fields.get("name", ""), fields.get("description", "")
checks = [
    ("name is 1-64 chars of a-z, 0-9 and hyphens", bool(re.fullmatch(r"[a-z0-9-]{1,64}", name))),
    ("name has no leading, trailing or double hyphen", not (name.startswith("-") or name.endswith("-") or "--" in name)),
    ("name matches the folder", name == d.name),
    ("description is 1-1024 chars", 0 < len(desc) <= 1024),
    ("compatibility is at most 500 chars", len(fields.get("compatibility", "")) <= 500),
    ("only spec fields in frontmatter", set(k for k in fields if not k.startswith("_")) <= {"name", "description", "license", "compatibility", "metadata", "allowed-tools"}),
    ("SKILL.md under 500 lines", len(text.splitlines()) < 500),
    ("body under ~5000 tokens", len(body) // 4 < 5000),
    ("every linked file exists", all((d / p).exists() for p in re.findall(r"\]\(((?:references|scripts|assets)/[^)]+)\)", text))),
    ("every script is executable", all(p.stat().st_mode & 0o111 for p in (d / "scripts").glob("*.sh"))),
]
ok = True
for label, passed in checks:
    print(("✓ " if passed else "✗ ") + label)
    ok &= passed
print(f"SKILL.md ≈ {len(text) // 4} tokens")
sys.exit(0 if ok else 1)
