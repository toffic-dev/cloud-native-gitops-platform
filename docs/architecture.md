# Platform Architecture

## Overview

The platform uses a GitOps-based deployment architecture.

GitHub Actions is responsible for validating application changes,
building container images, scanning images and publishing artifacts.

Argo CD monitors the GitOps repository and reconciles Kubernetes
resources with the desired configuration stored in Git.

Helm provides reusable application deployment templates.

Prometheus and Grafana provide infrastructure and application
monitoring. Loki provides centralized logging.

HashiCorp Vault provides centralized secrets management.

Argo Rollouts provides progressive delivery and automated
deployment rollback based on defined analysis criteria.

## Deployment Flow

1. Developer pushes application changes.
2. GitHub Actions executes automated tests.
3. Docker builds a versioned application image.
4. Trivy scans the image.
5. The image is published to GHCR.
6. Deployment configuration is updated in Git.
7. Argo CD synchronizes the desired state.
8. Kubernetes deploys the application.
9. Observability tools monitor application health.

## Local Environment

The initial implementation uses a single-node local Kubernetes
cluster to minimize resource consumption and cloud expenses.

The local implementation is a development and demonstration
environment, not a claim of production high availability.
