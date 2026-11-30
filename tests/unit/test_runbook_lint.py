"""Unit tests for tools/runbook_lint.py static-stability rules (SS001-SS006)."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools"))

import runbook_lint  # noqa: E402


class TestRunbookLintPython(unittest.TestCase):
    def _lint_py(self, filename: str, content: str) -> list[runbook_lint.Violation]:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / filename
            path.write_text(content, encoding="utf-8")
            return runbook_lint.lint_python_file(path)

    def test_ss001_flags_hardcoded_region_but_allows_docstrings(self) -> None:
        code = (
            '"""Runs failover in us-west-2 without touching us-east-1."""\n'
            'REGION = "us-east-1"\n'
        )
        violations = self._lint_py("steps.py", code)
        rules = [v.rule for v in violations]
        self.assertEqual(rules, ["SS001"])
        self.assertEqual(violations[0].line, 2)

    def test_ss002_flags_boto3_outside_factory_but_allows_inside_aws_py(self) -> None:
        code = (
            "import boto3\n"
            "def make_s3(region):\n"
            "    return boto3.client('s3', region_name=region)\n"
        )
        outside = self._lint_py("steps.py", code)
        self.assertTrue(any(v.rule == "SS002" for v in outside))

        inside = self._lint_py("aws.py", code)
        self.assertEqual(inside, [])

    def test_ss003_flags_route53_and_arc_but_allows_guarded_factory_denylist(self) -> None:
        bad = (
            "def move_dns(factory):\n"
            "    r53 = factory.get_client('route53')\n"
            "    return r53.change_resource_record_sets()\n"
        )
        violations = self._lint_py("steps.py", bad)
        self.assertTrue(all(v.rule == "SS003" for v in violations))
        self.assertGreaterEqual(len(violations), 2)

        guarded = (
            "FORBIDDEN = {\n"
            "    'route53',  # static-stability-guard\n"
            "    'route53-recovery-control-config',  # static-stability-guard\n"
            "}\n"
        )
        self.assertEqual(self._lint_py("aws.py", guarded), [])

    def test_ss004_flags_state_on_outside_failback_module(self) -> None:
        code = 'PAYLOAD = "STATE=ON;v=2;by=runbook"\n'
        violations = self._lint_py("failover.py", code)
        self.assertEqual([v.rule for v in violations], ["SS004"])

        # Allowed inside designated failback module.
        self.assertEqual(self._lint_py("failback.py", code), [])

        # Read-only status comparison with explicit marker is permitted.
        readonly = 'is_on = ("STATE=ON" in body)  # lint:read-only-status\n'
        self.assertEqual(self._lint_py("status.py", readonly), [])

    def test_ss005_flags_eventbridge_and_stepfunctions(self) -> None:
        code = (
            "def trigger(factory):\n"
            "    factory.get_client('events')\n"
            "    factory.get_client('stepfunctions')\n"
        )
        violations = self._lint_py("steps.py", code)
        self.assertEqual([v.rule for v in violations], ["SS005", "SS005"])


class TestRunbookLintShell(unittest.TestCase):
    def _lint_sh(self, filename: str, content: str) -> list[runbook_lint.Violation]:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / filename
            path.write_text(content, encoding="utf-8")
            return runbook_lint.lint_shell_file(path)

    def test_ss001_ss003_ss004_ss005_ss006_in_shell(self) -> None:
        bad_script = (
            "#!/usr/bin/env bash\n"
            "aws sts assume-role --role-arn arn:aws:iam::111122223333:role/op --role-session-name s1\n"
            "aws s3 cp foo s3://b/k --region us-east-1\n"
            "aws route53 list-hosted-zones\n"
            'echo "STATE=ON;v=1"\n'
            "aws stepfunctions start-execution --state-machine-arn arn:test\n"
        )
        violations = self._lint_sh("failover-app.sh", bad_script)
        rules = {v.rule for v in violations}
        self.assertEqual(rules, {"SS001", "SS003", "SS004", "SS005", "SS006"})

    def test_clean_failback_shell_with_regional_sts_and_guard(self) -> None:
        good_script = (
            "#!/usr/bin/env bash\n"
            "export AWS_STS_REGIONAL_ENDPOINTS=regional\n"
            'DENY_POLICY=\'{"Effect":"Deny","Action":["route53:*"]}\' # static-stability-guard\n'
            "aws sts assume-role --region \"${STANDBY_REGION}\" --role-arn \"${ROLE_ARN}\" --role-session-name fb\n"
            'echo "STATE=ON;v=2;by=operator"\n'
        )
        violations = self._lint_sh("failback-app.sh", good_script)
        self.assertEqual(violations, [])

    def test_cli_main_returns_zero_on_repo(self) -> None:
        self.assertEqual(runbook_lint.main(["--root", str(REPO_ROOT)]), 0)


if __name__ == "__main__":
    unittest.main()
