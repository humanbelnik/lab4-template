#!/usr/bin/env bash
set -euo pipefail

variant=${1:-${VARIANT:-}}
deployment=${2:-${DEPLOYMENT_NAME:-}}
namespace=${3:-${NAMESPACE:-default}}

if [[ ! $variant =~ ^v[1-4]$ || -z $deployment ]]; then
  printf 'Usage: %s <v1|v2|v3|v4> <deployment> [namespace]\n' "$0" >&2
  exit 2
fi

postman="$variant/postman"
selector="app.kubernetes.io/name=$deployment"
deployment_replicas=$(kubectl -n "$namespace" get deployment "$deployment" -o jsonpath='{.spec.replicas}')
if [[ $deployment_replicas -lt 1 ]]; then
  printf 'Deployment %s must be running before the test\n' "$deployment" >&2
  exit 1
fi

environment=$(mktemp)
needs_restore=false
cleanup() {
  local status=$?
  trap - EXIT
  if [[ $needs_restore == true ]]; then
    kubectl -n "$namespace" scale deployment "$deployment" --replicas="$deployment_replicas" ||
      printf 'Failed to restore Deployment %s\n' "$deployment" >&2
  fi
  rm -f -- "$environment"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp "$postman/environment.json" "$environment"

url_args=()
if [[ -n ${BASE_URL:-} ]]; then
  url_args=(--env-var "baseUrl=${BASE_URL%/}")
fi

run_folder() {
  newman run "$postman/collection.json" \
    --folder "$1" --delay-request 100 --timeout-request 20000 --bail \
    --environment "$environment" --export-environment "$environment" \
    "${url_args[@]}"
}

run_folder success

for step in 1 2 3 4; do
  if (( step % 2 == 1 )); then
    printf '=== Step %d: stop %s ===\n' "$step" "$deployment"
    needs_restore=true
    kubectl -n "$namespace" scale deployment "$deployment" --replicas=0
    kubectl -n "$namespace" wait --for=delete pod --selector "$selector" --timeout=120s
  else
    printf '=== Step %d: start %s ===\n' "$step" "$deployment"
    kubectl -n "$namespace" scale deployment "$deployment" --replicas="$deployment_replicas"
    kubectl -n "$namespace" rollout status "deployment/$deployment" --timeout=120s
    needs_restore=false
  fi
  run_folder "step$step"
done
