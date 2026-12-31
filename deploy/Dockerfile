# syntax=docker/dockerfile:1

FROM golang:1.26-alpine AS builder
WORKDIR /src/core

COPY core/go.mod core/go.sum ./
RUN go mod download

COPY core/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/flux-server ./cmd/flux-server && \
    CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/flux-keygen ./cmd/flux-keygen

FROM alpine:3.21
RUN apk add --no-cache iptables iproute2 ca-certificates curl

COPY --from=builder /out/flux-server /usr/local/bin/flux-server
COPY --from=builder /out/flux-keygen /usr/local/bin/flux-keygen

WORKDIR /etc/fluxvpn
ENTRYPOINT ["/usr/local/bin/flux-server"]
CMD ["-config", "/etc/fluxvpn/server-config.json"]
