#!/usr/bin/env python3
"""Contract checks for the skills-only web connector packages.

Validates the two real package roots and their Claude/Agents catalog entries,
then reruns the same validator against isolated tempfile fixtures for the
required failure modes. Standard library only; never calls a live connector.
"""
from __future__ import annotations

import json
import os
import re
import runpy
import stat
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
FIXTURE_VERSION = "0.1.0"
FIXTURE_DATE = "2026-11-29"
TARGET_SKILL_DESCRIPTION = 180
BUDGET = runpy.run_path(str(REPO / "scripts" / "lint-skill-descriptions.py"))
MAX_SKILL_DESCRIPTION = BUDGET["DEFAULT_MAX_SKILL"]

EXPECTED_FILES = {
    ".claude-plugin/plugin.json",
    ".codex-plugin/plugin.json",
    "README.md",
    "CHANGELOG.md",
}

FORBIDDEN_MANIFEST_KEYS = {"mcpServers", "apps", "hooks"}
FORBIDDEN_FILE_NAMES = {
    ".mcp.json",
    "mcp.json",
    "codex-mcp.json",
    "hooks.json",
    "apps.json",
    ".app.json",
}
FORBIDDEN_SUFFIXES = {
    ".sh",
    ".bash",
    ".zsh",
    ".py",
    ".js",
    ".mjs",
    ".cjs",
    ".command",
    ".bat",
    ".ps1",
    ".exe",
}

COMMON_SKILL = (
    "already advertised",
    "skills-only",
    "does not grant service access",
    "outside",
    "stop after an authorization failure",
    "never read or copy credentials or switch identities",
    "OAuth",
)
COMMON_README = (
    "skills-only",
    "does not grant service access",
    "unverified",
    "exact label",
    "attended import migration",
    "migration",
    "retire",
    "operator",
    "outside",
    "no connector configuration",
)

PACKAGE_SPECS = {
    "grok-search-web": {
        "skill_needles": COMMON_SKILL
        + (
            "web_search",
            "get_sources",
            "plan_intent",
            "optional",
            "upstream_error",
            "upstream_empty",
            "https://search.karldigi.dev/mcp",
            "cite each source by title and URL",
            "confirmed failure response permits one retry",
            "ambiguous transport failure stops for reconciliation",
        ),
        "card_needles": ("skills-only", "does not grant service access", "outside chat", "OAuth"),
        "capabilities": ("Read",),
        "readme_needles": COMMON_README
        + (
            "https://search.karldigi.dev/mcp",
            "web_search",
            "get_sources",
        ),
    },
    "cursor-box-channel-web": {
        "skill_needles": COMMON_SKILL
        + (
            "attended-only",
            "schemas",
            "target",
            "bridge_status",
            "list_replies",
            "read-only",
            "`ask`",
            "`post_message`",
            "`reply`",
            "`claim`",
            "explicit operator approval in this conversation",
            "approval covers one call",
            "external state",
            "single writer",
            "never replay",
            "uncertain",
            "wait_seconds",
            "at 15 or less",
            "final:false",
            "not the answer",
            "no local helper",
            "CDP",
            "Origin Bearer",
            "unverified",
            "gateway",
            "https://github.com/karlorz/cursor-box-channel",
        ),
        "card_needles": ("skills-only", "does not grant service access", "outside chat", "OAuth", "explicit operator approval", "unverified"),
        "capabilities": ("Read", "Write"),
        "readme_needles": COMMON_README
        + (
            "https://github.com/karlorz/cursor-box-channel",
            "Origin Bearer",
            "OAuth",
            "gateway",
            "attended",
            "CDP",
        ),
    },
}

FIXTURE_NAME = "demo-web"


def load_json(path: Path) -> object:
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def collect_paths(root: Path) -> list[Path]:
    paths: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        for dirname in list(dirnames):
            path = Path(dirpath) / dirname
            paths.append(path)
            if path.is_symlink():
                dirnames.remove(dirname)
        for filename in filenames:
            paths.append(Path(dirpath) / filename)
    return paths


