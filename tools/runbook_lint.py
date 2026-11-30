#!/usr/bin/env python3
"""Static-stability linter for failover/failback runbook code and CLI scripts.

Enforces Section 1.2 & 1.3 architectural invariants at the CI/Lint layer:
  SS001: No hardcoded AWS Region literals in runbook Python code or non-guard shell lines.
  SS002: No boto3 client/resource/session creation outside the centralized factory (aws.py).
  SS003: No Route 53, Route 53 ARC, or Global Accelerator API references.
  SS004: No STATE=ON writes outside designated failback modules.
  SS005: No Amazon EventBridge or AWS Step Functions client/CLI usage.
  SS006: Shell scripts assuming IAM roles must set AWS_STS_REGIONAL_ENDPOINTS=regional.
"""

from __future__ import annotations

import argparse
import ast
import dataclasses
import re
import sys
from pathlib import Path
from typing import Iterable, Sequence

# Matches standard AWS Region codes (e.g., us-east-1, us-west-2, eu-central-1, ap-southeast-2).
AWS_REGION_RE = re.compile(
    r"\b(?:us|eu|ap|sa|ca|me|af|il)-(?:gov-)?(?:north|south|east|west|central|northeast|northwest|southeast|southwest)-\d\b"
)

# Forbidden traffic-steering services/APIs (Section 1.1 & 1.2).
FORBIDDEN_R53_TOKENS = (
    "route53",
    "route53domains",
    "route53-recovery-control-config",
    "route53-recovery-cluster",
    "route53-recovery-readiness",
    "route53resolver",
    "globalaccelerator",
    "change_resource_record_sets",
    "update_routing_control_state",
)
FORBIDDEN_R53_RE = re.compile(
    r"(?<![a-z0-9_])(?:" + "|".join(re.escape(t) for t in FORBIDDEN_R53_TOKENS) + r")(?![a-z0-9_])",
    re.IGNORECASE,
)

# Forbidden orchestration services (Section 1.3).
FORBIDDEN_ORCHESTRATION_SERVICES = frozenset(
    {"events", "scheduler", "stepfunctions", "states"}
)

# Files permitted to construct boto3 clients/sessions directly.
FACTORY_FILENAMES = frozenset({"aws.py"})

# Files permitted to write STATE=ON switch payloads (failback only).
FAILBACK_FILENAMES = frozenset({"failback.py", "steps_failback.py", "failback-app.sh"})

STATE_ON_RE = re.compile(r"STATE\s*=\s*ON\b")
STATE_ON_PAYLOAD_RE = re.compile(r"STATE=ON;")
GUARD_COMMENT_MARKER = "static-stability-guard"
READONLY_STATUS_MARKER = "lint:read-only-status"


@dataclasses.dataclass(frozen=True)
class Violation:
    path: Path
    line: int
    rule: str
    message: str

    def format(self, root: Path | None = None) -> str:
        rel = self.path
        if root is not None:
            try:
                rel = self.path.relative_to(root)
            except ValueError:
                rel = self.path
        return f"{rel}:{self.line}: [{self.rule}] {self.message}"


def _line_has_marker(lines: Sequence[str], lineno: int, marker: str) -> bool:
    if 1 <= lineno <= len(lines):
        return marker in lines[lineno - 1]
    return False


