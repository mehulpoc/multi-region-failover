"""Shared dry-run-by-default scenario driver framework & Markdown evidence reporting (Section 6)."""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
from pathlib import Path
from typing import Any, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_REPORTS_DIR = REPO_ROOT / "reports"


@dataclasses.dataclass
class ScenarioStep:
    name: str
    passed: bool
    duration_seconds: float
    details: str


@dataclasses.dataclass
class ScenarioReport:
    test_id: str
    title: str
    env: str
    mode: str
    started_at: dt.datetime
    finished_at: dt.datetime
    steps: list[ScenarioStep]
    metrics: dict[str, Any] = dataclasses.field(default_factory=dict)
    restored_cleanly: bool = True

    @property
    def overall_passed(self) -> bool:
        return self.restored_cleanly and all(s.passed for s in self.steps)

    def to_markdown(self) -> str:
        badge = "PASS" if self.overall_passed else "FAIL"
        lines = [
            f"# {self.test_id}: {self.title} ({self.env})",
            "",
            f"- **Outcome:** `{badge}`",
            f"- **Mode:** `{self.mode}`",
            f"- **Environment:** `{self.env}`",
            f"- **Window (UTC):** `{self.started_at.isoformat()}` .. `{self.finished_at.isoformat()}`",
            f"- **Restored Cleanly:** `{self.restored_cleanly}`",
        ]
        for k, v in self.metrics.items():
            lines.append(f"- **{k}:** `{v}`")

        lines.extend(
            [
                "",
                "## Verification Steps",
                "",
                "| Step | Result | Duration (s) | Details |",
                "| --- | --- | ---: | --- |",
            ]
        )
        for s in self.steps:
            res = "PASS" if s.passed else "FAIL"
            safe = s.details.replace("|", "\\|").replace("\n", " ")
            lines.append(f"| {s.name} | `{res}` | {s.duration_seconds:.1f} | {safe} |")
        lines.append("")
        return "\n".join(lines)


def write_scenario_report(report: ScenarioReport, output_path: Path | None = None) -> Path:
    if output_path is None:
        ts = report.started_at.strftime("%Y%m%d-%H%M%SZ")
        slug = report.test_id.lower().replace(" ", "-")
        output_path = DEFAULT_REPORTS_DIR / f"{slug}-{report.env}-{ts}.md"
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(report.to_markdown(), encoding="utf-8")
    return output_path


def build_base_parser(description: str) -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=description)
    parser.add_argument("--env", default="dev", choices=("dev", "test", "qa", "stage", "prod"))
    parser.add_argument("--org", default="acme")
    parser.add_argument("--app", dest="app_short", default="app1")
    parser.add_argument("--primary-region", default="us-east-1")
    parser.add_argument("--standby-region", default="us-west-2")
    parser.add_argument("--report-path", type=Path, default=None)
    parser.add_argument(
        "--confirm",
        action="store_true",
        help="Execute live mutations (dry-run by default without --confirm).",
    )
    return parser


def emit_and_exit(report: ScenarioReport, report_path: Path | None = None) -> int:
    out = write_scenario_report(report, report_path)
    print(report.to_markdown())
    print(f"Evidence report written to: {out}")
    return 0 if report.overall_passed else 1


def parse_env_args(description: str, argv: Sequence[str] | None = None) -> argparse.Namespace:
    return build_base_parser(description).parse_args(argv)
