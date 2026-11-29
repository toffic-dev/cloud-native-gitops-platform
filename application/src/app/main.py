"""FastAPI application exposing info, health and Prometheus metrics endpoints."""

import logging
import random
import time
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

from app.config import get_settings

REQUEST_COUNT = Counter(
    "http_requests_total",
    "Total HTTP requests",
    ["method", "path", "status"],
)
REQUEST_LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["method", "path"],
)


logger = logging.getLogger("uvicorn.error")


def create_app() -> FastAPI:
    settings = get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        # Startup work (e.g. connecting to dependencies) goes here.
        if settings.fault_error_rate > 0:
            logger.warning(
                "FAULT INJECTION ACTIVE: %.0f%% of GET / requests will return 500",
                settings.fault_error_rate * 100,
            )
        app.state.ready = True
        yield
        app.state.ready = False

    app = FastAPI(title=settings.app_name, version=settings.app_version, lifespan=lifespan)
    app.state.ready = False

    @app.middleware("http")
    async def record_metrics(request: Request, call_next):
        start = time.perf_counter()
        response = await call_next(request)
        # Use the route template (e.g. /items/{id}) to keep label cardinality bounded.
        route = request.scope.get("route")
        path = getattr(route, "path", "unmatched")
        REQUEST_LATENCY.labels(request.method, path).observe(time.perf_counter() - start)
        REQUEST_COUNT.labels(request.method, path, str(response.status_code)).inc()
        return response

    @app.get("/")
    async def root() -> dict[str, object]:
        if settings.fault_error_rate and random.random() < settings.fault_error_rate:
            raise HTTPException(status_code=500, detail="injected fault")
        return {
            "service": settings.app_name,
            "version": settings.app_version,
            "environment": settings.environment,
            "secrets": {
                "api_key_loaded": settings.api_key is not None,
                "api_key_fingerprint": settings.api_key_fingerprint,
            },
        }

    @app.get("/health/live")
    async def liveness() -> dict[str, str]:
        """Kubernetes liveness probe: the process is running."""
        return {"status": "alive"}

    @app.get("/health/ready")
    async def readiness(request: Request) -> JSONResponse:
        """Kubernetes readiness probe: the app can serve traffic."""
        if request.app.state.ready:
            return JSONResponse({"status": "ready"})
        return JSONResponse({"status": "not ready"}, status_code=503)

    @app.get("/metrics", include_in_schema=False)
    async def metrics() -> Response:
        return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)

    return app


app = create_app()
