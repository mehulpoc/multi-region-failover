"""Unit tests for tests/scenarios/phase2_switch_flip.py (Phase 2 DNS steering & 0-R53-write audit)."""

from __future__ import annotations

import datetime as dt
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))

import phase2_switch_flip as phase2  # noqa: E402


class SimulatedPhase2World:
    """Stateful in-memory simulator of S3 switches, CW alarm child, Route 53 failover DNS, and CloudTrail."""

    def __init__(self, r53_write_events: list[dict[str, Any]] | None = None) -> None:
        self.bucket = "acme-app1-dev-usw2-switches-111122223333"
        self.alarm_name = "acme-app1-dev-phase2-cw-alarm-child"
        self.switches: dict[str, str] = {
            "switch/app1/us-east-1": "STATE=ON;v=1;by=terraform;at=init;reason=bootstrap",
            "switch/app1/svc-booking/us-east-1": "STATE=ON;v=1;by=terraform;at=init;reason=bootstrap",
            "switch/app1/svc-api/us-east-1": "STATE=ON;v=1;by=terraform;at=init;reason=bootstrap",
        }
        self.alarm_state = "OK"
        self.r53_write_events = list(r53_write_events or [])
        self.put_history: list[tuple[str, str]] = []
        self.alarm_history: list[str] = []
        self.fail_next_dns_fqdn: str | None = None

    # SwitchBackend
    def get_switch(self, bucket: str, key: str) -> str:
        assert bucket == self.bucket
        return self.switches[key]

    def put_switch(self, bucket: str, key: str, payload: str) -> None:
        assert bucket == self.bucket
        self.switches[key] = payload
        self.put_history.append((key, payload))

    # AlarmBackend
    def set_alarm_state(self, alarm_name: str, state: str, _reason: str) -> None:
        assert alarm_name == self.alarm_name
        self.alarm_state = state
        self.alarm_history.append(state)

    # SsmBackend
    def get_parameter(self, name: str) -> str:
        if name.endswith("/switches/bucket-name"):
            return self.bucket
        if name.endswith("/switches/phase2-alarm-name"):
            return self.alarm_name
        raise KeyError(name)

    # DnsBackend (models inverted S3 checks + calculated AND checks)
    def resolve_txt(self, fqdn: str, _vantage: str) -> list[str]:
        if self.fail_next_dns_fqdn == fqdn:
            return ["region=us-east-1;stuck=true"]

        app_healthy = phase2.parse_switch_state(self.switches["switch/app1/us-east-1"]) != "OFF"
        if fqdn.startswith("probe."):
            return [f"region={'us-east-1' if app_healthy else 'us-west-2'};scope=app"]

        if fqdn.startswith("alarm-probe."):
            alarm_healthy = self.alarm_state != "ALARM"
            primary_healthy = app_healthy and alarm_healthy
            return [f"region={'us-east-1' if primary_healthy else 'us-west-2'};scope=alarm-child"]

        for svc in ("svc-booking", "svc-api"):
            if fqdn.startswith(f"{svc}-probe."):
                svc_healthy = phase2.parse_switch_state(self.switches[f"switch/app1/{svc}/us-east-1"]) != "OFF"
                primary_healthy = app_healthy and svc_healthy
                return [f"region={'us-east-1' if primary_healthy else 'us-west-2'};service={svc}"]

        return []

    # CloudTrailBackend
    def list_r53_write_events(
        self, _start_time: dt.datetime, _end_time: dt.datetime
    ) -> list[dict[str, Any]]:
        return [ev for ev in self.r53_write_events if phase2.is_forbidden_r53_write_event(ev)]


