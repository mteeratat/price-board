# Stage 1: build
FROM --platform=$BUILDPLATFORM golang:1.26 AS build
ARG TARGETOS TARGETARCH
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/api ./cmd/api
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -o /out/fetcher ./cmd/fetcher

# Stage 2: migrate image (build with --target migrate)
FROM migrate/migrate:v4.19.0 AS migrate
COPY migrations /migrations

# Stage 3: run (no shell, no compiler, non-root)
FROM gcr.io/distroless/static-debian13:nonroot
COPY --from=build /out/ /app/
USER nonroot:nonroot
ENTRYPOINT ["/app/api"]