def walk_keys(value: object):
    if isinstance(value, dict):
        for key, child in value.items():
            yield key
            yield from walk_keys(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk_keys(child)


def frontmatter(path: Path) -> tuple[dict[str, str], str]:
    text = path.read_text(encoding="utf-8")
    if not text.startswith("---\n"):
        raise ValueError(f"{path}: missing frontmatter")
    end = text.find("\n---", 4)
    if end < 0:
        raise ValueError(f"{path}: missing frontmatter terminator")
    fields: dict[str, str] = {}
    for line in text[4:end].splitlines():
        if ":" not in line:
            continue
        key, value = line.split(":", 1)
        fields[key.strip()] = value.strip().strip("\"'")
    fields["description"] = BUDGET["extract_description"](text) or ""
    return fields, text[end + 4 :]


def validate_manifest(path: Path, name: str, version: str, errors: list[str]) -> None:
    try:
        data = load_json(path)
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"{path}: invalid JSON: {exc}")
        return
    if not isinstance(data, dict):
        errors.append(f"{path}: manifest must be a JSON object")
        return
    if data.get("name") != name:
        errors.append(f"{path}: name must be {name}")
    if data.get("version") != version:
        errors.append(f"{path}: version must be {version}")
    if data.get("skills") != "./skills/":
        errors.append(f"{path}: skills must be ./skills/")
    description = data.get("description")
    if not isinstance(description, str) or not description.strip():
        errors.append(f"{path}: description must be a non-empty string")
    for key in walk_keys(data):
        if key in FORBIDDEN_MANIFEST_KEYS:
            errors.append(f"{path}: forbidden manifest key {key}")


def validate_package(
    root: Path,
    name: str,
    *,
    skill_needles: tuple[str, ...] = (),
    readme_needles: tuple[str, ...] = (),
    card_needles: tuple[str, ...] = (),
    capabilities: tuple[str, ...] = (),
) -> list[str]:
    errors: list[str] = []
    if root.is_symlink():
        return [f"{root}: symlink is not allowed"]
    if not root.is_dir():
        return [f"{root}: missing package root"]

    paths = collect_paths(root)
    for path in paths:
        if path.is_symlink():
            errors.append(f"{path}: symlink is not allowed")

    files = [path for path in paths if path.is_file() and not path.is_symlink()]
    for path in files:
        rel = path.relative_to(root).as_posix()
        if path.name in FORBIDDEN_FILE_NAMES or path.suffix in FORBIDDEN_SUFFIXES:
            errors.append(f"{root}: forbidden file {rel}")
        if path.stat().st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH):
            errors.append(f"{root}: executable file {rel}")
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            errors.append(f"{root}: non-text file {rel}")
            continue
        if text.startswith("#!"):
            errors.append(f"{root}: executable content {rel}")
        if "../" in text:
            errors.append(f"{root}: outside relative path in {rel}")
        for target in re.findall(r"\]\(([^)]+)\)", text):
            if target.strip().startswith("/"):
                errors.append(f"{root}: absolute link path in {rel}: {target.strip()}")

    expected = EXPECTED_FILES | {f"skills/{name}/SKILL.md"}
    actual = {path.relative_to(root).as_posix() for path in files}
    for rel in sorted(actual - expected):
        errors.append(f"{root}: unexpected file {rel}")
    for rel in sorted(expected - actual):
        errors.append(f"{root}: missing file {rel}")

    expected_dirs = {".claude-plugin", ".codex-plugin", "skills", f"skills/{name}"}
    actual_dirs = {
        path.relative_to(root).as_posix()
        for path in paths
        if path.is_dir() and not path.is_symlink()
    }
    for rel in sorted(actual_dirs - expected_dirs):
        errors.append(f"{root}: unexpected directory {rel}")
    for rel in sorted(expected_dirs - actual_dirs):
        errors.append(f"{root}: missing directory {rel}")

    try:
        version = load_json(root / ".claude-plugin" / "plugin.json")["version"]
    except (OSError, ValueError, KeyError, TypeError):
        version = ""
    if not isinstance(version, str) or not re.fullmatch(r"\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?", version):
        errors.append(f"{root}: invalid package version")
    for kind in (".claude-plugin", ".codex-plugin"):
        validate_manifest(root / kind / "plugin.json", name, version, errors)

    if card_needles:
        card_path = root / ".codex-plugin" / "plugin.json"
        card = load_json(card_path).get("interface", {})
        text = " ".join(str(card.get(key, "")) for key in ("shortDescription", "longDescription"))
        for needle in card_needles:
            if needle.lower() not in text.lower():
                errors.append(f"{card_path}: missing card text {needle!r}")
        if card.get("capabilities") != list(capabilities):
            errors.append(f"{card_path}: capabilities must be {list(capabilities)}")

    skill_path = root / "skills" / name / "SKILL.md"
    if skill_path.is_file() and not skill_path.is_symlink():
        try:
            fields, body = frontmatter(skill_path)
        except ValueError as exc:
            errors.append(str(exc))
        else:
            if fields.get("name") != name:
                errors.append(f"{skill_path}: frontmatter name must be {name}")
            description = fields.get("description", "")
            if not description:
                errors.append(f"{skill_path}: frontmatter description is required")
            elif len(description) > MAX_SKILL_DESCRIPTION:
                errors.append(
                    f"{skill_path}: description {len(description)} chars exceeds "
                    f"{MAX_SKILL_DESCRIPTION}"
                )
            lowered = re.sub(r"\s+", " ", body.lower())
            for needle in skill_needles:
                if needle.lower() not in lowered:
                    errors.append(f"{skill_path}: missing required text {needle!r}")

    readme_path = root / "README.md"
    if readme_path.is_file() and not readme_path.is_symlink():
        text = readme_path.read_text(encoding="utf-8")
        if name not in text:
            errors.append(f"{readme_path}: must mention {name}")
        lowered = re.sub(r"\s+", " ", text.lower())
        for needle in readme_needles:
            if needle.lower() not in lowered:
                errors.append(f"{readme_path}: missing required text {needle!r}")

    changelog_path = root / "CHANGELOG.md"
    if changelog_path.is_file() and not changelog_path.is_symlink():
        text = changelog_path.read_text(encoding="utf-8")
        headings = re.findall(r"^## \[(?!Unreleased\])([^]]+)\] - (\d{4}-\d{2}-\d{2})$", text, re.M)
        if not headings or headings[0][0] != version:
            errors.append(f"{changelog_path}: latest release must match {version}")

    return errors