def lint_python_file(path: Path) -> list[Violation]:
    """Lint a single Python file under lambdas/runbook/."""
    violations: list[Violation] = []
    source = path.read_text(encoding="utf-8")
    lines = source.splitlines()
    filename = path.name
    is_factory = filename in FACTORY_FILENAMES
    is_failback = filename in FAILBACK_FILENAMES

    try:
        tree = ast.parse(source, filename=str(path))
    except SyntaxError as exc:
        violations.append(
            Violation(path, exc.lineno or 1, "SS000", f"Python syntax error: {exc.msg}")
        )
        return violations

    for node in ast.walk(tree):
        # SS002: boto3 imports outside aws.py
        if isinstance(node, ast.Import) and not is_factory:
            for alias in node.names:
                if alias.name == "boto3" or alias.name.startswith("boto3."):
                    violations.append(
                        Violation(
                            path,
                            node.lineno,
                            "SS002",
                            "Direct 'import boto3' is forbidden outside aws.py; use the centralized client factory.",
                        )
                    )
        elif isinstance(node, ast.ImportFrom) and not is_factory:
            if node.module and (node.module == "boto3" or node.module.startswith("boto3.")):
                violations.append(
                    Violation(
                        path,
                        node.lineno,
                        "SS002",
                        "Direct 'from boto3 import ...' is forbidden outside aws.py; use the centralized client factory.",
                    )
                )

        # SS002 + SS005: boto3.client / .resource / Session calls
        if isinstance(node, ast.Call):
            func = node.func
            attr_name = func.attr if isinstance(func, ast.Attribute) else None
            base_name = (
                func.value.id
                if isinstance(func, ast.Attribute) and isinstance(func.value, ast.Name)
                else None
            )

            if not is_factory and attr_name in {"client", "resource", "Session"}:
                if base_name in {"boto3", "session", "boto_session"} or (
                    isinstance(func, ast.Attribute)
                    and isinstance(func.value, ast.Call)
                    and isinstance(func.value.func, ast.Attribute)
                    and func.value.func.attr == "Session"
                ):
                    violations.append(
                        Violation(
                            path,
                            node.lineno,
                            "SS002",
                            f"Creating AWS client via '.{attr_name}()' is forbidden outside aws.py.",
                        )
                    )

            # Check first positional or 'service_name' keyword argument for forbidden services
            service_arg: str | None = None
            if node.args and isinstance(node.args[0], ast.Constant) and isinstance(node.args[0].value, str):
                service_arg = node.args[0].value
            for kw in node.keywords:
                if kw.arg in {"service_name", "service"} and isinstance(kw.value, ast.Constant) and isinstance(kw.value.value, str):
                    service_arg = kw.value.value

            if service_arg is not None and attr_name in {"client", "resource", "get_client"} or (
                service_arg is not None
                and isinstance(func, ast.Name)
                and func.id in {"client", "get_client", "aws_client"}
            ):
                if service_arg.lower() in FORBIDDEN_ORCHESTRATION_SERVICES:
                    if not (is_factory and _line_has_marker(lines, node.lineno, GUARD_COMMENT_MARKER)):
                        violations.append(
                            Violation(
                                path,
                                node.lineno,
                                "SS005",
                                f"Forbidden orchestration service '{service_arg}' (no EventBridge or Step Functions).",
                            )
                        )

        # String constant checks: SS001 (hardcoded region), SS003 (Route 53/ARC), SS004 (STATE=ON)
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            val = node.value
            lineno = node.lineno

            # Skip module/function/class docstrings for natural language descriptions,
            # EXCEPT never skip STATE=ON or Route 53 tokens in non-docstrings.
            if AWS_REGION_RE.search(val):
                if not _is_docstring_node(tree, node):
                    region_match = AWS_REGION_RE.search(val)
                    assert region_match is not None
                    violations.append(
                        Violation(
                            path,
                            lineno,
                            "SS001",
                            f"Hardcoded AWS Region literal '{region_match.group(0)}' is forbidden; read Region from config/env.",
                        )
                    )

            r53_match = FORBIDDEN_R53_RE.search(val)
            if r53_match and not _is_docstring_node(tree, node):
                if not (is_factory and _line_has_marker(lines, lineno, GUARD_COMMENT_MARKER)):
                    violations.append(
                        Violation(
                            path,
                            lineno,
                            "SS003",
                            f"Forbidden Route 53 / ARC / Global Accelerator reference '{r53_match.group(0)}'.",
                        )
                    )

            if not is_failback and STATE_ON_RE.search(val) and not _is_docstring_node(tree, node):
                if STATE_ON_PAYLOAD_RE.search(val) or not _line_has_marker(
                    lines, lineno, READONLY_STATUS_MARKER
                ):
                    violations.append(
                        Violation(
                            path,
                            lineno,
                            "SS004",
                            "Writing or constructing 'STATE=ON' is only permitted inside failback modules.",
                        )
                    )

        # Identifier / attribute checks for Route 53 API names
        if isinstance(node, ast.Attribute) and FORBIDDEN_R53_RE.search(node.attr):
            violations.append(
                Violation(
                    path,
                    node.lineno,
                    "SS003",
                    f"Forbidden Route 53 / ARC attribute '{node.attr}'.",
                )
            )

    return violations


def _is_docstring_node(tree: ast.AST, target: ast.Constant) -> bool:
    """Return True if target is a module, class, or function docstring Constant."""
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.body and isinstance(node.body[0], ast.Expr) and node.body[0].value is target:
                return True
    return False


