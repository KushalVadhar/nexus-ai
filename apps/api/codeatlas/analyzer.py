"""Deterministic static repository analyzer for Python, Dart, JavaScript, and TypeScript."""

import ast
import os
import posixpath
import re
from dataclasses import dataclass, field

EXCLUDED_DIRS = {
    ".git",
    ".venv",
    "venv",
    "node_modules",
    "build",
    ".dart_tool",
    "__pycache__",
    ".idea",
}
EXCLUDED_FILE_PATTERNS = (
    re.compile(r"(^|/)\.env(\.|$)", re.I),
    re.compile(r"\.(pem|key|p12|jks|keystore|sqlite3?|db)$", re.I),
)
SECRET_CONTENT_PATTERN = re.compile(
    r"(?:sk-[\w-]{16,}|AIza[\w-]{30,}|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----)"
)

MAX_FILES = 60
MAX_FILE_CHARS = 40_000
MAX_TOTAL_CHARS = 300_000

EXT_LANG = {
    ".py": "Python",
    ".dart": "Dart",
    ".js": "JavaScript",
    ".mjs": "JavaScript",
    ".ts": "TypeScript",
    ".tsx": "TypeScript",
    ".jsx": "JavaScript",
    ".yaml": "YAML",
    ".yml": "YAML",
    ".json": "JSON",
    ".md": "Markdown",
}

ENTRY_NAMES = {"main.py", "app.py", "main.dart", "index.ts", "index.js", "server.py"}


def is_codeatlas_enabled() -> bool:
    return os.getenv("NEXUS_ENABLE_CODEATLAS", "true").strip().lower() in {"1", "true", "yes"}


def sanitize_rel_path(raw: str) -> str:
    if not raw or "\x00" in raw:
        raise ValueError("Invalid file path")
    norm = raw.replace("\\", "/").strip()
    if norm.startswith("/") or re.match(r"^[A-Za-z]:", norm):
        raise ValueError(f"Absolute paths are not permitted: {raw}")
    cleaned = posixpath.normpath(norm)
    if cleaned == ".." or cleaned.startswith("../") or "/../" in cleaned:
        raise ValueError(f"Path traversal is not permitted: {raw}")
    parts = set(cleaned.split("/"))
    if parts & EXCLUDED_DIRS:
        raise ValueError(f"Excluded directory in path: {raw}")
    for pat in EXCLUDED_FILE_PATTERNS:
        if pat.search(cleaned):
            raise ValueError(f"Sensitive or binary file excluded: {raw}")
    return cleaned


@dataclass
class FileAnalysis:
    path: str
    language: str
    lines: int
    is_entry_point: bool
    imports: list[str] = field(default_factory=list)
    classes: list[str] = field(default_factory=list)
    functions: list[str] = field(default_factory=list)


def _analyze_python(content: str) -> tuple[list[str], list[str], list[str]]:
    imports: list[str] = []
    classes: list[str] = []
    functions: list[str] = []
    try:
        tree = ast.parse(content)
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    imports.append(alias.name)
            elif isinstance(node, ast.ImportFrom) and node.module:
                imports.append(node.module)
            elif isinstance(node, ast.ClassDef):
                classes.append(node.name)
            elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                functions.append(node.name)
    except SyntaxError:
        imports = re.findall(r"^\s*(?:from|import)\s+([A-Za-z0-9_.]+)", content, re.M)
        classes = re.findall(r"^\s*class\s+([A-Za-z_][A-Za-z0-9_]*)", content, re.M)
        functions = re.findall(r"^\s*(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)", content, re.M)
    return sorted(set(imports))[:30], sorted(set(classes))[:30], sorted(set(functions))[:40]