class TestPhase2SwitchFlip(unittest.TestCase):
    def test_dry_run_is_default_and_writes_markdown_report(self) -> None:
        cfg = phase2.parse_args(["--env", "dev"])
        self.assertFalse(cfg.confirm)

        report = phase2.run_phase2(cfg)
        self.assertTrue(report.overall_passed)
        self.assertIn("DRY-RUN", report.mode)
        self.assertEqual(len(report.cloudtrail_r53_writes), 0)

        with tempfile.TemporaryDirectory() as tmp:
            out = phase2.write_report(report, Path(tmp) / "phase2.md")
            md = out.read_text(encoding="utf-8")
            self.assertIn("`PASS`", md)
            self.assertIn("DRY-RUN", md)
            self.assertIn("Route 53 Write API Calls in CloudTrail:** `0`", md)

    def test_full_phase2_confirm_lifecycle_passes_with_zero_r53_writes(self) -> None:
        # Include a benign read-only Route 53 event to verify read-only events are NOT flagged as writes.
        world = SimulatedPhase2World(
            r53_write_events=[
                {"EventSource": "route53.amazonaws.com", "EventName": "GetHealthCheckStatus", "Username": "sre"}
            ]
        )
        cfg = phase2.Phase2Config(
            env="dev",
            confirm=True,
            timeout_seconds=10,
            poll_interval_seconds=1,
            vantages=("1.1.1.1", "8.8.8.8"),
        )

        ticks = iter(float(i) for i in range(100))
        report = phase2.run_phase2(
            cfg,
            switches=world,
            dns=world,
            alarms=world,
            cloudtrail=world,
            ssm=world,
            sleep_fn=lambda _s: None,
            clock_fn=lambda: next(ticks),
        )

        self.assertTrue(report.overall_passed, msg=report.to_markdown())
        self.assertTrue(report.restored_cleanly)
        self.assertEqual(len(report.cloudtrail_r53_writes), 0)
        # Verify both switches & alarm ended restored cleanly.
        self.assertEqual(phase2.parse_switch_state(world.switches["switch/app1/us-east-1"]), "ON")
        self.assertEqual(phase2.parse_switch_state(world.switches["switch/app1/svc-booking/us-east-1"]), "ON")
        self.assertEqual(world.alarm_state, "OK")
        # Verify version increments on S3 switch payloads (v=1 -> v=2 OFF -> v=3 ON).
        self.assertIn(";v=2;", world.put_history[0][1])
        self.assertIn(";v=3;", world.put_history[1][1])

    def test_cloudtrail_r53_write_event_fails_verification(self) -> None:
        world = SimulatedPhase2World(
            r53_write_events=[
                {
                    "EventTime": "2026-11-30T23:00:00Z",
                    "EventSource": "route53.amazonaws.com",
                    "EventName": "ChangeResourceRecordSets",
                    "Username": "rogue-script",
                }
            ]
        )
        cfg = phase2.Phase2Config(env="dev", confirm=True, timeout_seconds=5, poll_interval_seconds=1)
        ticks = iter(float(i) for i in range(100))
        report = phase2.run_phase2(
            cfg,
            switches=world,
            dns=world,
            alarms=world,
            cloudtrail=world,
            ssm=world,
            sleep_fn=lambda _s: None,
            clock_fn=lambda: next(ticks),
        )

        self.assertFalse(report.overall_passed)
        self.assertEqual(len(report.cloudtrail_r53_writes), 1)
        self.assertIn("VIOLATION", report.to_markdown())
        self.assertIn("ChangeResourceRecordSets", report.to_markdown())

    def test_failed_baseline_aborts_without_any_mutation(self) -> None:
        world = SimulatedPhase2World()
        world.switches["switch/app1/us-east-1"] = "STATE=OFF;v=5;by=prior"
        cfg = phase2.Phase2Config(env="dev", confirm=True, timeout_seconds=2, poll_interval_seconds=1)
        ticks = iter(float(i) for i in range(100))
        report = phase2.run_phase2(
            cfg,
            switches=world,
            dns=world,
            alarms=world,
            cloudtrail=world,
            ssm=world,
            sleep_fn=lambda _s: None,
            clock_fn=lambda: next(ticks),
        )

        self.assertFalse(report.overall_passed)
        self.assertEqual(world.put_history, [])
        self.assertEqual(world.alarm_history, [])

    def test_finally_restores_switch_when_exception_occurs_mid_flip(self) -> None:
        world = SimulatedPhase2World()

        class ExplodingDns(SimulatedPhase2World):
            pass

        calls = {"count": 0}
        orig_resolve = world.resolve_txt

        def flaky_resolve(fqdn: str, vantage: str) -> list[str]:
            calls["count"] += 1
            # Let baseline pass (4 fqdns * 2 vantages = 8 calls), then blow up after APP switch flipped OFF.
            if calls["count"] > 8:
                raise RuntimeError("Simulated DNS vantage failure mid-flip")
            return orig_resolve(fqdn, vantage)

        world.resolve_txt = flaky_resolve  # type: ignore[method-assign]
        cfg = phase2.Phase2Config(env="dev", confirm=True, timeout_seconds=5, poll_interval_seconds=1)
        ticks = iter(float(i) for i in range(100))
        report = phase2.run_phase2(
            cfg,
            switches=world,
            dns=world,
            alarms=world,
            cloudtrail=world,
            ssm=world,
            sleep_fn=lambda _s: None,
            clock_fn=lambda: next(ticks),
        )

        self.assertFalse(report.overall_passed)
        self.assertTrue(report.restored_cleanly)
        # Crucial guarantee: APP switch was flipped OFF then restored back to ON in finally!
        self.assertEqual(phase2.parse_switch_state(world.switches["switch/app1/us-east-1"]), "ON")


if __name__ == "__main__":
    unittest.main()
