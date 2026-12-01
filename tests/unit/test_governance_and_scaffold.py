"""Governance, multi-account matrix, CODEOWNERS, and CI/CD guardrail tests (Milestone 1)."""

from __future__ import annotations

import ipaddress
import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
ENVIRONMENTS = ("dev", "test", "qa", "stage", "prod")
TEAMS = (
    "@acme/platform-infra",
    "@acme/data-platform",
    "@acme/booking-services",
    "@acme/ai-cx",
    "@acme/sre-resiliency",
)


class TestMultiAccountGovernance(unittest.TestCase):
    def test_all_five_environments_exist_in_bootstrap_and_live(self) -> None:
        for env in ENVIRONMENTS:
            self.assertTrue(
                (REPO_ROOT / "infra" / "bootstrap" / env / "main.tf").is_file(),
                f"Missing infra/bootstrap/{env}/main.tf",
            )
            self.assertTrue(
                (REPO_ROOT / "infra" / "bootstrap" / env / "terraform.tfvars.example").is_file(),
                f"Missing infra/bootstrap/{env}/terraform.tfvars.example",
            )
            self.assertTrue(
                (REPO_ROOT / "infra" / "live" / env / "env.hcl").is_file(),
                f"Missing infra/live/{env}/env.hcl",
            )

    def test_vpc_cidrs_are_non_overlapping_across_all_accounts_and_regions(self) -> None:
        cidr_re = re.compile(r'"(us-east-1|us-west-2|us-east-2)"\s*=\s*"(\d+\.\d+\.\d+\.\d+/\d+)"')
        networks: list[tuple[str, ipaddress.IPv4Network]] = []

        for env in ENVIRONMENTS:
            content = (REPO_ROOT / "infra" / "live" / env / "env.hcl").read_text(encoding="utf-8")
            matches = cidr_re.findall(content)
            expected_regions = 2 if env == "prod" else 3
            self.assertEqual(
                len(matches),
                expected_regions,
                f"Expected {expected_regions} VPC CIDRs in {env}/env.hcl, found {len(matches)}",
            )
            for region, cidr in matches:
                net = ipaddress.IPv4Network(cidr)
                for prev_label, prev_net in networks:
                    self.assertFalse(
                        net.overlaps(prev_net),
                        f"Overlapping VPC CIDRs: {env}/{region} ({net}) overlaps {prev_label} ({prev_net})",
                    )
                networks.append((f"{env}/{region}", net))

    def test_prod_guardrails_and_no_loadgen_directory(self) -> None:
        prod_hcl = (REPO_ROOT / "infra" / "live" / "prod" / "env.hcl").read_text(encoding="utf-8")
        self.assertIn('public_domain  = "example.com"', prod_hcl)
        self.assertIn("aurora_deletion_protection   = true", prod_hcl)
        self.assertIn("operator_mfa_required       = true", prod_hcl)
        self.assertIn("enable_fis_drills      = false", prod_hcl)
        self.assertIn("enable_loadgen         = false", prod_hcl)
        self.assertFalse(
            (REPO_ROOT / "infra" / "live" / "prod" / "us-east-2").exists(),
            "prod must not deploy us-east-2/loadgen",
        )

    def test_no_real_aws_account_ids_committed_in_env_or_bootstrap(self) -> None:
        account_id_re = re.compile(r"\b\d{12}\b")
        allowed_placeholders = {"000000000000", "111122223333"}
        for env in ENVIRONMENTS:
            for path in (
                REPO_ROOT / "infra" / "live" / env / "env.hcl",
                REPO_ROOT / "infra" / "bootstrap" / env / "terraform.tfvars.example",
            ):
                text = path.read_text(encoding="utf-8")
                for match in account_id_re.findall(text):
                    self.assertIn(
                        match,
                        allowed_placeholders,
                        f"Suspicious 12-digit account ID '{match}' found in {path}",
                    )

    def test_root_hcl_enforces_native_lockfile_and_mandatory_tags(self) -> None:
        org_hcl = (REPO_ROOT / "infra" / "live" / "org.hcl").read_text(encoding="utf-8")
        root_hcl = (REPO_ROOT / "infra" / "live" / "root.hcl").read_text(encoding="utf-8")
        # Default backend is s3-native, with hcp-terraform available as a runtime toggle.
        self.assertIn('get_env("IAC_STATE_BACKEND", "s3-native")', org_hcl)
        self.assertIn('backend "s3"', root_hcl)
        self.assertIn("use_lockfile = true", root_hcl)
        self.assertIn('local.iac_state_backend == "hcp-terraform"', root_hcl)
        self.assertIn("cloud {", root_hcl)
        self.assertIn("hcp_workspace_name", root_hcl)
        self.assertIn('required_version = ">= 1.11.0"', root_hcl)
        for tag in ("project", "app", "env", "team", "region-role", "managed-by"):
            self.assertIn(f"{tag}", root_hcl)
        self.assertTrue(
            (REPO_ROOT / "infra" / "bootstrap" / "hcp-workspaces" / "main.tf").is_file(),
            "Missing optional infra/bootstrap/hcp-workspaces/main.tf",
        )


