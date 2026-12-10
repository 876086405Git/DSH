"""Unit tests for tooling/check_docs_hygiene.py.

Run either:
    python3 -m unittest tooling/test_check_docs_hygiene.py
    python3 -m unittest discover -s tooling -p 'test_*.py'
"""

from __future__ import annotations

import contextlib
import io
from pathlib import Path
import sys
import tempfile
import unittest

TOOLING_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLING_DIR.parent
if str(TOOLING_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLING_DIR))

import check_docs_hygiene as hygiene  # noqa: E402


class _TempRepoMixin:
    def make_repo(self) -> Path:
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        root = Path(td.name)
        self.write(root, "AGENTS.md", (
            "# AGENTS.md\n\n"
            "See [arch](docs/architecture.md) and [review](.agents/skills/review/SKILL.md).\n"
            "Run `python3 tooling/check_docs_hygiene.py` and keep `app/build/` untracked.\n"
        ))
        self.write(root, "CONTRIBUTING.md", "# Contributing\n\nSee [AGENTS](AGENTS.md).\n")
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- [Bridge](design/bridge-contract.md)\n"
            "- [OHOS](design/harmonyos/README.md)\n"
        ))
        self.write(root, "docs/design/bridge-contract.md", "# Bridge\n")
        self.write(root, "docs/design/harmonyos/README.md", (
            "# OHOS\n\n- [Runtime](runtime-architecture.md)\n"
        ))
        self.write(root, "docs/design/harmonyos/runtime-architecture.md", "# Runtime\n")
        self.write(root, "docs/maintenance/dsh022-saved-preset-migration.md", "# Migration\n")
        self.write(root, "docs/maintenance/provider-quirks.md", "# Quirks\n")
        self.write(root, "docs/maintenance/runtime-invariants.md", "# Invariants\n")
        self.write(root, "tooling/check_docs_hygiene.py", "# stub\n")
        self.write(root, ".agents/skills/review/SKILL.md", (
            "---\nname: review\ndescription: Review changes\n---\n\n"
            "Read [AGENTS](../../../AGENTS.md).\n"
        ))
        return root

    @staticmethod
    def write(root: Path, rel: str, content: str) -> Path:
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        return p


