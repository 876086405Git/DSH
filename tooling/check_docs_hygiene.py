#!/usr/bin/env python3
"""Static hygiene gate for repository docs, skills, and source-comment doc links.

Run from repository root:
    python3 tooling/check_docs_hygiene.py
"""

from __future__ import annotations

import argparse
import ast
from dataclasses import dataclass
import io
import os
from pathlib import Path
import re
import sys
import tokenize
from typing import Iterator

REPO_TOP_DIRS = (
    "app/",
    "packages/",
    "runtime/",
    "docs/",
    "tooling/",
    "sdk/",
    "examples/",
    "services/",
    "market/",
    "infra/",
    "site/",
    ".github/",
    ".agents/",
)

# Intentionally untracked build/local outputs or forbidden-dir rule mentions.
UNTRACKED_OR_RULE_PATHS = frozenset({
    "app/build",
    "app/android/build",
    "app/android/key.properties",
    "app/ios/Engine",
    "docs/_wip",
    "runtime/out",
    "site/build",
})

UNTRACKED_PREFIXES = (
    "app/build/",
    "app/android/build/",
    "app/ios/Engine/",
    "docs/_wip/",
    "runtime/out/",
    "site/build/",
)

CORE_ENTRY_FILES = (
    "AGENTS.md",
    "CONTRIBUTING.md",
    "CONTRIBUTING.en.md",
    "docs/architecture.md",
    "app/ios/README.md",
    "app/ohos/README.md",
)

# Single-patch maintenance contracts are retired; only these consolidated or
# historically linked files remain allowed under docs/maintenance/.
ALLOWED_MAINTENANCE_FILES = frozenset({
    "dsh022-saved-preset-migration.md",
    "provider-quirks.md",
    "runtime-invariants.md",
})

# Files whose exact bytes are SHA-256 hashed by gate scripts and cannot be edited
# without breaking those gates.
HASH_LOCKED_DOCS = frozenset({
    "docs/design/harmonyos/speech-pcm.md",
    "runtime/ohos/linux/native/README.md",
    "tooling/ohos/embedding-fixes/LICENSE.flutter_har_zip.md",
    "tooling/ohos/research/tinyemu-sleep-micros/README.zh.md",
})

FORBIDDEN_PRIVATE_PHRASES = (
    "这台开发机是手机",
    "DEVICE_TEST_PROGRESS",
    "见 `AGENTS.local.md`",
    "见 AGENTS.local.md",
    "（`AGENTS.local.md`）",
    "(`AGENTS.local.md`)",
    "(AGENTS.local.md)",
    "本机（手机）",
    "本机禁止全量",
)

SOURCE_SCAN_ROOTS = (
    "app",
    "packages",
    "runtime",
    "services",
    "sdk",
    "tooling",
    "market",
    "site",
    ".github",
)

SKIP_DIR_NAMES = frozenset({
    ".git",
    ".dart_tool",
    ".gradle",
    ".idea",
    ".venv",
    "__pycache__",
    "build",
    "DerivedData",
    "node_modules",
    "Pods",
})

SKIP_REL_PREFIXES = (
    "packages/dartssh2/",
    "app/lib/l10n/gen/",
    "app/assets/licenses/",
    "app/assets/skills/dsh-go-guide/",
    "app/android/app/src/test/resources/",
    "runtime/bridge/dsh-go-bridge/lib/vendor/",
    "runtime/tests/ohos/image-ndk-sdk26/",
)

SLASH_COMMENT_EXTS = frozenset({
    ".dart", ".kt", ".kts", ".java", ".swift", ".ets",
    ".js", ".mjs", ".cjs", ".ts", ".tsx",
    ".c", ".cc", ".cpp", ".h", ".hpp",
})
HASH_COMMENT_EXTS = frozenset({".sh", ".bash", ".yml", ".yaml", ".toml"})
XML_COMMENT_EXTS = frozenset({".xml", ".html"})

FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
INLINE_CODE_RE = re.compile(r"(?<!`)`([^`\n]+)`(?!`)")
MD_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)\n]+)\)")
DOC_MD_REF_RE = re.compile(
    r"(?<![A-Za-z0-9_:/.-])(docs/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*\.md)\b"
)
UPSTREAM_HINT_RE = re.compile(r"\bupstream\b|in that repository", re.IGNORECASE)
URL_SCHEME_RE = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")
LINE_SUFFIX_RE = re.compile(r":\d+(?:-\d+)?$")
PLACEHOLDER_CHARS = frozenset("*?<>{}[]$…|'\"\\()")


@dataclass(frozen=True)
class Violation:
    path: str
    line: int
    rule: str
    message: str

    def format(self) -> str:
        loc = f"{self.path}:{self.line}" if self.line > 0 else self.path
        return f"{loc}: [{self.rule}] {self.message}"


def _to_posix(path: Path, root: Path) -> str:
    return path.relative_to(root).as_posix()


def _read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def _iter_non_fenced_lines(text: str) -> Iterator[tuple[int, str]]:
    in_fence_char = ""
    in_fence_len = 0
    for lineno, line in enumerate(text.splitlines(), 1):
        m = FENCE_RE.match(line)
        if m:
            fence = m.group(1)
            if not in_fence_char:
                in_fence_char = fence[0]
                in_fence_len = len(fence)
                continue
            if fence[0] == in_fence_char and len(fence) >= in_fence_len and not line[m.end():].strip():
                in_fence_char = ""
                in_fence_len = 0
                continue
        if not in_fence_char:
            yield lineno, line


def _is_untracked_or_rule_path(clean: str) -> bool:
    return clean in UNTRACKED_OR_RULE_PATHS or any(
        clean.startswith(prefix) for prefix in UNTRACKED_PREFIXES
    )


def _normalize_backtick_token(raw: str) -> str | None:
    token = raw.strip(".,:;()[]\"'")
    if not token:
        return None
    if not any(token.startswith(prefix) for prefix in REPO_TOP_DIRS):
        return None
    token = token.split("#", 1)[0]
    token = LINE_SUFFIX_RE.sub("", token)
    if not token or "..." in token:
        return None
    if any(ch in PLACEHOLDER_CHARS for ch in token) or ":" in token or "=" in token:
        return None
    clean = token.rstrip("/")
    if not clean or _is_untracked_or_rule_path(clean):
        return None
    return clean


def _check_entry_file(repo_root: Path, md_file: Path) -> list[Violation]:
    violations: list[Violation] = []
    rel = _to_posix(md_file, repo_root)
    root_resolved = repo_root.resolve()
    text = _read_text(md_file)

    for lineno, line in _iter_non_fenced_lines(text):
        # 1a. Markdown links outside inline code spans.
        no_code = INLINE_CODE_RE.sub("", line)
        for m in MD_LINK_RE.finditer(no_code):
            raw_target = m.group(1).strip()
            if not raw_target or raw_target.startswith("#"):
                continue
            # Strip optional title: [text](path "title")
            if raw_target.startswith("<") and ">" in raw_target:
                target = raw_target[1:raw_target.index(">")].strip()
            else:
                target = raw_target.split()[0]
            if URL_SCHEME_RE.match(target):
                continue
            target = target.split("#", 1)[0].split("?", 1)[0]
            if not target or "..." in target or any(ch in PLACEHOLDER_CHARS for ch in target):
                continue
            resolved = (md_file.parent / target).resolve()
            try:
                resolved.relative_to(root_resolved)
            except ValueError:
                violations.append(Violation(
                    rel, lineno, "entry-links",
                    f"markdown link `{raw_target}` escapes repository root",
                ))
                continue
            if not resolved.exists():
                violations.append(Violation(
                    rel, lineno, "entry-links",
                    f"broken markdown link `{target}`",
                ))

        # 1b. Repo-root backticked paths (both standalone and inside inline commands).
        for m in INLINE_CODE_RE.finditer(line):
            span = m.group(1).strip()
            if not span:
                continue
            for piece in re.split(r"[\s,;]+", span):
                clean = _normalize_backtick_token(piece)
                if clean is None:
                    continue
                if not (repo_root / clean).exists():
                    violations.append(Violation(
                        rel, lineno, "entry-links",
                        f"missing repository path `{clean}`",
                    ))

    return violations


