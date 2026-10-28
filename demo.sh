#!/usr/bin/env bash
# OpenTelemetry on Kubernetes, in one command.
#
#   ./demo.sh          deploy everything, start the shoppers, print Grafana's URL
#   ./demo.sh down     remove everything (the otel-demo namespace)
#
# Needs kubectl and a running cluster: Docker Desktop with Kubernetes turned on
# (Settings > Kubernetes). On Windows, run it from Git Bash.
set -euo pipefail
cd "$(dirname "$0")"

ns=otel-demo
grafana=http://localhost:3000
shop=http://localhost:8088

say() { printf '\n== %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null || die "kubectl not found. Docker Desktop installs it; reopen Git Bash after installing."

# Use Docker Desktop's cluster whenever it exists, even if kubectl currently
# points elsewhere (an AKS cluster left over from another lab, say).
# KUBE_CONTEXT=<name> ./demo.sh picks another one.
context=${KUBE_CONTEXT:-}
if [[ -z $context ]] && kubectl config get-contexts docker-desktop >/dev/null 2>&1; then
  context=docker-desktop
fi
[[ -n $context ]] && kc="kubectl --context $context" || kc=kubectl
kubectl() { command kubectl ${context:+--context "$context"} "$@"; }

kubectl get nodes --request-timeout=10s >/dev/null 2>&1 ||
  die "no Kubernetes cluster answers. In Docker Desktop: Settings > Kubernetes > Enable Kubernetes, wait for the green light, then try again."

case ${1:-up} in
  down)
    say "Removing the $ns namespace and everything in it"
    kubectl delete namespace "$ns" --ignore-not-found --wait=true
    exit
    ;;
  up) ;;
  *) die "usage: $0 [up|down]" ;;
esac

say "Deploying to ${context:-$(kubectl config current-context)}"
kubectl apply -f k8s/

say "Waiting for all pods (the first run downloads about 1.5 GB of images; give it a few minutes)"
kubectl -n "$ns" wait --for=condition=Available deployment --all --timeout=600s ||
  die "not everything started. See which pod is stuck: $kc -n $ns get pods"

# grafana_up: Grafana answers on localhost (Docker Desktop publishes
# LoadBalancer services there). Only the exit status is used, never the output.
grafana_up() { curl -fs --max-time 3 -o /dev/null "$grafana/api/health"; }

say "Waiting for Grafana on $grafana"
for _ in $(seq 1 30); do grafana_up && break; sleep 2; done

if grafana_up; then
  cat <<EOF

  Ready. Open this in your browser:

      $grafana

  The "Shop, live" dashboard refreshes every 5 seconds; give the graphs a minute to fill.
  The shop itself:  $shop   (try $shop/api/products)
  More traffic:     $kc -n $ns set env deployment/loadgen SHOPPERS=20
  Remove it all:    ./demo.sh down
EOF
else
  # The cluster does not publish LoadBalancers on localhost (or port 3000 is
  # taken): reach Grafana through kubectl instead, for as long as this runs.
  cat <<EOF

  Grafana is running but not reachable on $grafana directly.
  Forwarding it through kubectl instead. Keep this window open and browse to:

      http://localhost:3300

  (Ctrl+C stops the forwarding; everything keeps running in the cluster.)
EOF
  kubectl -n "$ns" port-forward service/grafana 3300:3000
fi
