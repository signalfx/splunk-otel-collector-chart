#!/usr/bin/env bash
set -euo pipefail

# Node images built with kind v0.33.0 (Kubernetes 1.37) ship kindnet without resource limits,
# while older images set them equal to the requests. Functional test expectations assume
# limits, so set them here to keep a single fixture valid across Kubernetes versions.
# This is a no-op on images that already have the limits.
kubectl -n kube-system patch daemonset kindnet --type strategic -p \
  '{"spec":{"template":{"spec":{"containers":[{"name":"kindnet-cni","resources":{"limits":{"cpu":"100m","memory":"50Mi"}}}]}}}}'
kubectl -n kube-system rollout status daemonset/kindnet --timeout=120s