class TestCodeownersAndWorkflows(unittest.TestCase):
    def test_codeowners_maps_all_five_teams_to_valid_paths(self) -> None:
        codeowners = REPO_ROOT / ".github" / "CODEOWNERS"
        self.assertTrue(codeowners.is_file(), "Missing .github/CODEOWNERS")
        lines = codeowners.read_text(encoding="utf-8").splitlines()
        full_text = "\n".join(lines)

        for team in TEAMS:
            self.assertIn(team, full_text, f"Team {team} missing from .github/CODEOWNERS")

        for raw_line in lines:
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            pattern = line.split()[0]
            if "*" in pattern:
                continue
            rel = pattern.lstrip("/").rstrip("/")
            self.assertTrue(
                (REPO_ROOT / rel).exists(),
                f"CODEOWNERS path '{pattern}' does not exist in repository",
            )

    def test_github_workflows_enforce_oidc_static_stability_and_deploy_mark(self) -> None:
        pr_ci = (REPO_ROOT / ".github" / "workflows" / "pr-ci.yml").read_text(encoding="utf-8")
        promote = (REPO_ROOT / ".github" / "workflows" / "build-and-promote.yml").read_text(
            encoding="utf-8"
        )
        drift = (REPO_ROOT / ".github" / "workflows" / "drift-detection.yml").read_text(
            encoding="utf-8"
        )

        # Static stability lint mandatory in PR CI and build pipeline.
        self.assertIn("python3 tools/runbook_lint.py", pr_ci)
        self.assertIn("python3 tools/runbook_lint.py", promote)

        # OIDC federation + regional STS endpoints (no static AWS access keys).
        for name, wf in (("pr-ci", pr_ci), ("build-and-promote", promote), ("drift", drift)):
            self.assertIn("id-token: write", wf, f"{name} must enable OIDC id-token: write")
            self.assertIn("AWS_STS_REGIONAL_ENDPOINTS: regional", wf)
            self.assertNotIn("AWS_SECRET_ACCESS_KEY", wf, f"{name} must never use static AWS keys")

        # Deploy-mark suppression before stage and prod rollouts (Section 5.3).
        self.assertIn("./tools/deploy-mark.sh --env stage", promote)
        self.assertIn("./tools/deploy-mark.sh --env prod", promote)

        # Drift detection runs nightly on cron across all 5 environments.
        self.assertIn("cron:", drift)
        for env in ENVIRONMENTS:
            self.assertIn(env, drift)

    def test_gitignore_protects_state_plans_and_tfvars(self) -> None:
        gitignore = (REPO_ROOT / ".gitignore").read_text(encoding="utf-8")
        for pattern in ("*.tfstate", "*.tfplan", "**/.terraform/", "**/.terragrunt-cache/", "*.tfvars"):
            self.assertIn(pattern, gitignore, f"Missing {pattern} in .gitignore")


if __name__ == "__main__":
    unittest.main()
