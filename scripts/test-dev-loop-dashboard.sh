#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DASH="$ROOT/skills/dev-loop/scripts/dev-loop-dashboard.js"

fail() { printf 'test-dev-loop-dashboard: %s\n' "$1" >&2; exit 1; }

[[ -f "$DASH" ]] || fail "missing dashboard script"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/dev-loop-dashboard.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FIX_REPO="$TMP/repo"
FIX_HOME="$TMP/home"
MISS_REPO="$TMP/missing-repo"
MISS_HOME="$TMP/missing-home"
BASE="$FIX_REPO/.claude/dev-loop"
STATUS_JSON="$BASE/status/2026-01-01T00-00-00-status.json"
LINT_JSON="$BASE/lint/2026-01-01T00-00-01-config-lint.json"
MIGRATE_JSON="$BASE/migrate/2026-01-01T00-00-02-migrate.json"
DOCTOR_JSON="$FIX_HOME/.claude/dev-loop/last-doctor.json"
mkdir -p "$BASE/status" "$BASE/lint" "$BASE/migrate" "$FIX_HOME/.claude/dev-loop" "$MISS_REPO" "$MISS_HOME"

# Content hash over repo + HOME; --no-write runs must leave both byte-identical.
snapshot() {
  node -e '
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const rows = [];
function walk(p) {
  const st = fs.lstatSync(p);
  if (st.isDirectory()) {
    rows.push("d " + p);
    for (const name of fs.readdirSync(p).sort()) walk(path.join(p, name));
  } else if (st.isSymbolicLink()) rows.push("l " + p + " -> " + fs.readlinkSync(p));
  else rows.push("f " + p + " " + crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex"));
}
for (const root of process.argv.slice(1)) walk(root);
process.stdout.write(crypto.createHash("sha256").update(rows.join("\n")).digest("hex"));
' "$@"
}

# HOME fixture isolates doctor HUD from the developer machine.
run_dash() {
  HOME="$2" node "$DASH" --repo "$1" --format json --no-write 2>/dev/null
}

write_healthy_artifacts() {
  cat > "$STATUS_JSON" <<'EOF'
{ "schema_version": "dev-loop-status.v1", "generated_at": "2026-01-01T00:00:00.000Z", "project": { "slug": "fixture-project" }, "overall": { "state": "healthy", "next_action": "next-ok", "reason": "all-clear" } }
EOF
  cat > "$LINT_JSON" <<'EOF'
{ "schema_version": "dev-loop-config-lint.v1", "generated_at": "2026-01-01T00:00:01.000Z", "project": { "slug": "fixture-project" }, "overall": { "state": "healthy", "errors": 0, "warnings": 1 } }
EOF
  cat > "$MIGRATE_JSON" <<'EOF'
{ "schema_version": "dev-loop-config-migrate.v1", "generated_at": "2026-01-01T00:00:02.000Z", "overall": { "state": "healthy", "reason": "config current" }, "migration": { "state": "up-to-date" } }
EOF
  cat > "$DOCTOR_JSON" <<'EOF'
{ "dep_status": "healthy", "compact_count": 3, "cycle_ts": "2026-01-01T00:00:03.000Z" }
EOF
}

write_blocked_artifacts() {
  cat > "$STATUS_JSON" <<'EOF'
{ "schema_version": "dev-loop-status.v1", "generated_at": "2026-01-01T00:00:00.000Z", "project": { "slug": "fixture-project" }, "overall": { "state": "blocked", "next_action": "fix-config", "reason": "config invalid" } }
EOF
  cat > "$DOCTOR_JSON" <<'EOF'
{ "dep_status": "broken", "compact_count": 0, "cycle_ts": "2026-01-01T00:00:04.000Z" }
EOF
}

write_healthy_artifacts
BEFORE="$(snapshot "$FIX_REPO" "$FIX_HOME")"
set +e
OUT="$(run_dash "$FIX_REPO" "$FIX_HOME")"
RC=$?
set -e
[[ "$RC" -eq 0 ]] || fail "healthy dashboard exit $RC, expected 0"
echo "$OUT" | node -e '
const j = JSON.parse(require("fs").readFileSync(0, "utf8"));
if (j.schema_version !== "dev-loop-dashboard.v1") throw new Error("schema");
if (j.read_only !== true || j.writes_executed !== false) throw new Error("read_only contract");
if (j.project.slug !== "fixture-project") throw new Error("project slug: " + j.project.slug);
if (j.overall.state !== "healthy") throw new Error("overall: " + j.overall.state);
if (j.overall.slices !== 4 || j.slices.length !== 4) throw new Error("exactly 4 slices");
const ids = j.slices.map((s) => s.id).join(",");
if (ids !== "status,config_lint,config_migrate,doctor_hud") throw new Error("slice ids: " + ids);
const byId = Object.fromEntries(j.slices.map((s) => [s.id, s]));
if (byId.status.state !== "healthy" || byId.status.summary !== "next-ok \u2014 all-clear") throw new Error("status summary: " + byId.status.summary);
if (byId.config_lint.state !== "healthy" || byId.config_lint.summary !== "errors 0 warnings 1") throw new Error("lint summary: " + byId.config_lint.summary);
if (byId.config_migrate.state !== "healthy" || byId.config_migrate.summary !== "up-to-date") throw new Error("migrate summary: " + byId.config_migrate.summary);
if (byId.doctor_hud.state !== "healthy" || byId.doctor_hud.summary !== "dep healthy compact 3") throw new Error("doctor summary: " + byId.doctor_hud.summary);
if (byId.doctor_hud.generated_at !== "2026-01-01T00:00:03.000Z") throw new Error("doctor cycle_ts");
for (const s of j.slices) if (!s.path) throw new Error("missing artifact path for " + s.id);
process.stdout.write("ok-healthy\n");
'
[[ "$(snapshot "$FIX_REPO" "$FIX_HOME")" == "$BEFORE" ]] || fail "healthy --no-write run modified fixture repo or HOME"
[[ ! -e "$BASE/dashboard" ]] || fail "healthy --no-write run created dashboard dir"

write_blocked_artifacts
BEFORE="$(snapshot "$FIX_REPO" "$FIX_HOME")"
set +e
OUT="$(run_dash "$FIX_REPO" "$FIX_HOME")"
RC=$?
set -e
[[ "$RC" -eq 1 ]] || fail "blocked dashboard exit $RC, expected 1"
echo "$OUT" | node -e '
const j = JSON.parse(require("fs").readFileSync(0, "utf8"));
if (j.overall.state !== "blocked") throw new Error("overall: " + j.overall.state);
if (j.slices.length !== 4) throw new Error("exactly 4 slices");
const byId = Object.fromEntries(j.slices.map((s) => [s.id, s]));
if (byId.status.state !== "blocked" || byId.status.summary !== "fix-config \u2014 config invalid") throw new Error("status slice: " + JSON.stringify(byId.status));
if (byId.doctor_hud.state !== "blocked" || byId.doctor_hud.summary !== "dep broken compact 0") throw new Error("doctor slice: " + JSON.stringify(byId.doctor_hud));
if (byId.config_lint.state !== "healthy" || byId.config_migrate.state !== "healthy") throw new Error("unexpected healthy fixture drift");
process.stdout.write("ok-blocked\n");
'
[[ "$(snapshot "$FIX_REPO" "$FIX_HOME")" == "$BEFORE" ]] || fail "blocked --no-write run modified fixture repo or HOME"

BEFORE="$(snapshot "$MISS_REPO" "$MISS_HOME")"
set +e
OUT="$(run_dash "$MISS_REPO" "$MISS_HOME")"
RC=$?
set -e
[[ "$RC" -eq 0 ]] || fail "missing-artifact dashboard exit $RC, expected 0"
echo "$OUT" | node -e '
const j = JSON.parse(require("fs").readFileSync(0, "utf8"));
if (j.overall.state !== "unknown") throw new Error("overall: " + j.overall.state);
if (j.overall.slices !== 4 || j.slices.length !== 4) throw new Error("exactly 4 slices");
const expected = {
  status: "no status artifact \u2014 run /dev-loop status",
  config_lint: "no lint artifact \u2014 run /dev-loop config-lint",
  config_migrate: "no migrate artifact \u2014 run config-migrate.js",
  doctor_hud: "no last-doctor.json \u2014 run a dev-loop REFRESH cycle",
};
for (const s of j.slices) {
  if (s.state !== "unknown") throw new Error(s.id + " state: " + s.state);
  if (s.summary !== expected[s.id]) throw new Error(s.id + " summary: " + s.summary);
  if (s.path !== null) throw new Error(s.id + " path: " + s.path);
}
process.stdout.write("ok-missing\n");
'
[[ "$(snapshot "$MISS_REPO" "$MISS_HOME")" == "$BEFORE" ]] || fail "missing-artifact --no-write run created files"
[[ ! -e "$MISS_REPO/.claude" ]] || fail "missing-artifact run created .claude"

printf 'test-dev-loop-dashboard: all checks passed\n'