def check_entry_links(repo_root: Path) -> list[Violation]:
    """Rule 1: Verify local links and repo-root backtick paths in core entry docs."""
    targets: list[Path] = []
    for rel in CORE_ENTRY_FILES:
        p = repo_root / rel
        if p.is_file():
            targets.append(p)
    skills_dir = repo_root / ".agents" / "skills"
    if skills_dir.is_dir():
        targets.extend(sorted(skills_dir.rglob("*.md")))

    violations: list[Violation] = []
    seen: set[Path] = set()
    for path in targets:
        if path in seen:
            continue
        seen.add(path)
        violations.extend(_check_entry_file(repo_root, path))
    return violations


def _extract_slash_comments(text: str) -> list[tuple[int, str]]:
    """Extract // and /* */ comment lines while skipping string literals."""
    comments: list[tuple[int, str]] = []
    n = len(text)
    i = 0
    line = 1
    state = "CODE"
    quote = ""
    raw_str = False
    buf: list[str] = []
    buf_line = 1

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""

        if state == "CODE":
            if ch == "\n":
                line += 1
                i += 1
            elif ch == "/" and nxt == "/":
                state = "LINE_COMMENT"
                buf = []
                buf_line = line
                i += 2
            elif ch == "/" and nxt == "*":
                state = "BLOCK_COMMENT"
                buf = []
                buf_line = line
                i += 2
            elif ch in ("'", '"', "`"):
                raw_str = i > 0 and text[i - 1] in ("r", "R") and (
                    i == 1 or not (text[i - 2].isalnum() or text[i - 2] == "_")
                )
                if ch in ("'", '"') and text[i:i + 3] == ch * 3:
                    state = "TRIPLE_STR"
                    quote = ch * 3
                    i += 3
                else:
                    state = "STR"
                    quote = ch
                    i += 1
            else:
                i += 1
        elif state == "LINE_COMMENT":
            if ch == "\n":
                comments.append((buf_line, "".join(buf)))
                line += 1
                state = "CODE"
            else:
                buf.append(ch)
            i += 1
        elif state == "BLOCK_COMMENT":
            if ch == "*" and nxt == "/":
                comments.append((buf_line, "".join(buf)))
                state = "CODE"
                i += 2
            elif ch == "\n":
                comments.append((buf_line, "".join(buf)))
                line += 1
                buf = []
                buf_line = line
                i += 1
            else:
                buf.append(ch)
                i += 1
        elif state == "STR":
            if not raw_str and ch == "\\" and i + 1 < n:
                if nxt == "\n":
                    line += 1
                i += 2
            elif ch == quote:
                state = "CODE"
                i += 1
            elif ch == "\n":
                line += 1
                if quote != "`":
                    state = "CODE"
                i += 1
            else:
                i += 1
        elif state == "TRIPLE_STR":
            if not raw_str and ch == "\\" and i + 1 < n:
                if nxt == "\n":
                    line += 1
                i += 2
            elif text[i:i + 3] == quote:
                state = "CODE"
                i += 3
            else:
                if ch == "\n":
                    line += 1
                i += 1

    if state in ("LINE_COMMENT", "BLOCK_COMMENT") and buf:
        comments.append((buf_line, "".join(buf)))
    return comments


def _extract_python_comments(text: str) -> list[tuple[int, str]]:
    comments: list[tuple[int, str]] = []
    try:
        for tok in tokenize.generate_tokens(io.StringIO(text).readline):
            if tok.type == tokenize.COMMENT:
                comments.append((tok.start[0], tok.string))
    except (tokenize.TokenError, IndentationError):
        comments.extend(_extract_hash_comments(text))

    # Also check module-level docstring (common location for design doc refs).
    try:
        tree = ast.parse(text)
    except SyntaxError:
        tree = None
    if tree and tree.body:
        first = tree.body[0]
        if (
            isinstance(first, ast.Expr)
            and isinstance(first.value, ast.Constant)
            and isinstance(first.value.value, str)
        ):
            start_line = first.lineno
            for offset, dl in enumerate(first.value.value.splitlines()):
                comments.append((start_line + offset, dl))
    comments.sort(key=lambda item: item[0])
    return comments


