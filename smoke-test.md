# Smoke Test — revive checklist

Start Docker Desktop first. Run from repo root.

## Phase 1 — Docker Compose

| # | Command | Expect |
|---|---|---|
| 1 | `docker compose up -d --build` | builds image, starts stack |
| 2 | `docker compose ps` | postgres healthy · migrate exited (0) · api up |
| 3 | `curl -s localhost:8080/prices` | empty (nothing fetched yet) |
| 4 | `docker compose run --rm fetcher` | one row per symbol inserted |
| 5 | `curl -s localhost:8080/prices` | BTCUSDT, ETHUSDT present |
| 6 | `docker compose down` | stops stack (`-v` also wipes DB) |

- Flow: `fetcher → Binance → postgres ← api`. Postgres is the only link between them.
- `migrate` is one-shot. `api` waits for it to exit 0.
- Peek DB (no secrets printed):
  `docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\dt"'`

## Phase 2 — kind + Terraform

| # | Where | Command | Expect |
|---|---|---|---|
| 1 | `terraform/envs/local/cluster` | `terraform apply` | kind cluster `price-board` |
| 2 | same | `kind get clusters` | `price-board` listed |
| 3 | same | `export KUBECONFIG=$PWD/price-board-config` | kubectl points at kind |
| 4 | same | `kubectl get nodes` | 1 node, `Ready` |
| 5 | `terraform/envs/local/platform` | `terraform apply` | namespace, secret, traefik, postgres (waits for Ready) |
| 6 | any | `kubectl -n price-board describe secret price-board-db` | 3 keys, sizes only (no values) |
| 7 | any | `curl -i localhost` | `404` from Traefik = reachable (the app only answers on `price-board.localhost`) |
| 8 | any | `kubectl -n price-board get pods,pvc` | `postgres-0` 1/1 Running · `data-postgres-0` Bound |
| 9 | any | `kubectl -n price-board exec postgres-0 -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select 1;"'` | prints `1` |

- `platform` reads the `cluster` state file to get the API endpoint and certs. Apply `cluster` first.
- Needs `platform/terraform.tfvars` (copy from `.example`; gitignored).
- API port is random on each create. Re-applying `platform` picks up the new one.
- Teardown: `terraform destroy` in `platform`, then in `cluster` (reverse order).
- Destroying the cluster wipes Postgres data (the PVC lives inside the kind node).

## Phase 3 — App on kind (Kustomize)

Needs Phase 2 applied. `export KUBECONFIG=$PWD/terraform/envs/local/cluster/price-board-config`

| # | Command | Expect |
|---|---|---|
| 1 | `docker build -t price-board:dev ./app` | app image built |
| 2 | `docker build --target migrate -t price-board-migrate:dev ./app` | migrate image built |
| 3 | `kind load docker-image price-board:dev price-board-migrate:dev --name price-board` | both loaded |
| 4 | `kubectl apply -k k8s/overlays/dev` | 5 objects created / configured |
| 5 | `kubectl get pods -n price-board -w` | api `Init:0/1` → `1/1 Running` · fetcher `Completed` within ~1 min |
| 6 | `curl http://price-board.localhost/prices` | prices; change after ~1 min |
| 7 | `kubectl delete pod -n price-board -l app.kubernetes.io/component=api` | new api pod `1/1 Running` |
| 8 | `kubectl delete pod -n price-board postgres-0` | api `0/1`, no restart → back to `1/1`; rows kept |

## Gotchas

- Docker socket error → Docker Desktop isn't running.
- `curl localhost`: connection refused = no cluster · reset/empty reply = no Traefik · `404` = OK.
- `terraform init` only after adding a provider/module or changing versions.
- `kubectl` version: gcloud's v1.35 comes first in PATH, which is why the node image is pinned to v1.36.4.
