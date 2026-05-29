# Node-RED Docker Deployment

This repository builds a thin custom Node-RED image with authentication,
persistent `/data`, Docker Compose, Kubernetes manifests, and a GHCR publishing
workflow.

## Current Baseline

- Node-RED image: `nodered/node-red:4.1.10-22`
- Runtime: Node.js 22 variant of the official Node-RED image
- No extra palette packages are bundled. Install nodes later from Node-RED's
  Palette Manager; they will be written under persistent `/data`.
- Projects are enabled by default. The current official base image includes the
  required `git` and `ssh-keygen` tools, and the entrypoint verifies them.
- GitHub Actions build multi-arch images for `linux/amd64`, `linux/arm64`, and
  `linux/arm/v7`, then publishes SBOM/provenance metadata and signs the image.

## Docker Compose

Prerequisites:

- Docker with Compose v2.30.0 or newer. The Compose file uses `env_file`
  `format: raw` so bcrypt hashes and passwords with `$` characters are passed
  without interpolation.

Start locally:

```bash
cp env.example .env
openssl rand -hex 32
docker compose up --build -d
```

Edit `.env` before starting. `NODE_RED_ADMIN_PASSWORD` can be plaintext; the
entrypoint hashes it at startup. For pre-hashed credentials, set
`NODE_RED_ADMIN_HASHED_PASSWORD` instead.

Node-RED will be available at `http://localhost:1880`.

## Environment

| Variable | Required | Notes |
| --- | --- | --- |
| `NODE_RED_CREDENTIAL_SECRET` | yes | Stable secret for encrypted credentials. Changing it breaks existing encrypted credentials. |
| `NODE_RED_ADMIN_USERNAME` | no | Defaults to `admin`. |
| `NODE_RED_ADMIN_PASSWORD` | one admin password value | Plaintext password, hashed at startup. |
| `NODE_RED_ADMIN_HASHED_PASSWORD` | one admin password value | Bcrypt hash. Takes precedence over plaintext. |
| `NODE_RED_BCRYPT_ROUNDS` | no | Defaults to `10`; valid range is `8` to `14`. |
| `NODE_RED_HTTP_USERNAME` | no | Enables HTTP In node basic auth when paired with a password. |
| `NODE_RED_HTTP_PASSWORD` | no | Plaintext HTTP In node password. |
| `NODE_RED_HTTP_HASHED_PASSWORD` | no | Bcrypt hash for HTTP In node auth. |
| `NODE_RED_ENABLE_PROJECTS` | no | Projects are enabled by default. Set to `false` to disable. |
| `TZ` | no | Defaults to `Asia/Dubai` in Compose/Kubernetes examples. |

For Docker/Kubernetes secrets, the entrypoint also supports `_FILE` variants for
secret values, such as `NODE_RED_ADMIN_HASHED_PASSWORD_FILE`.

## Kubernetes

The manifest follows the c1 cluster conventions: namespace `node-red`,
`ceph-block` persistence, Gateway API `HTTPRoute`, and URL
`https://nodered.cluster.nxu.ae/`.

Create the namespace and secret with bcrypt hashes for the `*-password` keys,
then apply the manifest:

```bash
kubectl create namespace node-red --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace node-red \
  pod-security.kubernetes.io/enforce=baseline \
  pod-security.kubernetes.io/warn=baseline \
  pod-security.kubernetes.io/audit=baseline \
  --overwrite

kubectl create secret generic nodered-secret -n node-red \
  --from-literal=credentials=your_random_credential_secret \
  --from-literal=admin-username=admin \
  --from-literal=admin-password='your_admin_bcrypt_hash' \
  --from-literal=http-username=http \
  --from-literal=http-password='your_http_bcrypt_hash' \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f manifest-nodered.yml
```

The HTTP node auth keys are optional; omit `http-username` and `http-password`
if you do not want `httpNodeAuth`. Review the hostname, storage class, and
Gateway name before applying in a different cluster.

## Updating

Build the image locally:

```bash
docker build -t node-red-custom .
```

Dependabot is configured for the Docker base image and GitHub Actions.

## Official References

- Node-RED Docker guide: https://nodered.org/docs/getting-started/docker
- Node-RED security settings: https://nodered.org/docs/user-guide/runtime/securing-node-red
- Node-RED runtime configuration: https://nodered.org/docs/user-guide/runtime/configuration
- Node-RED projects: https://nodered.org/docs/user-guide/projects/
- Node-RED Flow Library: https://flows.nodered.org/
- Docker Compose environment files: https://docs.docker.com/reference/compose-file/services/#env_file
- Docker GitHub Actions: https://docs.docker.com/build/ci/github-actions/
- GitHub artifact attestations: https://docs.github.com/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations
