# OpenTelemetry on Kubernetes, with no application code

A small shop of four web services, observed end to end with OpenTelemetry:
traces, metrics and logs, collected by the OpenTelemetry Collector, stored in
Tempo, Prometheus and Loki, and shown live in Grafana.

Every container is an official, well-known image. The services are plain
`nginx` (its `-otel` image has OpenTelemetry built in); nothing is built from
source and nothing needs a registry.

## Quickstart

You need Docker Desktop with Kubernetes turned on
(**Settings > Kubernetes > Enable Kubernetes**, then wait for the green light).
On Windows, use **Git Bash**.

```bash
git clone https://github.com/caelus-engineering-labs/k8s-otel-observability.git
cd k8s-otel-observability
./demo.sh
```

When it says **Ready**, open **http://localhost:3000**. That is the whole setup.

The first run downloads about 1.5 GB of images, so it can take a few minutes.
After that it is up in under a minute. When you are done: `./demo.sh down`.

## What you are looking at

```
                 shoppers (loadgen, in the cluster)
                        |
                        v
   localhost:8088   frontend --+--> catalog
                               |
                               +--> orders --> payments
                        |
     every service:     |  spans (OTLP/gRPC)   access logs (syslog, JSON, with trace_id)
                        v
                  OpenTelemetry Collector  <-- reads frontend's nginx stub_status
                   |         |          |
                traces     logs      metrics
                   v         v          v
                 Tempo     Loki    Prometheus  <-- Tempo also writes request,
                   \         |        /            error and latency metrics
                    \        |       /             from the spans
                     Grafana (localhost:3000)
```

| Service | Does |
|---|---|
| `frontend` | The shop's front door. `/api/products` and `/api/products/{id}` go to catalog, `/api/orders` to orders. |
| `catalog` | Five products. Ids 6 and 7 do not exist: 404. |
| `orders` | Hands each order to payments. |
| `payments` | A pretend card processor (a few lines of njs, also part of the official image): mostly 20-100ms, 1 in 10 takes 0.8-1.5s, 1 in 20 fails with 502. |
| `loadgen` | Five "shoppers" in the official `curl` image, browsing and buying non-stop. |

Because every service passes the W3C `traceparent` header on, one order is one
trace across frontend, orders and payments.

## The dashboard

**Shop, live** is Grafana's home page and refreshes every 5 seconds:

- **Top row:** requests per second, share of failed requests, p95 latency,
  orders per second, open connections at the frontend.
- **By service:** request rate, failure rate and p95 latency for each service.
  Watch a payments failure show up in orders and frontend too: it is the same
  request, seen by each service. The dots on the latency graph are exemplars:
  single requests, each linked to its trace.
- **Frontend:** requests by endpoint, and responses by status code (404 is the
  client's mistake, 502 is the shop's).
- **Latest failed and slow traces:** click a trace ID to see the whole request,
  span by span, and which service the time or the error came from.
- **Access logs:** every service's log lines, newest first.

## Jumping between signals

The links are set up already; nothing to configure:

1. **Trace to logs.** Open a trace, click a span, then its **Logs for this ...**
   button: the log lines of that very request.
2. **Log to trace.** Click a log line; next to its `trace_id`, **View trace**.
3. **Graph to trace.** Hover over an exemplar dot on the latency graph and
   follow its `trace_id`.
4. **Explore on your own.** **Drilldown > Traces / Logs / Metrics** in Grafana's
   menu, or **Explore** to write TraceQL, LogQL or PromQL yourself.

## Things to try

```bash
# Ten times the shoppers, and watch the graphs climb
kubectl -n otel-demo set env deployment/loadgen SHOPPERS=50

# Payments goes away: orders fail, and the failure shows in every service
kubectl -n otel-demo scale deployment/payments --replicas=0
kubectl -n otel-demo scale deployment/payments --replicas=1

# Call the shop yourself
curl http://localhost:8088/api/products
curl -X POST http://localhost:8088/api/orders
```

## How each signal gets there

| Signal | From | Through | To |
|---|---|---|---|
| Traces | nginx's `ngx_otel_module`, one span per request | Collector, `otlp` receiver | Tempo |
| Logs | nginx `access_log` as JSON over syslog, with `$otel_trace_id` | Collector, `syslog` receiver: parses the JSON and moves the trace id onto the log record | Loki (OTLP) |
| Request, error and latency metrics | the spans themselves | Tempo's metrics generator | Prometheus (remote write) |
| Connection metrics | nginx `stub_status` | Collector, `nginx` receiver | Prometheus (OTLP) |

Two limits worth knowing. nginx records the receiving side of each request
only, not the outgoing call, so Tempo cannot draw a service graph; the trace
view shows the same chain. And everything is kept in memory or `emptyDir`:
restarting a pod clears its data.

## Files

| File | What |
|---|---|
| `demo.sh` | Deploys, waits, prints the URL. `./demo.sh down` removes it all. |
| `k8s/00-namespace.yaml` | The `otel-demo` namespace. |
| `k8s/10-shop.yaml` | The four nginx services and their configuration. |
| `k8s/20-otel-collector.yaml` | The Collector and its pipelines. |
| `k8s/30-tempo.yaml`, `31-loki.yaml`, `32-prometheus.yaml` | The three stores. |
| `k8s/40-grafana.yaml` | Grafana, its data sources, their links, and the dashboard. |
| `k8s/50-loadgen.yaml` | The shoppers. |

## If something goes wrong

- **"no Kubernetes cluster answers":** turn on Kubernetes in Docker Desktop and
  wait until it shows as running.
- **It waits a long time at "Waiting for all pods":** the images are still
  downloading. `kubectl -n otel-demo get pods` shows which.
- **localhost:3000 is taken** by something else: `demo.sh` notices and forwards
  Grafana to **http://localhost:3300** instead; keep that window open.
- **kubectl points at another cluster** (from another lab): `demo.sh` always
  uses `docker-desktop` when it exists. For another cluster:
  `KUBE_CONTEXT=<name> ./demo.sh`.

## Versions

`nginx:1.30.5-otel`, `otel/opentelemetry-collector-contrib:0.162.0`,
`grafana/tempo:2.10.8`, `grafana/loki:3.7.8`, `prom/prometheus:v3.15.0`,
`grafana/grafana:13.2.4`, `curlimages/curl:8.22.0`.

Grafana lets anyone in as an admin without a password. That is fine on your
own laptop and wrong anywhere else.