def _extract_hash_comments(text: str) -> list[tuple[int, str]]:
    comments: list[tuple[int, str]] = []
    for lineno, line in enumerate(text.splitlines(), 1):
        in_sq = False
        in_dq = False
        i = 0
        n = len(line)
        while i < n:
            ch = line[i]
            if ch == "\\" and in_dq and i + 1 < n:
                i += 2
                continue
            if ch == "'" and not in_dq:
                in_sq = not in_sq
            elif ch == '"' and not in_sq:
                in_dq = not in_dq
            elif ch == "#" and not in_sq and not in_dq:
                prev = line[i - 1] if i > 0 else " "
                if i == 0 or prev.isspace() or prev in ";(":
                    comments.append((lineno, line[i:]))
                    break
            i += 1
    return comments


def _extract_xml_comments(text: str) -> list[tuple[int, str]]:
    comments: list[tuple[int, str]] = []
    for m in re.finditer(r"<!--([\s\S]*?)-->", text):
        start_line = text.count("\n", 0, m.start()) + 1
        for offset, cl in enumerate(m.group(1).splitlines()):
            comments.append((start_line + offset, cl))
    return comments


def _extract_comments(path: Path, text: str) -> list[tuple[int, str]]:
    ext = path.suffix.lower()
    if ext == ".py":
        return _extract_python_comments(text)
    if ext in SLASH_COMMENT_EXTS:
        return _extract_slash_comments(text)
    if ext in HASH_COMMENT_EXTS:
        return _extract_hash_comments(text)
    if ext in XML_COMMENT_EXTS:
        return _extract_xml_comments(text)
    return []


def _resolve_doc_ref(repo_root: Path, source_file: Path, doc_rel: str) -> bool:
    if (repo_root / doc_rel).is_file():
        return True
    # Allow subpackage-relative docs/ (e.g. packages/dsh_tavern/docs/SPRESET-HOST.md).
    cur = source_file.parent
    root_resolved = repo_root.resolve()
    while True:
        try:
            cur.resolve().relative_to(root_resolved)
        except ValueError:
            break
        if cur.resolve() == root_resolved:
            break
        if (cur / "pubspec.yaml").is_file() or (cur / "package.json").is_file():
            if (cur / doc_rel).is_file():
                return True
        cur = cur.parent
    return False


def _should_skip_rel(rel: str) -> bool:
    return any(rel.startswith(prefix) for prefix in SKIP_REL_PREFIXES)


def _iter_source_files(repo_root: Path) -> Iterator[Path]:
    all_exts = SLASH_COMMENT_EXTS | HASH_COMMENT_EXTS | XML_COMMENT_EXTS | {".py"}
    for root_name in SOURCE_SCAN_ROOTS:
        base = repo_root / root_name
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dp = Path(dirpath)
            rel_dir = _to_posix(dp, repo_root) + "/"
            if _should_skip_rel(rel_dir):
                dirnames[:] = []
                continue
            dirnames[:] = sorted(
                d for d in dirnames
                if d not in SKIP_DIR_NAMES and not _should_skip_rel(rel_dir + d + "/")
            )
            for fn in sorted(filenames):
                if fn.startswith("._"):
                    continue
                p = dp / fn
                if p.suffix.lower() not in all_exts:
                    continue
                if _should_skip_rel(_to_posix(p, repo_root)):
                    continue
                yield p