def _load_catalog(path: Path, errors: list[str]) -> list[object] | None:
    try:
        data = load_json(path)
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"{path}: invalid JSON: {exc}")
        return None
    if not isinstance(data, dict):
        errors.append(f"{path}: catalog must be a JSON object")
        return None
    if data.get("name") != "karlorz-agent-skills":
        errors.append(f"{path}: catalog name must be karlorz-agent-skills")
    plugins = data.get("plugins")
    if not isinstance(plugins, list):
        errors.append(f"{path}: plugins must be a list")
        return None
    return plugins


def validate_catalogs(root: Path, names: list[str]) -> list[str]:
    errors: list[str] = []
    claude_path = root / ".claude-plugin" / "marketplace.json"
    agents_path = root / ".agents" / "plugins" / "marketplace.json"

    claude_plugins = _load_catalog(claude_path, errors)
    if claude_plugins is not None:
        entries = [item for item in claude_plugins if isinstance(item, dict)]
        entry_names = [item.get("name") for item in entries]
        for duplicate in sorted({name for name in entry_names if entry_names.count(name) > 1}):
            errors.append(f"{claude_path}: duplicate plugin name {duplicate}")
        sources = [item.get("source") for item in entries]
        for duplicate in sorted(
            {source for source in sources if isinstance(source, str) and sources.count(source) > 1}
        ):
            errors.append(f"{claude_path}: duplicate plugin source {duplicate}")
        for name in names:
            matches = [item for item in entries if item.get("name") == name]
            if len(matches) != 1:
                errors.append(f"{claude_path}: expected one entry for {name}, got {len(matches)}")
                continue
            entry = matches[0]
            if entry.get("source") != f"./skills/{name}":
                errors.append(f"{claude_path}: {name} source must be ./skills/{name}")
            if entry.get("version") != load_json(root / "skills" / name / ".claude-plugin" / "plugin.json")["version"]:
                errors.append(f"{claude_path}: {name} version must match package")
            if not entry.get("description"):
                errors.append(f"{claude_path}: {name} description is required")

    agents_plugins = _load_catalog(agents_path, errors)
    if agents_plugins is not None:
        entries = [item for item in agents_plugins if isinstance(item, dict)]
        entry_names = [item.get("name") for item in entries]
        for duplicate in sorted({name for name in entry_names if entry_names.count(name) > 1}):
            errors.append(f"{agents_path}: duplicate plugin name {duplicate}")
        source_paths = [
            item.get("source", {}).get("path")
            for item in entries
            if isinstance(item.get("source"), dict)
        ]
        for duplicate in sorted(
            {path for path in source_paths if isinstance(path, str) and source_paths.count(path) > 1}
        ):
            errors.append(f"{agents_path}: duplicate plugin source path {duplicate}")
        for name in names:
            matches = [item for item in entries if item.get("name") == name]
            if len(matches) != 1:
                errors.append(f"{agents_path}: expected one entry for {name}, got {len(matches)}")
                continue
            entry = matches[0]
            source = entry.get("source")
            if (
                not isinstance(source, dict)
                or source.get("source") != "local"
                or source.get("path") != f"./skills/{name}"
            ):
                errors.append(f"{agents_path}: {name} source must be local ./skills/{name}")
            if "version" in entry and entry.get("version") != load_json(root / "skills" / name / ".claude-plugin" / "plugin.json")["version"]:
                errors.append(f"{agents_path}: {name} version must match package")

    return errors


