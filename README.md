# Price Board

Tracks crypto prices, stores history, shows a live board.

> 🚧 Work in progress. The app runs on Docker Compose and on a local kind cluster (Terraform + Kustomize). A merged `app/` change goes live by itself (GitHub Actions → GHCR → Argo CD). Next: observability + hardening.

## Architecture

```mermaid
flowchart LR
    B[Binance API<br/>/api/v3/ticker/price]
    F[fetcher<br/>one-shot job]
    M[migrate<br/>one-shot job]
    P[(Postgres<br/>prices table)]
    A[api<br/>Echo HTTP :8080]
    U[Browser / curl]

    F -- GET price per symbol --> B
    F -- INSERT --> P
    M -- schema up --> P
    A -- SELECT latest --> P
    U -- "/, /prices" --> A
```

- **Write path:** `fetcher` → Binance → Postgres
- **Read path:** browser → `api` → Postgres
- `fetcher` and `api` never talk to each other. Postgres is the only link between them.

## Components

| Component | What it does | Lifetime |
|---|---|---|
| `postgres` | Stores every fetched price (history) | Long-running |
| `migrate` | Applies SQL in `app/migrations/` with golang-migrate | Runs once, exits (initContainer of `api` on k8s) |
| `fetcher` | Fetches each symbol from Binance, inserts one row per symbol | Runs once, exits (CronJob every minute on k8s) |
| `api` | Serves HTML board, JSON, health checks | Long-running |

One Docker image (`price-board`) holds both binaries: `/app/api` (default) and `/app/fetcher`. Migrations ship as a second image (`price-board-migrate`, Dockerfile stage `migrate`). CI pushes both to GHCR tagged with the git SHA.

## Flow

### Startup order (compose)

1. `postgres` starts and becomes healthy (`pg_isready`)
2. `migrate` runs and exits successfully
3. `api` and `fetcher` start

### Fetcher run

1. Read `SYMBOLS` (default `BTCUSDT,ETHUSDT`)
2. For each symbol: call Binance, retrying 3 times (1s, 2s backoff)
3. Insert `(symbol, price)`; `fetched_at` = DB `now()`
4. Whole run is capped at 45s
5. Exit `1` if any symbol failed (Kubernetes marks the Job failed), otherwise `0`

### API request

- Reads the newest row per symbol (`DISTINCT ON (symbol) ... ORDER BY fetched_at DESC`)
- `/` renders it as an HTML table that auto-refreshes every 60s

## API

| Path | Returns | Purpose |
|---|---|---|
| `GET /` | HTML table | Live board |
| `GET /prices` | JSON `[{symbol, price, fetched_at}]` | Latest price per symbol |
| `GET /healthz` | `200 ok` | Liveness: process up; never touches DB |
| `GET /readyz` | `200` / `503` | Readiness: DB reachable |

## Data model

| Column | Type | Note |
|---|---|---|
| `id` | `BIGSERIAL` | PK |
| `symbol` | `TEXT` | e.g. `BTCUSDT` |
| `price` | `NUMERIC` | Exact decimal, no float rounding |
| `fetched_at` | `TIMESTAMPTZ` | Default `now()` |

- Index `(symbol, fetched_at DESC)` serves the "latest per symbol" query
- Append-only: each fetch adds rows; nothing is updated

## Configuration

| Var | Used by | Default | Required |
|---|---|---|---|
| `POSTGRES_USER` / `_PASSWORD` / `_DB` | compose | none | Yes |
| `DATABASE_URL` | api, fetcher | none, fails at startup | Yes (compose builds it) |
| `SYMBOLS` | fetcher | `BTCUSDT,ETHUSDT` | No |
| `BINANCE_PRICE_URL` | fetcher | Binance ticker URL | No |
| `PORT` | api | `8080` | No |

See [.env.example](.env.example) for who reads which file.

## Run locally

```bash
cp .env.example .env                 # set a real password
docker compose up -d --build         # postgres → migrate → api
docker compose run --rm fetcher      # fetch once
open http://localhost:8080           # or: curl localhost:8080/prices
```

- Tests: `cd app && go test ./...`
- Stop: `docker compose down` (add `-v` to wipe DB data)

## Local cluster (Terraform)

| Root | Creates |
|---|---|
| `terraform/envs/local/cluster` | kind cluster, port `127.0.0.1:80` → node `30080` |
| `terraform/envs/local/platform` | namespace + DB Secret, Traefik (NodePort `30080`), Postgres StatefulSet + PVC, Argo CD (`argocd.localhost`) + Application `price-board-dev` |

```bash
cp terraform/envs/local/platform/terraform.tfvars.example terraform/envs/local/platform/terraform.tfvars  # set a real password
cd terraform/envs/local/cluster  && terraform init && terraform apply
cd ../platform                   && terraform init && terraform apply
curl -i localhost                # 404 from Traefik = reachable (the app only answers on price-board.localhost)
```

