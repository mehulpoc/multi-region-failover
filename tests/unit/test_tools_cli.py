"""Unit tests for Milestone 1 operator CLI tools (tools/switch.sh & tools/deploy-mark.sh)."""

from __future__ import annotations

import subprocess
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SWITCH_SH = REPO_ROOT / "tools" / "switch.sh"
DEPLOY_MARK_SH = REPO_ROOT / "tools" / "deploy-mark.sh"


class TestSwitchCli(unittest.TestCase):
    def _run(self, script: Path, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(script), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_primary_app_switch_off_uses_standby_bucket_in_dry_run(self) -> None:
        proc = self._run(
            SWITCH_SH,
            "off",
            "--env",
            "dev",
            "--target-region",
            "us-east-1",
            "--bucket",
            "acme-app1-dev-usw2-switches",
            "--actor",
            "sre-bot",
            "--reason",
            "planned-drill",
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr)
        self.assertIn("Mode          : DRY-RUN", proc.stdout)
        self.assertIn("Bucket Region : us-west-2", proc.stdout)
        self.assertIn("Key           : switch/app1/us-east-1", proc.stdout)
        self.assertIn("Payload       : STATE=OFF;v=1;by=sre-bot;", proc.stdout)
        self.assertIn(";reason=planned-drill", proc.stdout)

    def test_standby_service_switch_off_uses_primary_bucket(self) -> None:
        proc = self._run(
            SWITCH_SH,
            "off",
            "--env",
            "stage",
            "--target-region",
            "us-west-2",
            "--service",
            "svc-booking",
            "--bucket",
            "acme-app1-stage-use1-switches",
            "--version",
            "9",
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr)
        self.assertIn("Bucket Region : us-east-1", proc.stdout)
        self.assertIn("Key           : switch/app1/svc-booking/us-west-2", proc.stdout)
        self.assertIn("Payload       : STATE=OFF;v=9;", proc.stdout)

    def test_state_on_refused_without_allow_state_on_flag(self) -> None:
        proc = self._run(
            SWITCH_SH,
            "on",
            "--env",
            "dev",
            "--target-region",
            "us-east-1",
            "--bucket",
            "acme-app1-dev-usw2-switches",
        )
        self.assertEqual(proc.returncode, 1)
        self.assertIn("--allow-state-on", proc.stderr)

    def test_state_on_allowed_with_flag_and_sanitizes_semicolons(self) -> None:
        proc = self._run(
            SWITCH_SH,
            "on",
            "--env",
            "prod",
            "--target-region",
            "us-east-1",
            "--bucket",
            "acme-app1-prod-usw2-switches",
            "--allow-state-on",
            "--reason",
            "failback;approved",
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr)
        self.assertIn("Payload       : STATE=ON;v=1;", proc.stdout)
        self.assertIn(";reason=failback_approved", proc.stdout)

    def test_rejects_invalid_env_and_region(self) -> None:
        bad_env = self._run(SWITCH_SH, "off", "--env", "sandbox", "--bucket", "b")
        self.assertEqual(bad_env.returncode, 2)

        bad_reg = self._run(
            SWITCH_SH, "off", "--env", "dev", "--target-region", "eu-west-1", "--bucket", "b"
        )
        self.assertEqual(bad_reg.returncode, 2)


class TestDeployMarkCli(unittest.TestCase):
    def test_deploy_mark_dry_run_targets_standby_region(self) -> None:
        proc = subprocess.run(
            ["bash", str(DEPLOY_MARK_SH), "--env", "prod"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr)
        self.assertIn("Mode      : DRY-RUN", proc.stdout)
        self.assertIn("Region    : us-west-2", proc.stdout)
        self.assertIn("Namespace : acme/app1/prod/Failover", proc.stdout)
        self.assertIn("Metric    : DeploymentStarted=1", proc.stdout)


if __name__ == "__main__":
    unittest.main()
