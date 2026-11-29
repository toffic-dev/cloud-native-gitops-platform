import pytest
from fastapi.testclient import TestClient

from app.main import create_app


@pytest.fixture
def client(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("APP_VERSION", "9.9.9-test")
    monkeypatch.setenv("APP_ENV", "test")
    with TestClient(create_app()) as c:  # context manager runs the lifespan
        yield c


def test_root_returns_service_info(client: TestClient):
    response = client.get("/")
    assert response.status_code == 200
    body = response.json()
    assert body["version"] == "9.9.9-test"
    assert body["environment"] == "test"
    assert body["service"]


def test_root_reports_no_secret_when_unset(client: TestClient, monkeypatch: pytest.MonkeyPatch):
    body = client.get("/").json()
    assert body["secrets"] == {"api_key_loaded": False, "api_key_fingerprint": None}


def test_root_reports_secret_fingerprint_but_never_the_value(monkeypatch: pytest.MonkeyPatch):
    secret = "s3cr3t-value-from-vault"
    monkeypatch.setenv("API_KEY", secret)
    with TestClient(create_app()) as c:
        response = c.get("/")
    body = response.json()
    assert body["secrets"]["api_key_loaded"] is True
    fingerprint = body["secrets"]["api_key_fingerprint"]
    assert len(fingerprint) == 8
    assert secret not in response.text


def test_settings_repr_hides_secret(monkeypatch: pytest.MonkeyPatch):
    from app.config import get_settings

    monkeypatch.setenv("API_KEY", "do-not-log-me")
    assert "do-not-log-me" not in repr(get_settings())


def test_fault_injection_off_by_default(client: TestClient):
    assert all(client.get("/").status_code == 200 for _ in range(50))


def test_fault_injection_fails_root_but_not_health(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("FAULT_ERROR_RATE", "1.0")
    with TestClient(create_app()) as c:
        assert c.get("/").status_code == 500
        assert c.get("/health/live").status_code == 200
        assert c.get("/health/ready").status_code == 200
        metrics = c.get("/metrics").text
    assert 'http_requests_total{method="GET",path="/",status="500"}' in metrics


@pytest.mark.parametrize(("raw", "expected"), [("0.3", 0.3), ("5", 1.0), ("-1", 0.0), ("abc", 0.0)])
def test_fault_rate_is_clamped(monkeypatch: pytest.MonkeyPatch, raw: str, expected: float):
    from app.config import get_settings

    monkeypatch.setenv("FAULT_ERROR_RATE", raw)
    assert get_settings().fault_error_rate == expected


def test_liveness(client: TestClient):
    response = client.get("/health/live")
    assert response.status_code == 200
    assert response.json() == {"status": "alive"}


def test_readiness_when_started(client: TestClient):
    response = client.get("/health/ready")
    assert response.status_code == 200
    assert response.json() == {"status": "ready"}


def test_readiness_before_startup():
    # Without the context manager the lifespan never runs, so the app is not ready.
    client = TestClient(create_app())
    response = client.get("/health/ready")
    assert response.status_code == 503
    assert response.json() == {"status": "not ready"}


def test_metrics_exposes_request_counters(client: TestClient):
    client.get("/")
    response = client.get("/metrics")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/plain")
    assert 'http_requests_total{method="GET",path="/",status="200"}' in response.text
    assert "http_request_duration_seconds_bucket" in response.text


def test_unknown_route_returns_404_and_uses_bounded_label(client: TestClient):
    response = client.get("/does-not-exist")
    assert response.status_code == 404
    metrics = client.get("/metrics").text
    assert 'path="unmatched",status="404"' in metrics
    assert "/does-not-exist" not in metrics