def check_source_doc_links(repo_root: Path) -> list[Violation]:
    """Rule 2: Verify local docs/.../*.md references inside source/test comments."""
    violations: list[Violation] = []
    for source_file in _iter_source_files(repo_root):
        raw = source_file.read_bytes()
        if b"docs/" not in raw:
            continue
        text = raw.decode("utf-8", errors="replace")
        rel = _to_posix(source_file, repo_root)
        comments = _extract_comments(source_file, text)
        if not comments:
            continue
        prev_line = -10
        block_is_upstream = False
        for lineno, ctext in comments:
            if lineno > prev_line + 1:
                block_is_upstream = False
            if UPSTREAM_HINT_RE.search(ctext):
                block_is_upstream = True
            prev_line = lineno
            if block_is_upstream:
                continue
            for m in DOC_MD_REF_RE.finditer(ctext):
                doc_rel = m.group(1)
                before = ctext[:m.start()]
                if before.endswith(("://", "/")) or "http://" in before[-48:] or "https://" in before[-48:]:
                    continue
                if not _resolve_doc_ref(repo_root, source_file, doc_rel):
                    violations.append(Violation(
                        rel, lineno, "source-doc-links",
                        f"broken doc reference `{doc_rel}` in comment",
                    ))
    return violations


def check_anti_rot_dirs(repo_root: Path) -> list[Violation]:
    """Rule 3: Block docs/_wip/ and unapproved files under docs/maintenance/."""
    violations: list[Violation] = []

    wip_dir = repo_root / "docs" / "_wip"
    if wip_dir.exists():
        wip_files = sorted(p for p in wip_dir.rglob("*") if p.is_file())
        if wip_files:
            for p in wip_files:
                violations.append(Violation(
                    _to_posix(p, repo_root), 0, "anti-rot-dirs",
                    "temporary draft under docs/_wip/ must be removed before merging",
                ))
        else:
            violations.append(Violation(
                "docs/_wip", 0, "anti-rot-dirs",
                "docs/_wip/ must not be committed",
            ))

    maint_dir = repo_root / "docs" / "maintenance"
    if maint_dir.is_dir():
        for p in sorted(maint_dir.rglob("*")):
            if not p.is_file():
                continue
            rel_in_maint = p.relative_to(maint_dir).as_posix()
            if rel_in_maint not in ALLOWED_MAINTENANCE_FILES:
                violations.append(Violation(
                    _to_posix(p, repo_root), 0, "anti-rot-dirs",
                    "unapproved docs/maintenance/ file; put single-patch invariants "
                    "in the regression test header and commit/PR description",
                ))

    return violations


def check_design_registry(repo_root: Path) -> list[Violation]:
    """Rule 4: Require docs/design/*.md and docs/design/harmonyos/*.md registration."""
    violations: list[Violation] = []

    design_dir = repo_root / "docs" / "design"
    arch_file = repo_root / "docs" / "architecture.md"
    if design_dir.is_dir():
        arch_text = _read_text(arch_file) if arch_file.is_file() else ""
        for p in sorted(design_dir.glob("*.md")):
            pat = re.compile(
                r"(?<![A-Za-z0-9_./-])(?:docs/)?design/"
                + re.escape(p.name)
                + r"(?![A-Za-z0-9_.-])"
            )
            if not pat.search(arch_text):
                violations.append(Violation(
                    _to_posix(p, repo_root), 0, "design-registry",
                    "unregistered design doc; index it in docs/architecture.md or delete if ephemeral",
                ))

    ohos_dir = design_dir / "harmonyos"
    ohos_readme = ohos_dir / "README.md"
    if ohos_dir.is_dir():
        ohos_text = _read_text(ohos_readme) if ohos_readme.is_file() else ""
        for p in sorted(ohos_dir.glob("*.md")):
            if p.name == "README.md":
                continue
            pat = re.compile(
                r"(?<![A-Za-z0-9_.-])" + re.escape(p.name) + r"(?![A-Za-z0-9_.-])"
            )
            if not pat.search(ohos_text):
                violations.append(Violation(
                    _to_posix(p, repo_root), 0, "design-registry",
                    "unregistered HarmonyOS design doc; index it in docs/design/harmonyos/README.md",
                ))

    return violations