class DocsHygieneTest(_TempRepoMixin, unittest.TestCase):
    def test_clean_repo_passes_cli(self):
        root = self.make_repo()
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            code = hygiene.main(["--repo-root", str(root)])
        self.assertEqual(code, 0)
        self.assertIn("OK", buf.getvalue())

    def test_entry_links_catches_broken_md_link_and_backtick_path(self):
        root = self.make_repo()
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- [Bridge](design/bridge-contract.md)\n"
            "- [Missing](design/does-not-exist.md)\n"
            "- Bad path `runtime/runtime_state.dart` and `python3 tooling/missing.py`\n"
            "- Escape [out](../../outside.md)\n"
            "```sh\n"
            "# Inside code fence: [fake](nope.md) `runtime/nope.dart`\n"
            "```\n"
            "- Ignored: `app/build/out`, `app/android/key.properties`, `docs/_wip/`, "
            "`app/assets/skills/*`, `packages/<pkg>`, `[code](not-a-link.md)`\n"
            "- External: [site](https://example.com/x.md) and [anchor](#section)\n"
        ))
        vs = hygiene.check_entry_links(root)
        msgs = [v.message for v in vs]
        self.assertEqual(len(vs), 4, msgs)
        self.assertTrue(any("design/does-not-exist.md" in m for m in msgs))
        self.assertTrue(any("runtime/runtime_state.dart" in m for m in msgs))
        self.assertTrue(any("tooling/missing.py" in m for m in msgs))
        self.assertTrue(any("escapes repository root" in m for m in msgs))

    def test_source_doc_links_checks_comments_not_strings(self):
        root = self.make_repo()
        # Dart: valid ref, broken ref, string literal fake ref, raw string, upstream ref.
        self.write(root, "app/lib/sample.dart", (
            "// Valid: docs/design/bridge-contract.md\n"
            "/// Broken: docs/design/gone.md\n"
            "/* Block broken: docs/maintenance/old-contract.md */\n"
            "// Wire (upstream docs/device-pairing-v1.md\n"
            "// and docs/network.md)\n"
            "const msg = 'see docs/launch.md and // docs/fake.md';\n"
            "final re = r'\\\\' + 'docs/not-a-comment.md';\n"
            "const url = 'https://example.com/docs/remote.md';\n"
        ))
        # Python: module docstring broken ref + # comment broken ref + test string literal ignored.
        self.write(root, "tooling/sample.py", (
            '"""Module ref (docs/design/missing-py.md)."""\n'
            "# Comment broken: docs/design/missing-hash.md\n"
            "def f():\n"
            "    return 'docs/guide/zh/01-engine.md'\n"
        ))
        # Shell + XML broken refs.
        self.write(root, "tooling/sample.sh", (
            "#!/bin/sh\n"
            "echo 'docs/ignored.md'\n"
            "# see docs/design/missing-sh.md\n"
        ))
        self.write(root, "app/android/sample.xml", (
            "<!-- see docs/design/missing-xml.md -->\n"
            "<tag attr=\"docs/not-comment.md\"/>\n"
        ))
        # Subpackage-relative docs/ reference should resolve.
        self.write(root, "packages/dsh_tavern/pubspec.yaml", (
            "# Canvas contract (docs/SPRESET-HOST.md).\nname: dsh_tavern\n"
        ))
        self.write(root, "packages/dsh_tavern/docs/SPRESET-HOST.md", "# Host\n")
        # Generated/vendored paths skipped.
        self.write(root, "packages/dartssh2/lib/foo.dart", "// docs/design/vendored.md\n")

        vs = hygiene.check_source_doc_links(root)
        found = {(v.path, v.line, v.message) for v in vs}
        expected = {
            ("app/lib/sample.dart", 2, "broken doc reference `docs/design/gone.md` in comment"),
            ("app/lib/sample.dart", 3, "broken doc reference `docs/maintenance/old-contract.md` in comment"),
            ("tooling/sample.py", 1, "broken doc reference `docs/design/missing-py.md` in comment"),
            ("tooling/sample.py", 2, "broken doc reference `docs/design/missing-hash.md` in comment"),
            ("tooling/sample.sh", 3, "broken doc reference `docs/design/missing-sh.md` in comment"),
            ("app/android/sample.xml", 1, "broken doc reference `docs/design/missing-xml.md` in comment"),
        }
        self.assertEqual(found, expected)

    def test_anti_rot_dirs_blocks_wip_and_unapproved_maintenance(self):
        root = self.make_repo()
        self.write(root, "docs/_wip/draft.md", "# Draft\n")
        self.write(root, "docs/maintenance/new-patch-contract.md", "# Contract\n")

        vs = hygiene.check_anti_rot_dirs(root)
        paths = {v.path for v in vs}
        self.assertEqual(paths, {"docs/_wip/draft.md", "docs/maintenance/new-patch-contract.md"})

    def test_design_registry_enforces_exact_registration(self):
        root = self.make_repo()
        # Prefix trap: architecture.md mentions companion-social.md, NOT companion.md.
        self.write(root, "docs/architecture.md", (
            "# Architecture\n\n"
            "- docs/design/bridge-contract.md\n"
            "- docs/design/companion-social.md\n"
        ))
        self.write(root, "docs/design/companion-social.md", "# Social\n")
        self.write(root, "docs/design/companion.md", "# Companion\n")
        self.write(root, "docs/design/harmonyos/unindexed.md", "# Unindexed\n")

        vs = hygiene.check_design_registry(root)
        paths = {v.path for v in vs}
        self.assertEqual(paths, {
            "docs/design/companion.md",
            "docs/design/harmonyos/unindexed.md",
        })

    def test_private_residue_catches_leaks_and_skips_hash_locked_docs(self):
        root = self.make_repo()
        self.write(root, ".gitignore", "AGENTS.local.md\n")
        self.write(root, "docs/architecture.md", (
            "# Arch\n\n"
            "这台开发机是手机，见 `AGENTS.local.md`。\n"
            "See DEVICE_TEST_PROGRESS.md.\n"
        ))
        # Hash-locked file must be exempted.
        self.write(root, "docs/design/harmonyos/speech-pcm.md", "这台开发机是手机\n")

        vs = hygiene.check_private_residue(root)
        self.assertTrue(all(v.path == "docs/architecture.md" for v in vs))
        self.assertEqual(len(vs), 3)

    def test_skill_registry_validates_frontmatter_and_agents_registration(self):
        root = self.make_repo()
        self.write(root, ".agents/skills/unlisted/SKILL.md", (
            "---\nname: unlisted\ndescription: Missing from AGENTS.md\n---\n"
        ))
        self.write(root, ".agents/skills/broken/SKILL.md", "# Missing frontmatter\n")
        self.write(root, "AGENTS.md", (
            "# AGENTS.md\n"
            "[review](.agents/skills/review/SKILL.md)\n"
            "[broken](.agents/skills/broken/SKILL.md)\n"
        ))

        vs = hygiene.check_skill_registry(root)
        self.assertEqual(len(vs), 2)
        self.assertTrue(any("unlisted" in v.message for v in vs))
        self.assertTrue(any(v.path == ".agents/skills/broken/SKILL.md" for v in vs))

    def test_live_agents_and_skills_pass_registry_and_entry_checks(self):
        # Verify the real repository's AGENTS.md and .agents/skills/ stay healthy.
        self.assertEqual(hygiene.check_skill_registry(REPO_ROOT), [])
        agents_vs = hygiene._check_entry_file(REPO_ROOT, REPO_ROOT / "AGENTS.md")
        self.assertEqual(agents_vs, [], [v.format() for v in agents_vs])
        for skill_md in sorted((REPO_ROOT / ".agents" / "skills").rglob("*.md")):
            sv = hygiene._check_entry_file(REPO_ROOT, skill_md)
            self.assertEqual(sv, [], [v.format() for v in sv])


if __name__ == "__main__":
    unittest.main()