def validate_repo(
    root: Path,
    names: list[str],
    specs: dict[str, dict[str, tuple[str, ...]]] | None = None,
) -> list[str]:
    errors = validate_catalogs(root, names)
    specs = specs if specs is not None else {name: {"skill_needles": (), "readme_needles": (), "card_needles": (), "capabilities": ()} for name in names}
    for name in names:
        spec = specs[name]
        errors.extend(
            validate_package(
                root / "skills" / name,
                name,
                skill_needles=spec["skill_needles"],
                readme_needles=spec["readme_needles"],
                card_needles=spec["card_needles"],
                capabilities=spec["capabilities"],
            )
        )
    return errors


def make_fixture(root: Path) -> None:
    name = FIXTURE_NAME
    package = root / "skills" / name
    manifest = {
        "name": name,
        "version": FIXTURE_VERSION,
        "description": "Fixture skills-only web package.",
        "author": {"name": "karlorz"},
        "license": "MIT",
        "keywords": ["web", "skills-only"],
        "skills": "./skills/",
    }
    for kind in (".claude-plugin", ".codex-plugin"):
        write_json(package / kind / "plugin.json", manifest)
    skill = package / "skills" / name / "SKILL.md"
    skill.parent.mkdir(parents=True, exist_ok=True)
    skill.write_text(
        f"""---
name: {name}
description: Fixture skills-only web package for contract tests.
---

# Fixture

Use only tools already advertised. Ask the operator outside chat. This package
is skills-only and does not grant service access. Never read credentials.
""",
        encoding="utf-8",
    )
    (package / "README.md").write_text(
        f"""# {name}

Skills-only fixture. It ships no connector configuration and does not grant
service access. The exact label is unverified. Keep an attended import
migration and retire the old card only after operator approval outside chat.
""",
        encoding="utf-8",
    )
    (package / "CHANGELOG.md").write_text(
        f"""# Changelog

## [{FIXTURE_VERSION}] - {FIXTURE_DATE}

- Add the initial local fixture.
""",
        encoding="utf-8",
    )
    write_json(
        root / ".claude-plugin" / "marketplace.json",
        {
            "name": "karlorz-agent-skills",
            "plugins": [
                {
                    "name": name,
                    "source": f"./skills/{name}",
                    "description": "Fixture skills-only web package.",
                    "version": FIXTURE_VERSION,
                    "category": "research",
                    "keywords": ["web"],
                }
            ],
        },
    )
    write_json(
        root / ".agents" / "plugins" / "marketplace.json",
        {
            "name": "karlorz-agent-skills",
            "plugins": [
                {
                    "name": name,
                    "source": {"source": "local", "path": f"./skills/{name}"},
                    "policy": {
                        "installation": "AVAILABLE",
                        "authentication": "ON_INSTALL",
                    },
                    "category": "Research",
                }
            ],
        },
    )


class RealPackageContractTest(unittest.TestCase):
    def test_packages_match_contract(self) -> None:
        errors = validate_repo(REPO, list(PACKAGE_SPECS), PACKAGE_SPECS)
        self.assertEqual(errors, [], "\n".join(errors))

    def test_descriptions_are_unique_and_within_target(self) -> None:
        records = {name: desc for name, desc, _ in BUDGET["canonical_records"](REPO, "agent-skills")}
        descriptions: list[str] = []
        for name in PACKAGE_SPECS:
            self.assertIn(name, records)
            description = records[name]
            descriptions.append(description)
            self.assertLessEqual(
                len(description),
                TARGET_SKILL_DESCRIPTION,
                f"{name}: description should stay at or below "
                f"{TARGET_SKILL_DESCRIPTION} chars",
            )
        self.assertEqual(len(set(descriptions)), len(descriptions))
        existing = [
            description
            for name, description in records.items()
            if name not in PACKAGE_SPECS
        ]
        for name, description in zip(PACKAGE_SPECS, descriptions):
            self.assertNotIn(
                description,
                existing,
                f"{name}: description duplicates an existing skill",
            )


