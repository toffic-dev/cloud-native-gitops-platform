"""Runtime configuration, read from environment variables.

Kubernetes (via Helm values) will set these per environment.
"""

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    app_name: str
    app_version: str
    environment: str


def get_settings() -> Settings:
    return Settings(
        app_name=os.getenv("APP_NAME", "gitops-demo-api"),
        app_version=os.getenv("APP_VERSION", "0.1.0"),
        environment=os.getenv("APP_ENV", "local"),
    )
