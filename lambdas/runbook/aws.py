"""Centralized AWS client factory enforcing static stability (Section 1.2 & 1.3).

All failover and failback Python modules MUST construct AWS clients exclusively via this
factory. Enforces at runtime:
  - Pinned strictly to the configured standby control-plane Region (read from env/config).
  - Forces `AWS_STS_REGIONAL_ENDPOINTS=regional`.
  - Raises `StaticStabilityError` on any Route 53, ARC, Global Accelerator, EventBridge,
    or Step Functions service request, or any attempt to target a non-standby Region.
"""

from __future__ import annotations

import os
from typing import Any

import boto3
from botocore.config import Config

FORBIDDEN_SERVICES = frozenset(
    {
        "route53",  # static-stability-guard
        "route53domains",  # static-stability-guard
        "route53-recovery-control-config",  # static-stability-guard
        "route53-recovery-cluster",  # static-stability-guard
        "route53-recovery-readiness",  # static-stability-guard
        "route53resolver",  # static-stability-guard
        "globalaccelerator",  # static-stability-guard
        "events",  # static-stability-guard
        "scheduler",  # static-stability-guard
        "stepfunctions",  # static-stability-guard
        "states",  # static-stability-guard
    }
)


class StaticStabilityError(RuntimeError):
    """Raised when runbook code attempts a forbidden service or cross-Region API call."""


class StandbyAwsFactory:
    """Centralized boto3 client factory pinned to the standby control-plane Region."""

    def __init__(self, standby_region: str | None = None) -> None:
        resolved = standby_region or os.environ.get("STANDBY_REGION") or os.environ.get("AWS_REGION")
        if not resolved:
            raise StaticStabilityError("STANDBY_REGION / AWS_REGION must be configured.")
        self.standby_region = resolved
        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._clients: dict[str, Any] = {}
        self._config = Config(connect_timeout=5, read_timeout=15, retries={"max_attempts": 3})

    def get_client(self, service_name: str, *, region_name: str | None = None) -> Any:
        normalized = service_name.strip().lower()
        if normalized in FORBIDDEN_SERVICES:
            raise StaticStabilityError(
                f"Service '{service_name}' is forbidden by static-stability invariants."
            )
        if region_name is not None and region_name != self.standby_region:
            raise StaticStabilityError(
                f"Cross-Region call to '{region_name}' denied; factory is pinned to '{self.standby_region}'."
            )
        if normalized not in self._clients:
            self._clients[normalized] = boto3.client(
                normalized,
                region_name=self.standby_region,
                config=self._config,
            )
        return self._clients[normalized]