class NegativeFixtureTest(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        make_fixture(self.root)
        self.package = self.root / "skills" / FIXTURE_NAME

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def assert_errors(self, needle: str) -> None:
        errors = validate_repo(self.root, [FIXTURE_NAME])
        joined = "\n".join(errors)
        self.assertIn(needle, joined, joined)

    def mutate_json(self, path: Path, mutate) -> None:
        data = load_json(path)
        mutate(data)
        write_json(path, data)

    def test_valid_fixture_passes(self) -> None:
        errors = validate_repo(self.root, [FIXTURE_NAME])
        self.assertEqual(errors, [], "\n".join(errors))

    def test_mcp_manifest_injection_fails(self) -> None:
        def mutate(data: dict) -> None:
            data["mcpServers"] = {"demo": {"command": "npx", "args": ["demo"]}}

        self.mutate_json(self.package / ".claude-plugin" / "plugin.json", mutate)
        self.assert_errors("mcpServers")

    def test_added_mcp_json_fails(self) -> None:
        write_json(self.package / ".mcp.json", {"mcpServers": {}})
        self.assert_errors(".mcp.json")

    def test_duplicate_catalog_name_fails(self) -> None:
        path = self.root / ".claude-plugin" / "marketplace.json"
        data = load_json(path)
        data["plugins"].append(dict(data["plugins"][0]))
        write_json(path, data)
        self.assert_errors("duplicate plugin name")

    def test_skill_name_mismatch_fails(self) -> None:
        skill = self.package / "skills" / FIXTURE_NAME / "SKILL.md"
        skill.write_text(
            skill.read_text(encoding="utf-8").replace(
                f"name: {FIXTURE_NAME}", "name: other-web", 1
            ),
            encoding="utf-8",
        )
        self.assert_errors(f"frontmatter name must be {FIXTURE_NAME}")

    def test_symlink_fails(self) -> None:
        link = self.package / "README-link.md"
        try:
            os.symlink("README.md", link)
        except OSError as exc:
            self.skipTest(f"symlink unavailable: {exc}")
        self.assert_errors("symlink")

    def test_skills_path_outside_package_fails(self) -> None:
        def mutate(data: dict) -> None:
            data["skills"] = "../skills/"

        self.mutate_json(self.package / ".claude-plugin" / "plugin.json", mutate)
        self.assert_errors("skills must be ./skills/")

    def test_outside_relative_path_fails(self) -> None:
        readme = self.package / "README.md"
        readme.write_text(
            readme.read_text(encoding="utf-8") + "\n[outside](../outside.md)\n",
            encoding="utf-8",
        )
        self.assert_errors("outside relative path")

    def test_overlong_description_fails(self) -> None:
        skill = self.package / "skills" / FIXTURE_NAME / "SKILL.md"
        text = skill.read_text(encoding="utf-8")
        text = re.sub(
            r"^description:.*$",
            "description: " + "x" * (MAX_SKILL_DESCRIPTION + 1),
            text,
            count=1,
            flags=re.M,
        )
        skill.write_text(text, encoding="utf-8")
        self.assert_errors(f"exceeds {MAX_SKILL_DESCRIPTION}")

    def test_missing_safety_clause_fails(self) -> None:
        errors = validate_package(self.package, FIXTURE_NAME, skill_needles=("stop after an authorization failure",))
        self.assertTrue(any("missing required text" in error for error in errors))

    def test_folded_overlong_description_fails(self) -> None:
        skill = self.package / "skills" / FIXTURE_NAME / "SKILL.md"
        text = re.sub(r"^description:.*$", "description: >-\n  " + "x" * (MAX_SKILL_DESCRIPTION + 1), skill.read_text(), count=1, flags=re.M)
        skill.write_text(text)
        self.assert_errors(f"exceeds {MAX_SKILL_DESCRIPTION}")

    def test_independent_package_version_bump_passes(self) -> None:
        import shutil
        import subprocess
        scripts = self.root / "scripts"
        scripts.mkdir()
        shutil.copy2(REPO / "scripts" / "bump-version.sh", scripts)
        subprocess.run(["bash", str(scripts / "bump-version.sh"), FIXTURE_NAME, "patch"], check=True, capture_output=True, text=True)
        self.assertEqual(validate_repo(self.root, [FIXTURE_NAME]), [])

    def test_executable_file_fails(self) -> None:
        readme = self.package / "README.md"
        readme.chmod(readme.stat().st_mode | stat.S_IXUSR)
        self.assert_errors("executable file")

    def test_catalog_version_mismatch_fails(self) -> None:
        path = self.root / ".claude-plugin" / "marketplace.json"
        data = load_json(path)
        data["plugins"][0]["version"] = "9.9.9"
        write_json(path, data)
        self.assert_errors("version must match package")


if __name__ == "__main__":
    unittest.main(verbosity=2)