def lint_shell_file(path: Path) -> list[Violation]:
    """Lint a single shell script under runbooks/."""
    violations: list[Violation] = []
    source = path.read_text(encoding="utf-8")
    lines = source.splitlines()
    is_failback = path.name in FAILBACK_FILENAMES

    uses_assume_role = False
    sets_regional_sts = False

    for idx, raw_line in enumerate(lines, start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        if "AWS_STS_REGIONAL_ENDPOINTS=regional" in raw_line:
            sets_regional_sts = True
        if "sts assume-role" in raw_line:
            uses_assume_role = True

        has_guard = GUARD_COMMENT_MARKER in raw_line

        # SS001: Hardcoded primary region (or any region unless explicitly guarded in IAM Deny session policy)
        region_match = AWS_REGION_RE.search(raw_line)
        if region_match and not has_guard:
            # Allow default standby fallback only when explicitly parameterized via env/flag, forbid hardcoded region literals
            violations.append(
                Violation(
                    path,
                    idx,
                    "SS001",
                    f"Hardcoded AWS Region literal '{region_match.group(0)}' in shell runbook (pass via env/config or mark Deny guard).",
                )
            )

        # SS003: Route 53 / ARC CLI or references (allowed only on explicit Deny session policy guard lines)
        r53_match = FORBIDDEN_R53_RE.search(raw_line)
        if r53_match and not has_guard:
            violations.append(
                Violation(
                    path,
                    idx,
                    "SS003",
                    f"Forbidden Route 53 / ARC / Global Accelerator reference '{r53_match.group(0)}' in shell runbook.",
                )
            )

        # SS004: STATE=ON outside failback-app.sh
        if not is_failback and STATE_ON_RE.search(raw_line):
            if STATE_ON_PAYLOAD_RE.search(raw_line) or READONLY_STATUS_MARKER not in raw_line:
                violations.append(
                    Violation(
                        path,
                        idx,
                        "SS004",
                        "Writing 'STATE=ON' is only permitted inside failback-app.sh.",
                    )
                )

        # SS005: No EventBridge / Step Functions CLI calls
        if re.search(r"\baws\s+(?:events|scheduler|stepfunctions)\b", raw_line):
            violations.append(
                Violation(
                    path,
                    idx,
                    "SS005",
                    "EventBridge and Step Functions CLI calls are forbidden (Section 1.3).",
                )
            )

    if uses_assume_role and not sets_regional_sts:
        violations.append(
            Violation(
                path,
                1,
                "SS006",
                "Shell runbook calls 'aws sts assume-role' without setting AWS_STS_REGIONAL_ENDPOINTS=regional.",
            )
        )

    return violations


def collect_target_files(root: Path, explicit_paths: Sequence[str] | None = None) -> list[Path]:
    """Discover Python and shell files to lint."""
    targets: list[Path] = []
    if explicit_paths:
        roots = [Path(p) if Path(p).is_absolute() else root / p for p in explicit_paths]
    else:
        roots = [root / "lambdas" / "runbook", root / "runbooks"]

    for target in roots:
        if target.is_file():
            targets.append(target)
        elif target.is_dir():
            for child in sorted(target.rglob("*")):
                if not child.is_file():
                    continue
                if "__pycache__" in child.parts or ".venv" in child.parts:
                    continue
                if child.name.startswith("test_"):
                    continue
                if child.suffix in {".py", ".sh"}:
                    targets.append(child)
    return targets


def lint_paths(root: Path, explicit_paths: Sequence[str] | None = None) -> tuple[int, list[Violation]]:
    """Lint all discovered files and return (file_count, violations)."""
    files = collect_target_files(root, explicit_paths)
    violations: list[Violation] = []
    for fpath in files:
        if fpath.suffix == ".py":
            violations.extend(lint_python_file(fpath))
        elif fpath.suffix == ".sh":
            violations.extend(lint_shell_file(fpath))
    return len(files), violations


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Static-stability linter for failover/failback runbook code."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root directory (defaults to parent of tools/).",
    )
    parser.add_argument(
        "paths",
        nargs="*",
        help="Optional specific files or directories to lint (defaults to lambdas/runbook and runbooks).",
    )
    args = parser.parse_args(list(argv) if argv is not None else None)

    file_count, violations = lint_paths(args.root, args.paths or None)
    if violations:
        for v in violations:
            print(v.format(args.root), file=sys.stderr)
        print(
            f"runbook_lint: FAILED ({len(violations)} violation(s) across {file_count} file(s))",
            file=sys.stderr,
        )
        return 1

    print(f"runbook_lint: OK ({file_count} file(s) checked, 0 violations)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
