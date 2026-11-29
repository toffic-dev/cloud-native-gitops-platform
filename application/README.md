# Application — gitops-demo-api

A small FastAPI service used as the workload for the platform.

## Endpoints

| Path | Purpose |
|---|---|
| `GET /` | Service name, version and environment |
| `GET /health/live` | Liveness probe — process is running |
| `GET /health/ready` | Readiness probe — returns 503 until startup completes |
| `GET /metrics` | Prometheus metrics (`http_requests_total`, `http_request_duration_seconds`) |
| `GET /docs` | Interactive OpenAPI docs |

## Configuration

| Variable | Default |
|---|---|
| `APP_NAME` | `gitops-demo-api` |
| `APP_VERSION` | `0.1.0` |
| `APP_ENV` | `local` |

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
