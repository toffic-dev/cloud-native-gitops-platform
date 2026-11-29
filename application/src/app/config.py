"""Runtime configuration, read from environment variables.

Kubernetes (via Helm values) sets these per environment. API_KEY is
delivered from HashiCorp Vault by the Vault Secrets Operator.
"""

import hashlib
import os
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Settings:
    app_name: str
    app_version: str
    environment: str
    # repr=False keeps the secret out of logs, tracebacks and debug output.
    api_key: str | None = field(default=None, repr=False)
    # Fault injection for progressive-delivery demos: fraction (0.0-1.0) of
    # requests to GET / that return HTTP 500. Health endpoints are unaffected,
    # so a "bad release" passes probes and must be caught by canary analysis.
    fault_error_rate: float = 0.0

    @property
    def api_key_fingerprint(self) -> str | None:
        """Short, non-reversible identifier of the key, to verify rotation
        without ever exposing the value."""
        if not self.api_key:
            return None
        return hashlib.sha256(self.api_key.encode()).hexdigest()[:8]


def _parse_rate(raw: str | None) -> float:
    try:
        value = float(raw) if raw else 0.0
    except ValueError:
        return 0.0
    return min(max(value, 0.0), 1.0)


def get_settings() -> Settings:
    return Settings(
        app_name=os.getenv("APP_NAME", "gitops-demo-api"),
        app_version=os.getenv("APP_VERSION", "0.1.0"),
        environment=os.getenv("APP_ENV", "local"),
        api_key=os.getenv("API_KEY") or None,
        fault_error_rate=_parse_rate(os.getenv("FAULT_ERROR_RATE")),
    )