def _iter_residue_scan_markdown(repo_root: Path) -> Iterator[Path]:
    seen: set[Path] = set()
    for rel in (
        "AGENTS.md",
        "CONTRIBUTING.md",
        "CONTRIBUTING.en.md",
        "README.md",
        "README.zh.md",
        "README.ja.md",
        "README.ru.md",
        "README.ko.md",
        "README.es.md",
    ):
        p = repo_root / rel
        if p.is_file():
            seen.add(p)
            yield p
    for root_rel in (".agents/skills", "docs", "runtime", "tooling", "app"):
        base = repo_root / root_rel
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dp = Path(dirpath)
            rel_dir = _to_posix(dp, repo_root) + "/"
            if _should_skip_rel(rel_dir):
                dirnames[:] = []
                continue
            dirnames[:] = sorted(
                d for d in dirnames
                if d not in SKIP_DIR_NAMES and not _should_skip_rel(rel_dir + d + "/")
            )
            for fn in sorted(filenames):
                if not fn.endswith(".md") or fn.startswith("._"):
                    continue
                p = dp / fn
                rel = _to_posix(p, repo_root)
                if rel in HASH_LOCKED_DOCS or _should_skip_rel(rel) or p in seen:
                    continue
                seen.add(p)
                yield p


def check_private_residue(repo_root: Path) -> list[Violation]:
    """Rule 5a: Reject leaked private phone/local environment instructions in docs."""
    violations: list[Violation] = []
    for md_file in _iter_residue_scan_markdown(repo_root):
        rel = _to_posix(md_file, repo_root)
        text = _read_text(md_file)
        for lineno, line in enumerate(text.splitlines(), 1):
            for phrase in FORBIDDEN_PRIVATE_PHRASES:
                if phrase in line:
                    violations.append(Violation(
                        rel, lineno, "private-residue",
                        f"private dev-machine residue `{phrase}` found in tracked doc",
                    ))
    return violations


def _parse_frontmatter(text: str) -> dict[str, str] | None:
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return None
    fields: dict[str, str] = {}
    for line in lines[1:]:
        if line.strip() == "---":
            return fields
        if ":" in line:
            k, v = line.split(":", 1)
            fields[k.strip()] = v.strip().strip('"').strip("'")
    return None


def check_skill_registry(repo_root: Path) -> list[Violation]:
    """Rule 5b: Every .agents/skills/*/SKILL.md has valid frontmatter and is listed in AGENTS.md."""
    violations: list[Violation] = []
    skills_dir = repo_root / ".agents" / "skills"
    if not skills_dir.is_dir():
        return violations

    agents_file = repo_root / "AGENTS.md"
    agents_text = _read_text(agents_file) if agents_file.is_file() else ""

    for skill_md in sorted(skills_dir.glob("*/SKILL.md")):
        skill_name = skill_md.parent.name
        rel = _to_posix(skill_md, repo_root)
        fm = _parse_frontmatter(_read_text(skill_md))
        if fm is None or not fm.get("name") or not fm.get("description"):
            violations.append(Violation(
                rel, 1, "skill-registry",
                "SKILL.md must start with YAML frontmatter containing non-empty name and description",
            ))
        needle = f".agents/skills/{skill_name}"
        if needle not in agents_text:
            violations.append(Violation(
                "AGENTS.md", 0, "skill-registry",
                f"skill `{skill_name}` ({rel}) is not registered in AGENTS.md",
            ))
    return violations


def check_repo(repo_root: Path) -> list[Violation]:
    root = repo_root.resolve()
    violations: list[Violation] = []
    violations.extend(check_entry_links(root))
    violations.extend(check_source_doc_links(root))
    violations.extend(check_anti_rot_dirs(root))
    violations.extend(check_design_registry(root))
    violations.extend(check_private_residue(root))
    violations.extend(check_skill_registry(root))
    return violations


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check repository documentation hygiene.")
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Path to the repository root (default: inferred from script location).",
    )
    args = parser.parse_args(argv)
    violations = check_repo(args.repo_root)
    if violations:
        for v in violations:
            print(v.format(), file=sys.stderr)
        print(f"check_docs_hygiene: {len(violations)} violation(s) found.", file=sys.stderr)
        return 1
    print("check_docs_hygiene: OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
