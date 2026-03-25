# Hands-On Code Lab: Bifrost AI Gateway + OTEL Metrics

**Meetup: Grafana Cloud & AI Observability**
**Presenter: Joel Vasallo | March 25, 2026 | ~5 minutes live walkthrough**

---

## Overview

In this code lab, you'll set up a local AI Gateway using **Bifrost**, configure it with **Anthropic (Claude)** as an LLM provider, send requests through the gateway, and observe **OpenTelemetry metrics** in a local Grafana instance — all via Docker Compose.

### Architecture

```
┌──────────────┐       ┌─────────────────┐       ┌──────────────────┐
│   Your App   │──────▶│  Bifrost Gateway │──────▶│  Anthropic API   │
│  (curl/code) │       │  (port 8080)     │       │  (Claude)        │
└──────────────┘       └────────┬─────────┘       └──────────────────┘
                                │
                         OTLP Export
                                │
                       ┌────────▼─────────┐
                       │  OTEL Collector   │
                       │  (port 4317)      │
                       └────────┬─────────┘
                                │
                    ┌───────────┼───────────┐
                    ▼           ▼           ▼
              ┌──────────┐ ┌────────┐ ┌─────────┐
              │Prometheus│ │ Tempo  │ │  Loki   │
              │(metrics) │ │(traces)│ │ (logs)  │
              └─────┬────┘ └───┬────┘ └────┬────┘
                    └──────────┼───────────┘
                               ▼
                       ┌──────────────┐
                       │   Grafana    │
                       │ (port 3000)  │
                       └──────────────┘
```

---

## Prerequisites

- **Docker** and **Docker Compose** installed
- An **Anthropic API key** ([console.anthropic.com](https://console.anthropic.com))
- A terminal and a text editor
- ~10 minutes (5 min setup + 5 min exploration)

---

## Step 1: Create the Project Structure

```bash
mkdir bifrost-otel-lab && cd bifrost-otel-lab
```

Create the following files:

### `docker-compose.yml`

```yaml
version: "3.8"

services:
  # ── Bifrost AI Gateway ──
  bifrost:
    image: maximhq/bifrost:latest
    container_name: bifrost-gateway
    ports:
      - "8080:8080"
    environment:
      - BIFROST_LOG_LEVEL=info
      - BIFROST_ENABLE_UI=true
      - OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector:4317
      - OTEL_SERVICE_NAME=bifrost-gateway
    volumes:
      - bifrost-data:/app/data
    depends_on:
      - otel-collector
    networks:
      - observability

  # ── OpenTelemetry Collector ──
  otel-collector:
    image: otel/opentelemetry-collector-contrib:latest
    container_name: otel-collector
    command: ["--config", "/etc/otelcol/config.yaml"]
    ports:
      - "4317:4317"   # OTLP gRPC
      - "4318:4318"   # OTLP HTTP
      - "8888:8888"   # Prometheus metrics (collector self-monitoring)
      - "8889:8889"   # Prometheus exporter
    volumes:
      - ./otel-config.yaml:/etc/otelcol/config.yaml:ro
    networks:
      - observability

  # ── Prometheus ──
  prometheus:
    image: prom/prometheus:latest
    container_name: prometheus
    ports:
      - "9090:9090"
    volumes:
      - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro
    networks:
      - observability

  # ── Grafana ──
  grafana:
    image: grafana/grafana:latest
    container_name: grafana
    ports:
      - "3000:3000"
    environment:
      - GF_SECURITY_ADMIN_PASSWORD=admin
      - GF_SECURITY_ADMIN_USER=admin
    volumes:
      - grafana-data:/var/lib/grafana
      - ./grafana-datasources.yml:/etc/grafana/provisioning/datasources/datasources.yml:ro
    depends_on:
      - prometheus
    networks:
      - observability

volumes:
  bifrost-data:
  grafana-data:

networks:
  observability:
    driver: bridge
```

### `otel-config.yaml`

```yaml
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

processors:
  batch:
    timeout: 5s
    send_batch_size: 1024

exporters:
  # Export metrics to Prometheus
  prometheus:
    endpoint: "0.0.0.0:8889"
    namespace: "bifrost"
    resource_to_telemetry_conversion:
      enabled: true

  # Log to console for debugging
  debug:
    verbosity: basic

service:
  pipelines:
    metrics:
      receivers: [otlp]
      processors: [batch]
      exporters: [prometheus, debug]
    traces:
      receivers: [otlp]
      processors: [batch]
      exporters: [debug]
```

### `prometheus.yml`

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:
  # Scrape OTEL Collector's Prometheus exporter
  - job_name: "otel-collector"
    static_configs:
      - targets: ["otel-collector:8889"]

  # Scrape Bifrost's native Prometheus metrics
  - job_name: "bifrost"
    static_configs:
      - targets: ["bifrost:8080"]
    metrics_path: "/metrics"
```

### `grafana-datasources.yml`

```yaml
apiVersion: 1

datasources:
  - name: Prometheus
    type: prometheus
    access: proxy
    url: http://prometheus:9090
    isDefault: true
    editable: true
```

---

## Step 2: Start the Stack

```bash
docker compose up -d
```

Verify all containers are running:

```bash
docker compose ps
```

Expected output — 4 services all showing "running":

```
NAME               STATUS
bifrost-gateway    running
otel-collector     running
prometheus         running
grafana            running
```

---

## Step 3: Configure Anthropic as a Provider

Open the Bifrost UI at **http://localhost:8080** or use the API:

```bash
curl -X POST http://localhost:8080/v1/providers \
  -H "Content-Type: application/json" \
  -d '{
    "name": "anthropic",
    "provider": "anthropic",
    "api_key": "YOUR_ANTHROPIC_API_KEY",
    "models": ["claude-sonnet-4-20250514"],
    "weight": 100
  }'
```

**Live demo tip:** Have this command pre-written in a script or just use the Bifrost Web UI to add the provider visually (more engaging for the audience).

### Verify the provider is configured:

```bash
curl http://localhost:8080/v1/models | python3 -m json.tool
```

You should see `claude-sonnet-4-6` in the model list.

---

## Step 4: Send Requests Through the Gateway

### Simple Chat Completion

```bash
curl -X POST http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "anthropic/claude-sonnet-4-6",
    "messages": [
      {
        "role": "user",
        "content": "Explain observability in one sentence."
      }
    ],
    "max_tokens": 100
  }'