- `platform` reads `cluster`'s state, so apply `cluster` first; destroy in reverse
- Destroying the cluster wipes Postgres data
- Full checklist: [smoke-test.md](smoke-test.md)

## App on the cluster (Kustomize)

| Object | Role |
|---|---|
| Deployment `price-board-api` | api; `migrate` initContainer applies SQL first |
| Service `price-board-api` | ClusterIP `:80` → pod port `http` (8080) |
| Ingress `price-board` | `price-board.localhost` → Service (Traefik) |
| CronJob `price-board-fetcher` | fetcher every minute; `Forbid`, 50s deadline |
| ConfigMap `price-board-config` | `PORT`, `SYMBOLS`, `BINANCE_PRICE_URL` |

```bash
curl http://price-board.localhost/prices
```

- Argo CD applies `k8s/overlays/dev` from `main` (auto-sync, prune, self-heal); without Argo: `kubectl apply -k k8s/overlays/dev`
- Images: `ghcr.io/mteeratat/price-board` + `price-board-migrate` (public), tag = git SHA, pushed by CI; the dev overlay pins the tag
- `prod` overlay = 3 replicas; preview only in kind (`kubectl kustomize k8s/overlays/prod`)

## Delivery (CI/CD)

| # | Step | Who |
|---|---|---|
| 1 | PR → 7 required checks (Go test + lint, Terraform fmt/validate/tflint, gitleaks) | GitHub Actions |
| 2 | Merge to `main` with an `app/` change → build amd64 + arm64 images, push to GHCR (tag = git SHA) | `app-build-push` |
| 3 | PR updating the tag in `k8s/overlays/dev`, auto-merged when checks pass | `app-bump-dev` (GitHub App) |
| 4 | Sync `k8s/overlays/dev` to the cluster | Argo CD |

- Rollback: revert the tag bump PR
- Needs in GitHub settings: App installed on the repo, variable `BUMP_APP_CLIENT_ID`, secret `BUMP_APP_PRIVATE_KEY`, auto-merge allowed

## Design choices

| Choice | Why |
|---|---|
| Fetcher is one-shot, not a loop | Scheduling belongs to the platform (CronJob), not the app |
| No default for `DATABASE_URL` | Missing secret fails loudly at boot |
| DB ping at startup | Bad URL fails at boot, not on first request |
| Liveness ≠ readiness | DB outage removes pod from traffic without restart loops |
| SIGTERM handling | Clean shutdown when Kubernetes stops a pod |
| Distroless, non-root image | No shell, no compiler: smaller attack surface |
| Ports bound to `127.0.0.1` | Not exposed to the local network |
| Pre-commit: gitleaks, gofmt, terraform fmt | Catch secrets and format issues before commit |
| Migrations as initContainer | App never starts on an old schema; DB lock makes replicas safe |
| Separate migrate image (`--target migrate`) | Pods can't mount host folders; same tool as Compose |
| `runAsUser: 65532` in pods | Image user is a name; `runAsNonRoot` needs a number to verify |
| No CPU limit | Avoids throttling; CPU request guarantees the share |
| Actions pinned to commit SHA, minimal `permissions:` | A moved tag or stolen token can't do much |
| Image tag = git SHA | Know exactly what runs; rollback = older SHA |
| Argo CD pulls from Git (GitOps) | CI never needs cluster credentials; cluster can't drift from Git |
| Tag bump by a GitHub App, not `GITHUB_TOKEN` | Its PRs start the required checks; token lasts 1 hour |
| Argo CD + its Application via Terraform (`argocd-apps` chart) | One `terraform apply` from an empty cluster; no manual bootstrap |

## Repo layout

```
app/
  cmd/api/          HTTP server + index.html template
  cmd/fetcher/      one-shot price fetcher
  internal/binance/ Binance HTTP client
  internal/store/   Postgres access (pgx pool)
  internal/retry/   retry with exponential backoff
  internal/env/     env var helper
  migrations/       SQL schema (golang-migrate)
k8s/
  base/             Deployment, Service, Ingress, CronJob, ConfigMap
  overlays/dev/     1 replica, GHCR images (SHA tag)
  overlays/prod/    3 replicas
terraform/
  envs/local/cluster/   kind cluster (own state)
  envs/local/platform/  everything inside the cluster (reads cluster state)
  modules/              cluster, app-secrets, postgres
.github/workflows/  app-ci (test, lint, image push, tag bump), terraform-ci, secrets-scan
docker-compose.yml  local stack
smoke-test.md       revive checklist (Compose + cluster)
```

## Stack

- **App:** Go (Echo, pgx), Postgres 18
- **Infra:** kind, Terraform, Kustomize
- **Delivery:** GitHub Actions, Argo CD
- **Ops:** Prometheus, Grafana, Sealed Secrets

## License

[MIT](LICENSE)
