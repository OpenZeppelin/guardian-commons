# Local observability

Prometheus and Grafana for a Guardian server's metrics endpoint, for local
development and load tests. The product supplies its Grafana dashboards (JSON,
using the datasource uid `guardian-prometheus`) and the scrape target; this
directory supplies the rest, so every product's local stack works the same way.

| Variable | Default | Meaning |
|---|---|---|
| `OBS_DASHBOARDS` | required | Absolute path of the product's dashboards directory |
| `OBS_TARGET` | `host.docker.internal:9464` | The server's metrics listener, as the Prometheus container reaches it |
| `OBS_METRICS_PATH` | `/metrics` | Metrics path |
| `OBS_BEARER_TOKEN` | none | The server's metrics bearer token, if it needs one |
| `OBS_JOB` | `server` | Prometheus job label |
| `PROMETHEUS_PORT`, `GRAFANA_PORT` | 9090, 3001 | Loopback ports on the host |

A server on the host must bind its metrics listener where the container can
reach it: on Docker Desktop `127.0.0.1` works through `host.docker.internal`;
on Linux bind `0.0.0.0`, which the servers allow only with a bearer token.

Both containers bind loopback only and Grafana has anonymous admin access:
never expose this stack.
