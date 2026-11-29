# Application: gitops-demo-api

A small FastAPI service used as the workload for the platform.

## Endpoints

| Path | Purpose |
|---|---|
| `GET /` | Service name, version, environment, and whether `API_KEY` is loaded (with a short fingerprint, never the value) |
| `GET /health/live` | Liveness probe: the process is running |
| `GET /health/ready` | Readiness probe: returns 503 until startup completes |
| `GET /metrics` | Prometheus metrics (`http_requests_total`, `http_request_duration_seconds`) |
| `GET /docs` | Interactive OpenAPI docs |

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `APP_NAME` | `gitops-demo-api` | Service name |
| `APP_VERSION` | `0.1.0` | Set to the image tag by Helm |
| `APP_ENV` | `local` | Environment name |
| `API_KEY` | unset | Delivered from Vault by the Vault Secrets Operator; never logged or returned |
| `FAULT_ERROR_RATE` | `0` | Test only: fraction (0–1) of `GET /` requests that return 500, for canary demos. Health endpoints are unaffected |

## Run locally (Git Bash)

```bash
cd application
python -m venv .venv
source .venv/Scripts/activate
pip install -r requirements-dev.txt

ruff check . && ruff format --check .
pytest -v

uvicorn app.main:app --app-dir src --reload
# open http://127.0.0.1:8000/docs
```

## Container

```bash
docker build -t gitops-demo-api:local .
docker run --rm -p 8000:8000 gitops-demo-api:local
```

Multi-stage build, non-root user (UID 10001), no pip in the runtime image,
healthcheck on `/health/ready`.
