# observ-viz dev tasks.
# Local steps use the Python _jsonnet binding; full render/vendor/lint use the
# monitor-tools docker image (jb, jsonnet, jrsonnet, grizzly, dashboard-linter).

# auto-load .env (gitignored) so deploy/load recipes pick up GRAFANA_URL / GRAFANA_TOKEN.
# missing .env is a no-op (CI etc.), so this is safe everywhere.
set dotenv-load := true

IMAGE := "ghcr.io/cznewt/monitor-tools:latest"

# list targets
default:
    @just --list

# ── compile / test ──────────────────────────────────────────────────────────

# compile examples locally + structural checks (no docker)
compile:
    python3 tests/compile.py

# regenerate gen/ from the declarative manifest (generator/observ_viz_gen)
gen:
    cd generator && python3 -m observ_viz_gen all

# verify gen/ matches the manifest without writing (CI guard)
gen-check:
    cd generator && python3 -m observ_viz_gen all --check

# render every pack end-to-end (no docker)
packs:
    python3 tests/packs.py

# build every common chart preset + variation board (no docker)
panels:
    python3 tests/panels.py

# validate every rendered board against the foundation-sdk v2beta1 JSON schema
schema:
    python3 tests/test_schema.py

# every $variable a board's queries read must be declared on that board
vars:
    python3 tests/test_vars.py

# the Sentry builders, variables and board against the plugin's query model
sentry:
    python3 tests/test_sentry.py

# the system overview's map: nodes, arrows, links, status without health, the Kubernetes preset
overview-map:
    python3 tests/test_overview_map.py

# storage.ceph: its alerts are Ceph's ceph-mixin's, unchanged, and Ceph's own promtool tests on them
# (needs promtool on PATH, or PROMTOOL; skipped without it)
ceph-alerts:
    python3 tests/test_ceph_alerts.py

# system.cloudstack: its alerts' annotations, and its promtool tests on them
# (needs promtool on PATH, or PROMTOOL; skipped without it)
cloudstack-alerts:
    python3 tests/test_cloudstack_alerts.py

# the host, database and collector packs' alerts and their promtool tests, and the
# alloyEmbedded switches (needs promtool on PATH, or PROMTOOL; skipped without it)
lib-alerts:
    python3 tests/test_lib_alerts.py

# regenerate docs/panels.md from the chart definitions
docs-panels:
    python3 scripts/gen-panel-docs.py

# regenerate docs/exporters/ (exporter/collector metric inventories + signal map)
docs-collectors:
    python3 scripts/gen-collector-docs.py

# screenshot every tab of the observ-viz boards on a live Grafana (Playwright in
# docker) into OUT: SHOTS_GRAFANA_TOKEN (+ SHOTS_GRAFANA_URL, default monlab);
# ARGS e.g. `--jobs 3` (parallel browsers) or `--uids a,b` (only those boards)
docs-shots OUT='build/shots' *ARGS:
    mkdir -p {{OUT}}
    docker run --rm --user $(id -u):$(id -g) -e HOME=/tmp \
      -e SHOTS_GRAFANA_URL -e SHOTS_GRAFANA_TOKEN \
      -v "$PWD":/repo:ro -v "$(realpath {{OUT}})":/out \
      mcr.microsoft.com/playwright/python:v1.47.0-jammy \
      bash -c 'pip install -q --user playwright==1.47.0 pillow && python3 /repo/scripts/shots.py /out {{ARGS}}'

# publish OUT as the orphan docs-shots branch (only the latest shots, no
# history), then rebuild the docs site
docs-shots-publish OUT='build/shots':
    #!/usr/bin/env bash
    set -euo pipefail
    remote=$(git remote get-url origin)
    name=$(git config user.name); email=$(git config user.email)
    tmp=$(mktemp -d)
    cp -r {{OUT}}/. "$tmp"
    cd "$tmp" && git init -q -b docs-shots && git add -A
    git -c user.name="$name" -c user.email="$email" commit -q -m "dashboard screenshots $(date -u +%F)"
    git push -q -f "$remote" docs-shots
    cd - >/dev/null && rm -rf "$tmp"
    gh workflow run docs.yml --ref main

# unpack the published shots into docs/shots and build the board pages (local preview)
docs-shots-fetch:
    #!/usr/bin/env bash
    set -euo pipefail
    rm -rf docs/shots && mkdir -p docs/shots
    git fetch -q --depth 1 origin docs-shots && git archive FETCH_HEAD | tar -x -C docs/shots
    python3 scripts/gen-board-pages.py

# regenerate docs/boards.json (every library and mixin board: folder, signals,
# alerts, rules) after changing a library - a few minutes, commit the result
docs-boards:
    python3 scripts/gen-lib-doc.py

# full local test suite
test: compile packs panels schema vars sentry overview-map ceph-alerts cloudstack-alerts lib-alerts gen-check

