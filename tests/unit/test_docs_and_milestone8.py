"""Milestone 8 documentation and repository-wide architectural completeness gate."""

from __future__ import annotations

import re
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]


class TestDocsAndMilestone8Gate(unittest.TestCase):
    def test_required_documentation_files_exist_and_cover_core_invariants(self) -> None:
        readme = (REPO_ROOT / "README.md").read_text(encoding="utf-8")
        arch = (REPO_ROOT / "docs" / "ARCHITECTURE.md").read_text(encoding="utf-8")
        runbook = (REPO_ROOT / "docs" / "RUNBOOK.md").read_text(encoding="utf-8")
        cost = (REPO_ROOT / "docs" / "COST.md").read_text(encoding="utf-8")

        for doc_name, text in [
            ("README.md", readme),
            ("docs/ARCHITECTURE.md", arch),
            ("docs/RUNBOOK.md", runbook),
            ("docs/COST.md", cost),
        ]:
            self.assertGreater(len(text), 2000, f"{doc_name} should be substantive documentation")

        # README links all docs and environments
        for needle in ["docs/ARCHITECTURE.md", "docs/RUNBOOK.md", "docs/COST.md", "make verify", "dev", "test", "qa", "stage", "prod"]:
            self.assertIn(needle, readme)

        # ARCHITECTURE covers invariants, Mermaid diagrams, and decoupling
        for needle in [
            "```mermaid",
            "evaluate_target_health = false",
            "STATE=OFF",
            "StandbyAwsFactory",
            "SS001",
            "service-wiring",
            "region-impaired",
            "MWAA",
        ]:
            self.assertIn(needle, arch)

        # RUNBOOK covers 12-step failover, 13-step failback, break-glass CLI, and all scenarios
        for needle in [
            "standby_healthy",
            "data_loss_gate",
            "set_latch",
            "switch_off",
            "primary_ready",
            "data_in_sync",
            "switch_on",
            "cool_down",
            "failover-app.sh",
            "failback-app.sh",
            "lambda-outage.sh",
            "Phase 2",
            "T19",
            "TP5",
        ]:
            self.assertIn(needle, runbook)

        # COST covers all 5 environment budgets and warm-standby controls
        for needle in ["$200", "$400", "$800", "$1,500", "$5,000", "ARM64", "lake_catchup.py", "Single-NAT"]:
            self.assertIn(needle, cost)

    def test_all_29_modules_and_18_stacks_and_20_scenarios_exist(self) -> None:
        modules = sorted(p.name for p in (REPO_ROOT / "infra" / "modules").iterdir() if p.is_dir())
        stacks = sorted(p.name for p in (REPO_ROOT / "infra" / "stacks").iterdir() if p.is_dir())
        self.assertEqual(len(modules), 29, f"Expected 29 modules, found {len(modules)}: {modules}")
        self.assertEqual(len(stacks), 18, f"Expected 18 stacks, found {len(stacks)}: {stacks}")

        for mod in modules:
            mod_dir = REPO_ROOT / "infra" / "modules" / mod
            self.assertTrue((mod_dir / "main.tf").exists(), f"Missing main.tf in infra/modules/{mod}")
            tftest_files = list((mod_dir / "tests").glob("*.tftest.hcl"))
            self.assertGreaterEqual(len(tftest_files), 1, f"Missing .tftest.hcl in infra/modules/{mod}/tests")

        for stack in stacks:
            stack_dir = REPO_ROOT / "infra" / "stacks" / stack
            self.assertTrue((stack_dir / "main.tf").exists(), f"Missing main.tf in infra/stacks/{stack}")

        expected_scenarios = [
            "phase2_switch_flip.py",
            "t1_broken_release.py",
            "t2_service_failover.py",
            "t3_planned_switchover.py",
            "t4_unplanned_failover.py",
            "t5_msk_unreachable.py",
            "t6_lambda_outage.py",
            "t7_bedrock_fault.py",
            "t8_agentcore_vpce_cut.py",
            "t9_t10_auto_fis_drill.py",
            "t11_failback.py",
            "t12_switch_guard.py",
            "t13_cli_failover.py",
            "t14_cache_failover.py",
            "t15_chat_booking_switchover.py",
            "t16_voice_booking_switchover.py",
            "t17_paid_stripe_switchover.py",
            "t18_temporal_saga_failover.py",
            "t19_lake_etl_switchover.py",
            "tp5_temporal_namespace_failover.py",
            "run_all.py",
        ]
        for fname in expected_scenarios:
            self.assertTrue((REPO_ROOT / "tests" / "scenarios" / fname).exists(), f"Missing scenario {fname}")

    def test_no_forbidden_aws_services_provisioned_in_infra(self) -> None:
        forbidden_resources = [
            'resource "aws_sfn_state_machine"',
            'resource "aws_cloudwatch_event_rule"',
            'resource "aws_globalaccelerator_accelerator"',
            'resource "aws_route53recoverycontrolconfig_',
        ]
        for tf_file in (REPO_ROOT / "infra").rglob("*.tf"):
            content = tf_file.read_text(encoding="utf-8")
            for forbidden in forbidden_resources:
                self.assertNotIn(forbidden, content, f"Forbidden resource {forbidden} found in {tf_file}")

    def test_no_real_aws_account_ids_or_stripe_live_keys_in_docs(self) -> None:
        allowed_dummy_ids = {"000000000000", "111122223333", "123456789012"}
        doc_files = [
            REPO_ROOT / "README.md",
            REPO_ROOT / "docs" / "DESIGN.md",
            REPO_ROOT / "docs" / "TERRAFORM_DESIGN.md",
            REPO_ROOT / "docs" / "ARCHITECTURE.md",
            REPO_ROOT / "docs" / "RUNBOOK.md",
            REPO_ROOT / "docs" / "COST.md",
        ]
        for path in doc_files:
            text = path.read_text(encoding="utf-8")
            for match in re.findall(r"\b\d{12}\b", text):
                self.assertIn(match, allowed_dummy_ids, f"Potential real AWS account ID {match} in {path}")
            self.assertNotRegex(text, r"sk_live_[A-Za-z0-9]+", f"Live Stripe key found in {path}")

    def test_architecture_drawio_is_valid_multi_page_mxfile(self) -> None:
        drawio_path = REPO_ROOT / "docs" / "architecture.drawio"
        self.assertTrue(drawio_path.is_file(), "Missing docs/architecture.drawio")
        root = ET.parse(drawio_path).getroot()
        self.assertEqual(root.tag, "mxfile")
        diagrams = root.findall("diagram")
        self.assertEqual(len(diagrams), 3, "Expected 3 pages in docs/architecture.drawio")
        for diagram in diagrams:
            cells = diagram.findall(".//mxCell")
            ids = {c.attrib["id"] for c in cells}
            self.assertEqual(len(ids), len(cells), f"Duplicate mxCell IDs in {diagram.attrib.get('name')}")
            for cell in cells:
                parent = cell.attrib.get("parent")
                if parent is not None:
                    self.assertIn(parent, ids)
                if cell.attrib.get("edge") == "1":
                    self.assertIn(cell.attrib["source"], ids)
                    self.assertIn(cell.attrib["target"], ids)


if __name__ == "__main__":
    unittest.main()
