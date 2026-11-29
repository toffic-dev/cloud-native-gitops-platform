# Cloud Native GitOps Platform

A production-oriented DevOps and Platform Engineering portfolio
project demonstrating automated application delivery, GitOps,
Kubernetes orchestration, infrastructure automation, security,
observability, progressive delivery and disaster recovery.

## Project Objectives

- Build and containerize a cloud-native application.
- Implement automated CI/CD using GitHub Actions.
- Scan container images for security vulnerabilities.
- Deploy applications to Kubernetes.
- Implement GitOps using Argo CD.
- Package applications using Helm.
- Manage application secrets securely using HashiCorp Vault.
- Implement monitoring, logging and alerting.
- Demonstrate canary deployments and rollback.
- Test backup, restoration and recovery procedures.

## Architecture

```text
Developer
    |
    v
GitHub Repository
    |
    v
GitHub Actions
    |
    +--> Automated Tests
    |
    +--> Docker Build
    |
    +--> Trivy Security Scan
    |
    v
GitHub Container Registry
    |
    v
Kubernetes Platform
    |
    +--> Argo CD
    +--> Helm
    +--> Vault
    +--> Argo Rollouts
    |
    v
Observability
    |
    +--> Prometheus
    +--> Grafana
    +--> Loki
    +--> Tempo
```

## Technology Stack

- Python / FastAPI
- Docker
- Kubernetes / K3s
- Terraform
- GitHub Actions
- GitHub Container Registry
- Argo CD
- Helm
- HashiCorp Vault
- Trivy
- Kyverno
- Prometheus
- Grafana
- Loki
- Argo Rollouts

## Project Status

Currently in development.

## Documentation

- Architecture: docs/architecture.md
- Setup Guide: docs/installation.md
- Security: docs/security.md
- Monitoring: docs/monitoring.md
- Disaster Recovery: docs/disaster-recovery.md

## Author

Toffic Mohammed

## License

MIT