```

### Send Multiple Requests (for better metrics)

```bash
# Run a quick load test — 10 requests
for i in $(seq 1 10); do
  curl -s -X POST http://localhost:8080/v1/chat/completions \
    -H "Content-Type: application/json" \
    -d '{
    "model": "anthropic/claude-sonnet-4-6",
      "messages": [{"role": "user", "content": "What is request number '"$i"'? Reply briefly."}],
      "max_tokens": 50
    }' &
done
wait
echo "All requests completed!"
```

---

## Step 5: Explore Metrics in Grafana

Open **http://localhost:3000** (login: `admin` / `admin`).

### Quick Exploration

1. Go to **Explore** → Select **Prometheus** data source
2. Try these queries:

**Total requests through the gateway:**
```promql
sum(bifrost_gen_ai_client_operation_duration_count)
```

**Average request latency:**
```promql
avg(rate(bifrost_gen_ai_client_operation_duration_sum[5m]) / rate(bifrost_gen_ai_client_operation_duration_count[5m]))
```

**Token usage:**
```promql
sum by (gen_ai_token_type) (bifrost_gen_ai_client_token_usage_sum)
```

**Requests by model:**
```promql
sum by (gen_ai_request_model) (increase(bifrost_gen_ai_client_operation_duration_count[5m]))
```

### Build a Quick Dashboard

1. Click **+** → **New Dashboard**
2. Add panels for each of the queries above
3. Set the time range to **Last 15 minutes**
4. Show the audience the metrics flowing in real-time

---

## Step 6: What the Metrics Tell You

| Metric | What It Tracks | Why It Matters |
|--------|---------------|----------------|
| `gen_ai.client.operation.duration` | End-to-end request latency | Spot slow models or network issues |
| `gen_ai.client.token.usage` | Input/output token counts | Track cost and optimize prompts |
| `gen_ai.request.model` | Which model served the request | Compare model performance |
| `gen_ai.response.finish_reason` | Why the model stopped (stop, max_tokens, etc.) | Detect truncation issues |

---

## Cleanup

When you're done:

```bash
docker compose down -v
```

This removes all containers and volumes.

---

## Bonus: Connect to Grafana Cloud

To send metrics to Grafana Cloud instead of local Prometheus, update `otel-config.yaml`:

```yaml
exporters:
  otlphttp:
    endpoint: "https://otlp-gateway-<region>.grafana.net/otlp"
    headers:
      Authorization: "Basic <base64(instanceId:apiToken)>"

service:
  pipelines:
    metrics:
      receivers: [otlp]
      processors: [batch]
      exporters: [otlphttp]
```

Get your OTLP credentials from **Grafana Cloud → Your Stack → Configure → OpenTelemetry**.

---

## Troubleshooting

**Bifrost container won't start?**
Check logs: `docker compose logs bifrost`

**No metrics appearing in Grafana?**
1. Verify OTEL collector is receiving data: `curl http://localhost:8888/metrics`
2. Check Prometheus targets: `http://localhost:9090/targets`
3. Make sure you've sent at least a few requests through the gateway

**Anthropic API errors?**
Verify your API key is correct and has sufficient credits. Check Bifrost logs for detailed error messages.

---

## Key Takeaways

- **Bifrost** acts as a unified gateway — swap providers without changing your app code
- **OpenTelemetry** gives you vendor-neutral observability for LLM operations
- **Grafana** brings it all together: metrics, traces, logs, and AI-powered investigation
- The entire local stack runs in 4 Docker containers and takes under 5 minutes to set up