def _analyze_dart(content: str) -> tuple[list[str], list[str], list[str]]:
    imports = re.findall(r"^\s*import\s+['\"]([^'\"]+)['\"]", content, re.M)
    classes = re.findall(r"^\s*(?:abstract\s+)?class\s+([A-Za-z_][A-Za-z0-9_]*)", content, re.M)
    functions = re.findall(
        r"^\s*(?:Future<[^>]+>|Stream<[^>]+>|void|String|int|double|bool|Widget)\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(",
        content,
        re.M,
    )
    return sorted(set(imports))[:30], sorted(set(classes))[:30], sorted(set(functions))[:40]


def _analyze_js_ts(content: str) -> tuple[list[str], list[str], list[str]]:
    imports = re.findall(r"from\s+['\"]([^'\"]+)['\"]|require\(\s*['\"]([^'\"]+)['\"]\s*\)", content)
    flat_imports = [a or b for a, b in imports if (a or b)]
    classes = re.findall(r"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)", content)
    functions = re.findall(r"\b(?:async\s+)?function\s+([A-Za-z_][A-Za-z0-9_]*)", content)
    return sorted(set(flat_imports))[:30], sorted(set(classes))[:30], sorted(set(functions))[:40]


def analyze_bundle(files: dict[str, str]) -> dict:
    if not files:
        raise ValueError("Provide at least one file to analyze")
    if len(files) > MAX_FILES:
        raise ValueError(f"At most {MAX_FILES} files may be analyzed at once")

    total_chars = 0
    analyzed: list[FileAnalysis] = []
    lang_counts: dict[str, int] = {}
    entry_points: list[str] = []
    edges: list[dict[str, str]] = []

    for raw_path, content in files.items():
        if not isinstance(content, str):
            raise ValueError("File contents must be text")
        if len(content) > MAX_FILE_CHARS:
            raise ValueError(f"File '{raw_path}' exceeds {MAX_FILE_CHARS} characters")
        total_chars += len(content)
        if total_chars > MAX_TOTAL_CHARS:
            raise ValueError(f"Total repository payload exceeds {MAX_TOTAL_CHARS} characters")
        if SECRET_CONTENT_PATTERN.search(content):
            raise ValueError(f"Potential secret detected in '{raw_path}'; remove credentials first")

        path = sanitize_rel_path(raw_path)
        ext = posixpath.splitext(path)[1].lower()
        lang = EXT_LANG.get(ext, "Other")
        lang_counts[lang] = lang_counts.get(lang, 0) + 1
        basename = posixpath.basename(path)
        is_entry = basename in ENTRY_NAMES
        if is_entry:
            entry_points.append(path)

        if lang == "Python":
            imps, clss, funcs = _analyze_python(content)
        elif lang == "Dart":
            imps, clss, funcs = _analyze_dart(content)
        elif lang in {"JavaScript", "TypeScript"}:
            imps, clss, funcs = _analyze_js_ts(content)
        else:
            imps, clss, funcs = [], [], []

        for imp in imps:
            edges.append({"source": path, "target": imp, "verified": True})

        analyzed.append(
            FileAnalysis(
                path=path,
                language=lang,
                lines=len(content.splitlines()),
                is_entry_point=is_entry,
                imports=imps,
                classes=clss,
                functions=funcs,
            )
        )

    compact_lines = [
        f"Languages: {lang_counts}",
        f"Entry points: {entry_points or ['None detected']}",
    ]
    for f in analyzed[:30]:
        sym = f"classes={f.classes[:5]} funcs={f.functions[:6]}" if (f.classes or f.functions) else ""
        compact_lines.append(f"- {f.path} ({f.language}, {f.lines}L) {sym}".strip())

    return {
        "relationship_source": "verified_static_analysis",
        "file_count": len(analyzed),
        "languages": lang_counts,
        "entry_points": entry_points,
        "dependencies": edges[:200],
        "files": [
            {
                "path": f.path,
                "language": f.language,
                "lines": f.lines,
                "is_entry_point": f.is_entry_point,
                "imports": f.imports,
                "classes": f.classes,
                "functions": f.functions,
            }
            for f in analyzed
        ],
        "compact_context": "\n".join(compact_lines)[:6000],
    }
