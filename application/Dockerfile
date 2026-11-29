# syntax=docker/dockerfile:1

# ---- Build stage: install dependencies into an isolated virtualenv ----
FROM python:3.14-slim AS builder

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install -r requirements.txt \
 # pip is only needed at build time; its vendored libraries carry CVEs.
 && pip uninstall -y pip


# ---- Runtime stage: minimal image, non-root user ----
FROM python:3.14-slim AS runtime

ARG APP_VERSION=0.1.0

LABEL org.opencontainers.image.title="gitops-demo-api" \
      org.opencontainers.image.source="https://github.com/toffic-dev/cloud-native-gitops-platform" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="${APP_VERSION}"

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=${APP_VERSION}

# Apply OS security patches and remove the base image's pip/ensurepip
# (not needed at runtime, and their vendored libraries carry CVEs).
# Fixed numeric UID/GID so Kubernetes can enforce runAsNonRoot.
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && python -m pip uninstall -y pip \
 && rm -rf /usr/local/lib/python3.14/ensurepip \
 && groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY --chown=app:app src/ ./src/

USER 10001

EXPOSE 8000

# Local/Compose healthcheck only; Kubernetes uses its own liveness/readiness probes.
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health/ready', timeout=2).status == 200 else 1)"]

CMD ["uvicorn", "app.main:app", "--app-dir", "src", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--no-server-header"]