# format all jsonnet (docker)
fmt:
    docker run --rm -v "$PWD":/work -w /work {{IMAGE}} \
        bash -c "find . -name '*.libsonnet' -o -name '*.jsonnet' | grep -v vendor | xargs jsonnetfmt -i"

# vendor jsonnet deps (docker: jb install)
vendor:
    docker run --rm -v "$PWD":/work -w /work {{IMAGE}} jb install

# ── local Grafana stack ─────────────────────────────────────────────────────

# start Grafana + Prometheus + Loki + node-exporter
up:
    docker compose up -d
    @echo "Grafana: http://localhost:3000 (admin/admin) — run 'just load-all'"

# stop the stack
down:
    docker compose down

# restart the stack
restart: down up

# ── apps stack (Alloy -> Mimir/Loki + sample Go/Python/JVM/.NET apps) ─────────

# build + start the apps stack (sample apps light up the runtime dashboards)
up-apps:
    docker compose -f docker-compose.apps.yml up -d --build
    @echo "Grafana: http://localhost:3000 (admin/admin, default DS = Mimir) — run 'just load-all'"

# stop the apps stack
down-apps:
    docker compose -f docker-compose.apps.yml down

# ── observ-viz image (render manifests anywhere) ─────────────────────────────

IMAGE_NAME := "ghcr.io/cznewt/observ-lib"

# build the observ-viz renderer image
image:
    docker build -f docker/Dockerfile -t {{IMAGE_NAME}}:latest .

# build + publish the observ-viz image
image-publish: image
    docker push {{IMAGE_NAME}}:latest

# render a manifest through the image (observ-viz on the jpath), e.g.
#   just render-image operations/home-assistant-observ-lib/render.jsonnet
render-image *ARGS:
    docker run --rm -v "$PWD":/work {{IMAGE_NAME}}:latest render {{ARGS}}

# ── sample-app images ────────────────────────────────────────────────────────

# build the sample-app images
apps-build:
    docker compose -f docker-compose.apps.yml build app-go app-python app-jvm app-dotnet

# build + publish the sample-app images to the registry
apps-publish: apps-build
    docker compose -f docker-compose.apps.yml push app-go app-python app-jvm app-dotnet

# ── load dashboards (v2 app-platform API) ───────────────────────────────────

# load example dashboards
load:
    python3 scripts/load.py

# load the reference boards (3 folders: Panel/Language/Deployment)
load-ref:
    python3 scripts/load.py libs/reference-lib/render.jsonnet

# load the scenario boards (all deployment-profile folders)
load-scenarios:
    python3 scripts/load.py scenarios/render.jsonnet

# deploy a deployment profile (render + apply its boards), e.g. `just deploy linux-server`
deploy *ARGS:
    python3 scripts/deploy.py {{ARGS}}

# render an observ-lib to 3 dirs (dashboards/ + alerts/ + rules/ by group)
#   just render-lib iot.homeAssistant
render-lib *ARGS:
    python3 scripts/render-lib.py {{ARGS}}

# render + structural/promtool validate an observ-lib
validate-lib LIB *ARGS:
    python3 scripts/render-lib.py {{LIB}} --validate {{ARGS}}

# render + validate + deploy an observ-lib (dashboards -> Grafana, rules -> Mimir ruler)
deploy-lib LIB *ARGS:
    python3 scripts/render-lib.py {{LIB}} --validate --deploy {{ARGS}}

# load everything
load-all: load load-ref load-scenarios

# play DOOM (iframe variant — no plugin needed)
doom:
    python3 scripts/load.py examples/doom-iframe.jsonnet

# list folders + dashboards in the local Grafana
status:
    @curl -s -u admin:admin http://localhost:3000/api/folders | python3 -c "import sys,json;[print('folder:',f['title']) for f in json.load(sys.stdin)]"
    @curl -s -u admin:admin 'http://localhost:3000/api/search?type=dash-db' | python3 -c "import sys,json;print(len(json.load(sys.stdin)),'dashboards')"

# ── backstage catalog ───────────────────────────────────────────────────────

# generate the Backstage catalog (Domain/Systems/Components)
catalog:
    python3 scripts/gen-catalog.py

# ── docs ────────────────────────────────────────────────────────────────────

# build the docs site (the library pages, board tree, home overview + navigation
# come from docs/boards.json and docs/shots: `just docs-shots-fetch` first for
# the screenshots)
docs: docs-panels docs-collectors
    python3 scripts/gen-board-pages.py
    python3 -m mkdocs build -f mkdocs.gen.yml

# serve the docs site at http://localhost:8000
docs-serve:
    python3 scripts/gen-board-pages.py
    python3 -m mkdocs serve -f mkdocs.gen.yml -a 0.0.0.0:8000

# ── housekeeping ────────────────────────────────────────────────────────────

# stop stack + remove build artifacts
clean: down
    rm -rf site build
