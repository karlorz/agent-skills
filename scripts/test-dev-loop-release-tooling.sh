#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
  printf 'test-dev-loop-release-tooling: %s\n' "$1" >&2
  exit 1
}

# This test verifies the awk-written versions by reading them back with jq (an
# independent implementation, so a shared bug can't hide). bump-version.sh
# itself stays jq-free; the dependency is the test's alone, so fail clearly if
# jq is absent rather than letting a downstream jq invocation error out.
command -v jq >/dev/null 2>&1 || fail "jq is required to run this test; install it (e.g. 'brew install jq')"

read_json_version() {
  jq -r '.version' "$1"
}

read_market_version() {
  local marketplace="$1" name="$2"
  jq -r --arg name "$name" '.plugins[] | select(.name == $name) | .version' "$marketplace"
}

assert_eq() {
  local label="$1" actual="$2" expected="$3"
  if [ "$actual" != "$expected" ]; then
    fail "$label: expected '$expected', got '$actual'"
  fi
}

assert_contains() {
  local label="$1" haystack="$2" needle="$3"
  if ! grep -Fq -- "$needle" <<<"$haystack"; then
    fail "$label: missing '$needle'"
  fi
}

assert_not_contains() {
  local label="$1" haystack="$2" needle="$3"
  if grep -Fq -- "$needle" <<<"$haystack"; then
    fail "$label: unexpected '$needle'"
  fi
}

active_plugin_roots() {
  local source
  jq -r '.plugins[] | select(.source | startswith("./skills/")) | .source' "$ROOT/.claude-plugin/marketplace.json" |
    while IFS= read -r source; do
      printf '%s/%s\n' "$ROOT" "${source#./}"
    done | sort
}

read_frontmatter_name() {
  awk '
    /^name:[[:space:]]*/ {
      sub(/^name:[[:space:]]*/, "", $0)
      gsub(/^["'\''[:space:]]+|["'\''[:space:]]+$/, "", $0)
      print
      exit
    }
  ' "$1"
}

read_frontmatter_field() {
  local file="$1" field="$2"
  python3 - "$file" "$field" <<'PY'
import sys

try:
    import yaml
except Exception as exc:
    raise SystemExit(f"{sys.argv[1]}: could not import yaml parser: {exc}")

path, field = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().splitlines()

if not lines or lines[0].strip() != "---":
    raise SystemExit(f"{path}: missing YAML frontmatter")

end_idx = next((idx for idx, line in enumerate(lines[1:], start=1) if line.strip() == "---"), None)
if end_idx is None:
    raise SystemExit(f"{path}: missing YAML frontmatter terminator")

data = yaml.safe_load("\n".join(lines[1:end_idx])) or {}
value = data.get(field)
if isinstance(value, bool):
    print("true" if value else "false")
elif value is None:
    print("")
else:
    print(str(value))
PY
}

validate_skill_frontmatter() {
  local file="$1"
  python3 - "$file" <<'PY'
import sys

try:
    import yaml
except Exception as exc:
    raise SystemExit(f"{sys.argv[1]}: could not import yaml parser: {exc}")

path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().splitlines()

if not lines or lines[0].strip() != "---":
    raise SystemExit(f"{path}: missing YAML frontmatter")

end_idx = next((idx for idx, line in enumerate(lines[1:], start=1) if line.strip() == "---"), None)
if end_idx is None:
    raise SystemExit(f"{path}: missing YAML frontmatter terminator")

frontmatter = "\n".join(lines[1:end_idx])

try:
    data = yaml.safe_load(frontmatter) or {}
except Exception as exc:
    raise SystemExit(f"{path}: invalid YAML: {exc}")

allowed = {
    "allowed-tools",
    "argument-hint",
    "compatibility",
    "description",
    "disable-model-invocation",
    "license",
    "metadata",
    "name",
    "user-invocable",
}
unexpected = sorted(set(data) - allowed)
if unexpected:
    raise SystemExit(f"{path}: unsupported frontmatter fields: {', '.join(unexpected)}")

description = str(data.get("description", ""))
if len(description) > 1024:
    raise SystemExit(f"{path}: invalid description: exceeds maximum length of 1024 characters")
PY
}

write_skill_fixture() {
  local repo="$1" skill="$2" version="$3" with_codex="$4"
  mkdir -p "$repo/skills/$skill/.claude-plugin"
  cat > "$repo/skills/$skill/SKILL.md" <<EOF
---
name: $skill
description: fixture
---
EOF
  cat > "$repo/skills/$skill/.claude-plugin/plugin.json" <<EOF
{
  "name": "$skill",
  "version": "$version"
}
EOF
  if [ "$with_codex" = "yes" ]; then
    mkdir -p "$repo/skills/$skill/.codex-plugin"
    cat > "$repo/skills/$skill/.codex-plugin/plugin.json" <<EOF
{
  "name": "$skill",
  "version": "$version"
}
EOF
  fi
}

run_bump_version_checks() {
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN

  mkdir -p "$tmp/scripts" "$tmp/.claude-plugin"
  cp "$ROOT/scripts/bump-version.sh" "$tmp/scripts/bump-version.sh"
  chmod +x "$tmp/scripts/bump-version.sh"

  write_skill_fixture "$tmp" "demo-codex" "1.2.3" "yes"
  mkdir -p "$tmp/skills/demo-codex/.cursor-plugin"
  cat > "$tmp/skills/demo-codex/.cursor-plugin/plugin.json" <<'EOF'
{
  "name": "demo-codex",
  "version": "1.2.3"
}
EOF
  write_skill_fixture "$tmp" "demo-basic" "0.4.0" "no"

  cat > "$tmp/.claude-plugin/marketplace.json" <<'EOF'
{
  "plugins": [
    {
      "name": "demo-codex",
      "version": "1.2.3"
    },
    {
      "name": "demo-basic",
      "version": "0.4.0"
    }
  ]
}
EOF

  local dry_run
  dry_run="$(cd "$tmp" && ./scripts/bump-version.sh demo-codex --set 1.2.4 --dry-run)"
  assert_contains "dry-run file list" "$dry_run" "skills/demo-codex/.codex-plugin/plugin.json"
  assert_contains "dry-run Cursor file list" "$dry_run" "skills/demo-codex/.cursor-plugin/plugin.json"

  local codex_bump basic_bump
  codex_bump="$(cd "$tmp" && ./scripts/bump-version.sh demo-codex --set 1.2.4)"
  assert_contains "demo-codex updated file count" "$codex_bump" "4 files updated"
  assert_eq "demo-codex Claude manifest" "$(read_json_version "$tmp/skills/demo-codex/.claude-plugin/plugin.json")" "1.2.4"
  assert_eq "demo-codex Codex manifest" "$(read_json_version "$tmp/skills/demo-codex/.codex-plugin/plugin.json")" "1.2.4"
  assert_eq "demo-codex Cursor manifest" "$(read_json_version "$tmp/skills/demo-codex/.cursor-plugin/plugin.json")" "1.2.4"
  assert_eq "demo-codex marketplace" "$(read_market_version "$tmp/.claude-plugin/marketplace.json" demo-codex)" "1.2.4"

  basic_bump="$(cd "$tmp" && ./scripts/bump-version.sh demo-basic --set 0.4.1)"
  assert_contains "demo-basic updated file count" "$basic_bump" "2 files updated"
  assert_eq "demo-basic Claude manifest" "$(read_json_version "$tmp/skills/demo-basic/.claude-plugin/plugin.json")" "0.4.1"
  assert_eq "demo-basic marketplace" "$(read_market_version "$tmp/.claude-plugin/marketplace.json" demo-basic)" "0.4.1"
}

run_bump_version_changelog_checks() {
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN

  mkdir -p "$tmp/scripts" "$tmp/.claude-plugin"
  cp "$ROOT/scripts/bump-version.sh" "$tmp/scripts/bump-version.sh"
  chmod +x "$tmp/scripts/bump-version.sh"

  # Skill WITH a CHANGELOG.md (nested layout)
  mkdir -p "$tmp/skills/demo-changelog/skills/demo-changelog"
  mkdir -p "$tmp/skills/demo-changelog/.claude-plugin"
  mkdir -p "$tmp/skills/demo-changelog/.codex-plugin"
  cat > "$tmp/skills/demo-changelog/skills/demo-changelog/SKILL.md" <<'EOF'
---
name: demo-changelog
description: A demo skill.
---
EOF
  cat > "$tmp/skills/demo-changelog/.claude-plugin/plugin.json" <<'EOF'
{
  "name": "demo-changelog",
  "version": "1.0.0"
}
EOF
  cat > "$tmp/skills/demo-changelog/.codex-plugin/plugin.json" <<'EOF'
{
  "name": "demo-changelog",
  "version": "1.0.0"
}
EOF
  cat > "$tmp/skills/demo-changelog/CHANGELOG.md" <<'EOF'
# Changelog

All notable changes to this skill are documented in this file.

## [1.0.0] - 2026-01-01

- Initial release.
EOF

  # Skill WITHOUT a CHANGELOG.md (should be a silent no-op)
  mkdir -p "$tmp/skills/demo-plain/skills/demo-plain"
  mkdir -p "$tmp/skills/demo-plain/.claude-plugin"
  cat > "$tmp/skills/demo-plain/skills/demo-plain/SKILL.md" <<'EOF'
---
name: demo-plain
description: A plain skill with no changelog.
---
EOF
  cat > "$tmp/skills/demo-plain/.claude-plugin/plugin.json" <<'EOF'
{
  "name": "demo-plain",
  "version": "2.0.0"
}
EOF

  cat > "$tmp/.claude-plugin/marketplace.json" <<'EOF'
{
  "plugins": [
    {
      "name": "demo-changelog",
      "version": "1.0.0"
    },
    {
      "name": "demo-plain",
      "version": "2.0.0"
    }
  ]
}
EOF

  # Dry-run: should report the CHANGELOG.md prepend
  local dry_out
  dry_out="$(cd "$tmp" && ./scripts/bump-version.sh demo-changelog --set 1.1.0 --dry-run)"
  assert_contains "changelog dry-run reports CHANGELOG.md" "$dry_out" "CHANGELOG.md"
  assert_contains "changelog dry-run reports entry" "$dry_out" "## [1.1.0]"

  # Real bump: verify the new entry was prepended and old entries preserved
  (cd "$tmp" && ./scripts/bump-version.sh demo-changelog --set 1.1.0 >/dev/null 2>&1)
  local changelog new_line old_line
  changelog="$(cat "$tmp/skills/demo-changelog/CHANGELOG.md")"
  assert_contains "changelog header preserved" "$changelog" "All notable changes to this skill are documented in this file."
  assert_contains "changelog prepended new version" "$changelog" "## [1.1.0] - "
  assert_contains "changelog preserved old version entry" "$changelog" "## [1.0.0] - 2026-01-01"
  assert_contains "changelog preserved old notes" "$changelog" "- Initial release."

  new_line="$(grep -n '^## \[1\.1\.0\]' "$tmp/skills/demo-changelog/CHANGELOG.md" | head -1 | cut -d: -f1)"
  old_line="$(grep -n '^## \[1\.0\.0\]' "$tmp/skills/demo-changelog/CHANGELOG.md" | head -1 | cut -d: -f1)"
  [ -n "$new_line" ] && [ -n "$old_line" ] ||
    fail "changelog version entries not found"
  [ "$new_line" -lt "$old_line" ] ||
    fail "new changelog entry should appear before the old entry (got lines $new_line vs $old_line)"

  # The new entry is empty (just the version header) — maintainer fills notes
  local next_line
  next_line="$(sed -n "$((new_line + 1))p" "$tmp/skills/demo-changelog/CHANGELOG.md")"
  [ -z "$next_line" ] ||
    fail "new changelog entry must be empty (just the version header), got: '$next_line'"

  # No-changelog skill: dry-run must not mention CHANGELOG.md; real run is a no-op
  local plain_dry
  plain_dry="$(cd "$tmp" && ./scripts/bump-version.sh demo-plain --set 2.1.0 --dry-run)"
  assert_not_contains "plain dry-run no CHANGELOG.md" "$plain_dry" "CHANGELOG.md"
  (cd "$tmp" && ./scripts/bump-version.sh demo-plain --set 2.1.0 >/dev/null 2>&1)
  [ ! -e "$tmp/skills/demo-plain/CHANGELOG.md" ] ||
    fail "skill without CHANGELOG.md must not create one"
}

run_doctor_prompt_contract_checks() {
  local doctor
  doctor="$(cat "$ROOT/skills/dev-loop/agents/doctor-worker.md")"

  # These assert literal needles that must appear verbatim in the prompt — the
  # tildes and backticks are part of the text we grep for, not values to expand.
  # shellcheck disable=SC2088,SC2016
  assert_contains "doctor root Claude plugin skill path" "$doctor" '~/.claude/plugins/cache/*/<plugin>/*/SKILL.md'
  # shellcheck disable=SC2088
  assert_contains "doctor root Codex plugin skill path" "$doctor" '~/.codex/plugins/cache/*/<plugin>/*/SKILL.md'
  assert_contains "doctor wildcard agent probe" "$doctor" 'agents/*.md'
  # shellcheck disable=SC2016
  assert_contains "doctor frontmatter agent name match" "$doctor" 'frontmatter `name:`'
}

run_sync_script_contract_checks() {
  local sync_script
  sync_script="$(cat "$ROOT/skills/dev-loop/sync-plugin-cache.sh")"

  assert_contains "sync-plugin-cache is deprecated" "$sync_script" 'deprecated and performs no writes'
  assert_contains "sync-plugin-cache documents Codex installer" "$sync_script" 'codex plugin add dev-loop@karlorz-agent-skills --json'
  assert_contains "sync-plugin-cache documents Claude updater" "$sync_script" 'claude plugin update dev-loop@karlorz-agent-skills'
  assert_contains "sync-plugin-cache requires fresh Codex session" "$sync_script" 'Start a new Codex chat or CLI session'
  assert_not_contains "sync-plugin-cache performs no cache copies" "$sync_script" 'cp '
  assert_not_contains "sync-plugin-cache performs no recursive deletion" "$sync_script" 'rm -rf'
  assert_not_contains "sync-plugin-cache performs no directory creation" "$sync_script" 'mkdir '
  [ -f "$ROOT/skills/dev-loop/agents/simplify-worker.md" ] ||
    fail "skills/dev-loop/agents/simplify-worker.md missing"
  [ -f "$ROOT/skills/dev-loop/references/codex-tools.md" ] ||
    fail "skills/dev-loop/references/codex-tools.md missing"
  [ -f "$ROOT/skills/dev-loop/skills/dev-loop/SKILL.md" ] ||
    fail "skills/dev-loop/skills/dev-loop/SKILL.md missing"
}

run_simplify_worker_adapter_contract_checks() {
  local worker
  worker="$(cat "$ROOT/skills/dev-loop/agents/simplify-worker.md")"

  assert_contains "simplify-worker reads source skill" "$worker" 'read and follow'
  assert_contains "simplify-worker source of truth" "$worker" '`simplify:simplify` as the source of truth'
  assert_contains "simplify-worker optional path override" "$worker" '`simplify_skill_path` (optional)'
  assert_contains "simplify-worker Claude skill path" "$worker" '~/.claude/skills/simplify/simplify/SKILL.md'
  assert_contains "simplify-worker Codex skill path" "$worker" '~/.agents/skills/simplify/SKILL.md'
  assert_contains "simplify-worker Codex plugin cache path" "$worker" '~/.codex/plugins/cache/*/simplify/*/skills/simplify/SKILL.md'
  assert_contains "simplify-worker fallback trigger" "$worker" 'If no `simplify:simplify` SKILL.md can be resolved'
  assert_contains "simplify-worker phase 0 diff gathering" "$worker" '### Phase 0 - Gather the diff'
  assert_contains "simplify-worker upstream diff preference" "$worker" 'git diff @{upstream}...HEAD'
  assert_contains "simplify-worker reuse pass" "$worker" '### Pass A: Reuse'
  assert_contains "simplify-worker simplification pass" "$worker" '### Pass B: Simplification'
  assert_contains "simplify-worker efficiency pass" "$worker" '### Pass C: Efficiency'
  assert_contains "simplify-worker altitude pass" "$worker" '### Pass D: Altitude'
  assert_contains "simplify-worker phase 2 apply fixes" "$worker" '### Phase 2 - Apply the fixes'
  assert_contains "simplify-worker deduplicates findings" "$worker" 'Deduplicate findings'
  assert_contains "simplify-worker preserves behavior" "$worker" 'Preserve behavior'
  assert_contains "simplify-worker validates" "$worker" '### Validate'
  assert_contains "simplify-worker concrete-cost output" "$worker" 'concrete cost'
  assert_not_contains "simplify-worker old quality pass removed" "$worker" '### Pass B: Quality'
}

run_simplify_skill_contract_checks() {
  local skill
  skill="$(cat "$ROOT/skills/simplify/skills/simplify/SKILL.md")"

  assert_contains "simplify skill title" "$skill" '# Simplify'
  assert_contains "simplify skill latest behavior" "$skill" '/simplify -> 4 cleanup agents in parallel -> apply the fixes'
  assert_contains "simplify skill independent authorship" "$skill" 'independently authored'
  assert_contains "simplify skill semantic adaptation" "$skill" 'semantic adaptation'
  assert_contains "simplify skill no exact parity claim" "$skill" 'does not claim exact parity'
  assert_contains "simplify skill no Anthropic prompt redistribution" "$skill" 'does not reproduce Anthropic prompt text'
  assert_contains "simplify skill proprietary compiled boundary" "$skill" 'compiled contents are'
  assert_contains "simplify skill metadata-only artifact use" "$skill" 'used only for version and package metadata'
  assert_contains "simplify skill provenance review date" "$skill" '2026-09-16'
  assert_contains "simplify skill official artifact" "$skill" '@anthropic-ai/claude-code@2.1.273'
  assert_contains "simplify skill Piebald immutable commit" "$skill" 'c10ea52363b3fce1ebfc355565412711e9e82bc1'
  assert_contains "simplify skill introduced shape" "$skill" '2.1.154'
  assert_not_contains "simplify skill stale exact parity removed" "$skill" 'matches the Claude Code `/simplify` v2.1.199 shape'
  assert_contains "simplify skill phase 0" "$skill" '## Phase 0 - Gather the diff'
  assert_contains "simplify skill upstream diff preference" "$skill" 'git diff @{upstream}...HEAD'
  assert_contains "simplify skill main fallback" "$skill" 'git diff main...HEAD'
  assert_contains "simplify skill head fallback" "$skill" 'git diff HEAD~1'
  assert_contains "simplify skill working tree fallback" "$skill" 'git diff HEAD'
  assert_contains "simplify skill explicit target scope" "$skill" 'PR number, branch name, or file path'
  assert_contains "simplify skill phase 1" "$skill" '## Phase 1 - Review'
  assert_contains "simplify skill parallel agents" "$skill" '4 independent review agents'
  assert_contains "simplify skill reuse angle" "$skill" '### Reuse'
  assert_contains "simplify skill simplification angle" "$skill" '### Simplification'
  assert_contains "simplify skill efficiency angle" "$skill" '### Efficiency'
  assert_contains "simplify skill altitude angle" "$skill" '### Altitude'
  assert_contains "simplify skill findings fields" "$skill" '`file`, `line`, a one-line `summary`'
  assert_contains "simplify skill concrete cost" "$skill" 'concrete cost'
  assert_contains "simplify skill phase 2" "$skill" '## Phase 2 - Apply the fixes'
  assert_contains "simplify skill dedup" "$skill" 'dedup findings that point'
  assert_contains "simplify skill same mechanism dedup" "$skill" 'or mechanism'
  assert_not_contains "simplify skill old quick mode removed" "$skill" '--quick'
  assert_not_contains "simplify skill old staged-only mode removed" "$skill" '--staged-only'
  assert_not_contains "simplify skill old json mode removed" "$skill" '--json'
  assert_not_contains "simplify skill old report-only mode removed" "$skill" '--report-only'
  assert_not_contains "simplify skill old quality pass removed" "$skill" 'Pass B: Quality'
}

run_grill_me_skill_contract_checks() {
  local package_root marketplace expected_version skill_path expected_name skill

  package_root="$ROOT/skills/grill-me"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  expected_version="1.1.0"

  assert_eq "grill-me Claude manifest version" \
    "$(read_json_version "$package_root/.claude-plugin/plugin.json")" "$expected_version"
  assert_eq "grill-me Codex manifest version" \
    "$(read_json_version "$package_root/.codex-plugin/plugin.json")" "$expected_version"
  assert_eq "grill-me marketplace version" \
    "$(read_market_version "$marketplace" grill-me)" "$expected_version"

  while IFS=$'\t' read -r skill_path expected_name; do
    [ -f "$skill_path" ] || fail "grill-me canonical skill missing: $skill_path"
    skill="$(cat "$skill_path")"

    assert_eq "$expected_name frontmatter name" "$(read_frontmatter_name "$skill_path")" "$expected_name"
    assert_contains "$expected_name design tree" "$skill" 'design tree'
    assert_contains "$expected_name frontier" "$skill" 'frontier'
    assert_contains "$expected_name sequential questions" "$skill" 'one question at a time'
    assert_contains "$expected_name recomputes frontier" "$skill" 'Recompute the frontier'
    assert_contains "$expected_name facts are agent work" "$skill" "Finding facts is the agent's job"
    assert_contains "$expected_name fact-only subagents" "$skill" 'subagents may research only factual'
    assert_contains "$expected_name main-session decisions" "$skill" 'interview and all design decisions remain'
    assert_contains "$expected_name Claude question tool" "$skill" '`AskUserQuestion`'
    assert_contains "$expected_name Codex question tool" "$skill" '`ask_user_question`'
    assert_contains "$expected_name Antigravity question tool" "$skill" '`ask_question`'
    assert_contains "$expected_name goal unattended guard" "$skill" '`/goal`'
    assert_contains "$expected_name codex exec unattended guard" "$skill" '`codex exec`'
    assert_contains "$expected_name scheduled unattended guard" "$skill" 'scheduled runs'
    assert_contains "$expected_name sequential frontier guard" "$skill" 'Do not ask the whole frontier in one round.'
    assert_contains "$expected_name confirmation guard" "$skill" 'Do not act on the plan until the user'
    assert_contains "$expected_name shared understanding" "$skill" 'confirms shared understanding.'
    assert_not_contains "$expected_name upstream wrapper excluded" "$skill" 'Call the Skill tool with "grilling"'
  done <<EOF
$package_root/skills/grill-me/SKILL.md	grill-me
$package_root/skills/grilling/SKILL.md	grilling
EOF
}

run_brainstorming_skill_contract_checks() {
  local package_root marketplace expected_version skill_path skill visual_guide server start_script reviewer

  package_root="$ROOT/skills/brainstorming"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  expected_version="0.1.1"
  skill_path="$package_root/skills/brainstorming/SKILL.md"

  assert_eq "brainstorming Claude manifest version" \
    "$(read_json_version "$package_root/.claude-plugin/plugin.json")" "$expected_version"
  assert_eq "brainstorming Codex manifest version" \
    "$(read_json_version "$package_root/.codex-plugin/plugin.json")" "$expected_version"
  assert_eq "brainstorming marketplace version" \
    "$(read_market_version "$marketplace" brainstorming)" "$expected_version"

  [ -f "$skill_path" ] || fail "brainstorming canonical skill missing"
  skill="$(cat "$skill_path")"
  assert_eq "brainstorming frontmatter name" "$(read_frontmatter_name "$skill_path")" "brainstorming"
  assert_contains "brainstorming pinned upstream" "$skill" 'b36e0829c6d0140e93cfef2ca599b1b07d4a7797'
  assert_contains "brainstorming semantic adaptation" "$skill" 'provenance: semantic-adaptation'
  assert_contains "brainstorming spike path" "$skill" '**Spike**'
  assert_contains "brainstorming bounded path" "$skill" '**Bounded**'
  assert_contains "brainstorming architectural path" "$skill" '**Architectural**'
  assert_contains "brainstorming question sequence versus total budget" "$skill" \
    'One question per message is a presentation rule, not a total discovery budget.'
  assert_contains "brainstorming spike question budget" "$skill" \
    '**Spike:** ask zero discovery questions when safe, reversible defaults are sufficient; ask at most one blocking discovery question'
  assert_contains "brainstorming bounded question budget" "$skill" \
    '**Bounded:** ask at most two high-impact discovery questions.'
  assert_contains "brainstorming bounded third question requires upgrade" "$skill" \
    'A Bounded path never asks a third; if a third answer is genuinely blocking, announce the hidden complexity and upgrade to Architectural before asking it.'
  assert_contains "brainstorming architectural budget exception" "$skill" \
    '**Architectural:** continue beyond two discovery questions only while the next unresolved answer materially affects scope, safety, architecture, data ownership, or acceptance criteria.'
  assert_contains "brainstorming budget exhaustion synthesis" "$skill" \
    'When the budget is exhausted, stop discovery, choose conservative and reversible defaults, label each remaining choice as an assumption, synthesize the path-appropriate design or probe, and move to its approval gate.'
  assert_contains "brainstorming interview fatigue stop" "$skill" \
    'If the user says the interview is too long, says there are too many questions, or otherwise asks to stop questioning, stop immediately.'
  assert_contains "brainstorming fatigue recovery approval" "$skill" \
    'Present the synthesized design with one final approval gate.'
  assert_contains "brainstorming fatigue recovery architectural reviews" "$skill" \
    'this replaces per-section review prompts for the current design pass; the later written-spec review still applies as artifact verification, not discovery.'
  assert_contains "brainstorming budget excludes review prompts" "$skill" \
    'The budget counts discovery and clarifying questions only.'
  assert_contains "brainstorming design clarification obeys budget" "$skill" \
    'Any return to discovery still follows the question budget:'
  assert_contains "brainstorming approval hard gate" "$skill" 'Do NOT invoke any implementation skill'
  assert_contains "brainstorming attended contract" "$skill" 'attended main session'
  assert_contains "brainstorming unattended contract" "$skill" '`/goal`, `codex exec`, CI, scheduled, headless'
  assert_contains "brainstorming SkillWiki routing" "$skill" '`skillwiki:proj-work`'
  assert_contains "brainstorming caller path routing" "$skill" 'caller-provided specification path'
  assert_not_contains "brainstorming no Superpowers spec path" "$skill" 'docs/superpowers/'
  assert_contains "brainstorming visual companion offer" "$skill" 'This offer MUST be its own message.'
  assert_contains "brainstorming package-relative visual guide" "$skill" \
    '[`visual-companion.md`](./visual-companion.md)'

  visual_guide="$(cat "$package_root/skills/brainstorming/visual-companion.md")"
  server="$(cat "$package_root/skills/brainstorming/scripts/server.cjs")"
  start_script="$(cat "$package_root/skills/brainstorming/scripts/start-server.sh")"
  reviewer="$(cat "$package_root/skills/brainstorming/spec-document-reviewer-prompt.md")"
  for asset in \
    visual-companion.md \
    spec-document-reviewer-prompt.md \
    scripts/frame-template.html \
    scripts/helper.js \
    scripts/server.cjs \
    scripts/start-server.sh \
    scripts/stop-server.sh; do
    [ -f "$package_root/skills/brainstorming/$asset" ] ||
      fail "brainstorming visual companion asset missing: $asset"
  done
  [ -f "$package_root/scripts/test-visual-companion.sh" ] ||
    fail "brainstorming visual companion smoke test missing"
  assert_contains "brainstorming approved scratch root" "$visual_guide" '.superpowers/sdd/<work-id>/brainstorm'
  assert_contains "brainstorming visual guide complete URL" "$visual_guide" 'complete URL'
  assert_contains "brainstorming visual guide events" "$visual_guide" '$STATE_DIR/events'
  assert_contains "brainstorming server telemetry opt-in" "$server" 'BRAINSTORM_ENABLE_TELEMETRY'
  assert_contains "brainstorming server local branding" "$server" 'Brainstorming Companion v'
  assert_contains "brainstorming remote image remains opt-in" "$server" 'BRAINSTORM_TELEMETRY_ENABLED'
  assert_contains "brainstorming launcher approved scratch root" "$start_script" '.superpowers/sdd'
  assert_contains "brainstorming reviewer uses supplied spec" "$reviewer" '[SPEC_FILE_PATH]'
  assert_not_contains "brainstorming reviewer no hardcoded spec path" "$reviewer" 'docs/superpowers/'
  [ -f "$package_root/LICENSE" ] || fail "brainstorming MIT LICENSE missing"
  [ -f "$package_root/THIRD-PARTY-NOTICES.md" ] || fail "brainstorming third-party notice missing"
}

run_domain_modeling_skill_contract_checks() {
  local package_root marketplace expected_version skill_path skill context_format adr_format openai

  package_root="$ROOT/skills/domain-modeling"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  expected_version="0.1.0"
  skill_path="$package_root/skills/domain-modeling/SKILL.md"

  assert_eq "domain-modeling Claude manifest version" \
    "$(read_json_version "$package_root/.claude-plugin/plugin.json")" "$expected_version"
  assert_eq "domain-modeling Codex manifest version" \
    "$(read_json_version "$package_root/.codex-plugin/plugin.json")" "$expected_version"
  assert_eq "domain-modeling marketplace version" \
    "$(read_market_version "$marketplace" domain-modeling)" "$expected_version"

  [ -f "$skill_path" ] || fail "domain-modeling canonical skill missing"
  skill="$(cat "$skill_path")"
  context_format="$(cat "$package_root/skills/domain-modeling/CONTEXT-FORMAT.md")"
  adr_format="$(cat "$package_root/skills/domain-modeling/ADR-FORMAT.md")"
  openai="$(cat "$package_root/skills/domain-modeling/agents/openai.yaml")"
  assert_eq "domain-modeling frontmatter name" "$(read_frontmatter_name "$skill_path")" "domain-modeling"
  assert_contains "domain-modeling pinned upstream" "$skill" '959a8e9f1edc3adbe2f7e3054bb6fbefa6696260'
  assert_contains "domain-modeling semantic adaptation" "$skill" 'provenance: semantic-adaptation'
  assert_contains "domain-modeling active discipline" "$skill" 'This is the *active* discipline'
  assert_contains "domain-modeling lazy files" "$skill" 'Create files lazily'
  assert_contains "domain-modeling local mode" "$skill" 'Local-domain mode'
  assert_contains "domain-modeling SkillWiki mode" "$skill" 'SkillWiki mode'
  assert_contains "domain-modeling managed publisher" "$skill" '`skillwiki:proj-decide`'
  assert_contains "domain-modeling glossary boundary" "$skill" 'glossary and nothing else'
  assert_contains "domain-modeling hard-to-reverse gate" "$skill" '**Hard to reverse**'
  assert_contains "domain-modeling surprising gate" "$skill" '**Surprising without context**'
  assert_contains "domain-modeling trade-off gate" "$skill" '**The result of a real trade-off**'
  assert_contains "domain-modeling context avoid list" "$context_format" '_Avoid_:'
  assert_contains "domain-modeling context map" "$context_format" 'CONTEXT-MAP.md'
  assert_contains "domain-modeling ADR three gates" "$adr_format" 'All three of these must be true'
  assert_contains "domain-modeling OpenAI display name" "$openai" 'display_name: "Domain Modeling"'
  [ -f "$package_root/LICENSE" ] || fail "domain-modeling MIT LICENSE missing"
  [ -f "$package_root/THIRD-PARTY-NOTICES.md" ] || fail "domain-modeling third-party notice missing"
}

run_grill_with_docs_skill_contract_checks() {
  local package_root marketplace expected_version skill_path skill openai

  package_root="$ROOT/skills/grill-with-docs"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  expected_version="0.1.0"
  skill_path="$package_root/skills/grill-with-docs/SKILL.md"

  assert_eq "grill-with-docs Claude manifest version" \
    "$(read_json_version "$package_root/.claude-plugin/plugin.json")" "$expected_version"
  assert_eq "grill-with-docs Codex manifest version" \
    "$(read_json_version "$package_root/.codex-plugin/plugin.json")" "$expected_version"
  assert_eq "grill-with-docs marketplace version" \
    "$(read_market_version "$marketplace" grill-with-docs)" "$expected_version"

  [ -f "$skill_path" ] || fail "grill-with-docs canonical skill missing"
  skill="$(cat "$skill_path")"
  openai="$(cat "$package_root/skills/grill-with-docs/agents/openai.yaml")"
  assert_eq "grill-with-docs frontmatter name" "$(read_frontmatter_name "$skill_path")" "grill-with-docs"
  assert_eq "grill-with-docs permits model invocation" \
    "$(read_frontmatter_field "$skill_path" disable-model-invocation)" ""
  assert_contains "grill-with-docs pinned upstream" "$skill" '959a8e9f1edc3adbe2f7e3054bb6fbefa6696260'
  assert_contains "grill-with-docs semantic adaptation" "$skill" 'provenance: semantic-adaptation'
  assert_contains "grill-with-docs grilling dependency" "$skill" '`grill-me:grilling`'
  assert_contains "grill-with-docs domain dependency" "$skill" '`domain-modeling:domain-modeling`'
  assert_contains "grill-with-docs missing dependency behavior" "$skill" 'If either dependency is unavailable'
  assert_contains "grill-with-docs attended main session" "$skill" 'attended main session'
  assert_contains "grill-with-docs result contract" "$skill" 'Requirements and decisions summary'
  assert_contains "grill-with-docs SkillWiki routing" "$skill" 'SkillWiki'
  assert_not_contains "grill-with-docs no generic Skill tool" "$skill" 'Call the Skill tool twice'
  assert_contains "grill-with-docs OpenAI display name" "$openai" 'display_name: "Grill with Docs"'
  assert_contains "grill-with-docs OpenAI implicit invocation" "$openai" 'allow_implicit_invocation: true'
  [ ! -e "$package_root/skills/grilling/SKILL.md" ] ||
    fail "grill-with-docs must not package a duplicate grilling skill"
  assert_contains "grill-with-docs README grill dependency" "$(cat "$package_root/README.md")" \
    'codex plugin add grill-me@karlorz-agent-skills'
  assert_contains "grill-with-docs README domain dependency" "$(cat "$package_root/README.md")" \
    'codex plugin add domain-modeling@karlorz-agent-skills'
  [ -f "$package_root/LICENSE" ] || fail "grill-with-docs MIT LICENSE missing"
  [ -f "$package_root/THIRD-PARTY-NOTICES.md" ] || fail "grill-with-docs third-party notice missing"
}

run_playwright_cli_skill_contract_checks() {
  local package_root marketplace skill setup_script chrome_debug references
  package_root="$ROOT/skills/playwright-cli"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  skill="$(cat "$package_root/skills/playwright-cli/SKILL.md")"
  setup_script="$(cat "$package_root/scripts/setup-playwright-cli.sh")"
  chrome_debug="$(cat "$package_root/references/chrome-debug.md")"
  references="$package_root/references"

  assert_eq "playwright-cli Claude manifest version" \
    "$(read_json_version "$package_root/.claude-plugin/plugin.json")" "1.4.4"
  assert_eq "playwright-cli Codex manifest version" \
    "$(read_json_version "$package_root/.codex-plugin/plugin.json")" "1.4.4"
  assert_eq "playwright-cli Cursor manifest version" \
    "$(read_json_version "$package_root/.cursor-plugin/plugin.json")" "1.4.4"
  assert_eq "playwright-cli marketplace version" \
    "$(read_market_version "$marketplace" playwright-cli)" "1.4.4"
  assert_contains "playwright-cli skill minimum" "$skill" '≥ 0.1.20'
  assert_contains "playwright-cli generic web uses ego-browser" "$skill" 'Generic website automation'
  assert_contains "playwright-cli CDP stay on chrome-debug" "$skill" 'chrome-debug CDP'
  assert_contains "playwright-cli override env" "$skill" 'BROWSER_AUTOMATION=playwright-cli'
  assert_contains "playwright-cli recording commands" "$skill" 'recording-start'
  assert_contains "playwright-cli WebMCP list" "$skill" 'webmcp-list'
  assert_contains "playwright-cli WebMCP call" "$skill" 'webmcp-call'
  assert_contains "playwright-cli PR attachment link" "$skill" '../../references/pr-attachments.md'
  assert_contains "playwright-cli optional WebMCP flag" "$skill" '--enable-features=WebMCP'
  assert_contains "playwright-cli WebMCP attach warning" "$skill" 'launchOptions` do'
  assert_contains "playwright-cli WebMCP separate config" "$skill" 'webmcp.config.json'
  assert_contains "playwright-cli WebMCP status diagnostic" "$skill" 'page status reports how many WebMCP tools'
  assert_contains "playwright-cli setup minimum" "$setup_script" 'MIN_CLI_VERSION="0.1.20"'
  assert_contains "playwright-cli chrome-debug minimum" "$chrome_debug" '≥ 0.1.20'
  assert_contains "playwright-cli chrome-debug generic-web gate" "$chrome_debug" 'use `/ego-browser` unless `BROWSER_AUTOMATION=playwright-cli`'
  assert_contains "playwright-cli Quick start ego gate" "$skill" 'The commands below are the Microsoft playwright-cli surface'
  assert_contains "playwright-cli idle timeout" "$(cat "$references/session-management.md")" 'open --idle-timeout=<ms>'
  assert_contains "playwright-cli tracing output" "$(cat "$references/tracing.md")" '.playwright-cli/traces/'
  assert_contains "playwright-cli video attachment" "$(cat "$references/video-recording.md")" 'gh pr create'
  [ -f "$references/pr-attachments.md" ] || fail "playwright-cli PR attachment reference missing"
  [ -f "$package_root/scripts/cdp-session.py" ] || fail "playwright-cli cdp-session helper missing"
  assert_contains "playwright-cli chrome-debug-contract v6" "$(head -n 5 "$package_root/scripts/chrome-debug.sh")" 'chrome-debug-contract: v6'
  [ -f "$package_root/LICENSE" ] || fail "playwright-cli Apache LICENSE missing"
  [ -f "$package_root/THIRD-PARTY-NOTICES.md" ] || fail "playwright-cli third-party notice missing"
  assert_contains "playwright-cli notice pinned commit" "$(cat "$package_root/THIRD-PARTY-NOTICES.md")" '12228454ed024c9ac89abd59df3b706ed9135fd9'
  assert_contains "playwright-cli notice Apache" "$(cat "$package_root/THIRD-PARTY-NOTICES.md")" 'Apache License, Version 2.0'
  assert_contains "playwright-cli notice full upstream references" "$(cat "$package_root/THIRD-PARTY-NOTICES.md")" 'element-attributes.md'
  assert_contains "playwright-cli notice final upstream reference" "$(cat "$package_root/THIRD-PARTY-NOTICES.md")" 'video-recording.md'
  for manifest in "$package_root/.claude-plugin/plugin.json" "$package_root/.codex-plugin/plugin.json" "$package_root/.cursor-plugin/plugin.json"; do
    assert_eq "$(basename "$(dirname "$manifest")") license" "$(jq -r '.license' "$manifest")" 'MIT AND Apache-2.0'
  done
  assert_not_contains "playwright-cli no stale minimum in skill" "$skill" '0.1.17'
  assert_not_contains "playwright-cli no stale minimum in setup" "$setup_script" '0.1.17'
}

run_sdd_execute_worker_adapter_contract_checks() {
  local worker
  worker="$(cat "$ROOT/skills/dev-loop/agents/sdd-execute-worker.md")"

  assert_contains "sdd-execute-worker reads source skill" "$worker" 'read and follow'
  assert_contains "sdd-execute-worker source of truth" "$worker" '`superpowers:subagent-driven-development` as the source of truth'
  assert_contains "sdd-execute-worker optional path override" "$worker" '`execute_skill_path` (optional)'
  assert_contains "sdd-execute-worker Claude skill path" "$worker" '~/.claude/skills/superpowers/subagent-driven-development/SKILL.md'
  assert_contains "sdd-execute-worker Codex skill path" "$worker" '~/.agents/skills/superpowers/subagent-driven-development/SKILL.md'
  assert_contains "sdd-execute-worker Codex plugin cache path" "$worker" '~/.codex/plugins/cache/*/superpowers/*/skills/subagent-driven-development/SKILL.md'
  assert_contains "sdd-execute-worker fallback trigger" "$worker" 'If no `superpowers:subagent-driven-development` `SKILL.md` can be resolved'
  assert_contains "sdd-execute-worker sonnet rule" "$worker" '`model: "sonnet"` to every implementer, task-reviewer, and fix-subagent'
  assert_contains "sdd-execute-worker preserves caller scope" "$worker" 'Preserve caller scope'
  assert_contains "sdd-execute-worker source unavailable signal" "$worker" 'SOURCE_SKILL_UNAVAILABLE'
  assert_contains "sdd-execute-worker blocked signal" "$worker" 'BLOCKED: <reason>'
}

run_dev_loop_dependency_contract_checks() {
  python3 - "$ROOT/skills/dev-loop/dependencies.yaml" <<'PY'
import sys

try:
    import yaml
except Exception as exc:
    raise SystemExit(f"{sys.argv[1]}: could not import yaml parser: {exc}")

path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    data = yaml.safe_load(fh) or {}

entries = []
for section in ("required", "optional"):
    section_entries = data.get(section) or []
    if not isinstance(section_entries, list):
        raise SystemExit(f"{path}: {section} must be a list")
    for entry in section_entries:
        if not isinstance(entry, dict):
            raise SystemExit(f"{path}: {section} contains a non-object entry")
        entries.append(entry)

by_ref = {}
for entry in entries:
    ref = entry.get("ref")
    if not ref:
        raise SystemExit(f"{path}: dependency entry missing ref: {entry!r}")
    if ref in by_ref:
        raise SystemExit(f"{path}: duplicate dependency ref: {ref}")
    by_ref[ref] = entry

def expect_entry(ref, expected, used_by):
    entry = by_ref.get(ref)
    if entry is None:
        raise SystemExit(f"{path}: missing dependency entry {ref}")
    for key, value in expected.items():
        if entry.get(key) != value:
            raise SystemExit(
                f"{path}: {ref}.{key} expected {value!r}, got {entry.get(key)!r}"
            )
    actual_used_by = entry.get("used_by")
    if actual_used_by != used_by:
        raise SystemExit(
            f"{path}: {ref}.used_by expected {used_by!r}, got {actual_used_by!r}"
        )

expect_entry(
    "simplify:simplify",
    {
        "kind": "skill",
        "capability": "code_review_gate",
        "fallback": "block code-changing cycle; no manual substitute for required simplify review",
    },
    ["REVIEW step 6 base backend", "Pre-push gate"],
)

expect_entry(
    "dev-loop:simplify-worker",
    {
        "kind": "agent",
        "capability": "code_review_gate_adapter",
        "fallback": "inline Skill('simplify:simplify')",
        "self": True,
    },
    ["REVIEW step 6 preferred subagent adapter for simplify:simplify"],
)

expect_entry(
    "dev-loop:sdd-execute-worker",
    {
        "kind": "agent",
        "capability": "execute_with_subagent_dispatch_adapter",
        "fallback": "inline Skill('superpowers:subagent-driven-development')",
        "self": True,
    },
    ["EXECUTE step 5 preferred subagent adapter for superpowers:subagent-driven-development"],
)

expect_entry(
    "grill-with-docs:grill-with-docs",
    {
        "kind": "skill",
        "capability": "setup_glossary + work_item_interview_upgrade",
        "fallback": "native 3-question interview (built-in)",
    },
    ["setup-dev-loop Section D", "GRILL step 2b"],
)

expect_entry(
    "domain-modeling:domain-modeling",
    {
        "kind": "skill",
        "capability": "glossary_and_adr_companion",
        "fallback": "grill-with-docs unavailable; use native interview without persistent domain docs",
    },
    ["grill-with-docs dependency"],
)

expect_entry(
    "grill-me:grilling",
    {
        "kind": "skill",
        "capability": "work_item_interview_upgrade",
        "fallback": "native 3-question interview (built-in)",
    },
    ["GRILL step 2b", "grill-with-docs dependency"],
)
PY
}

run_dev_loop_prep_prompt_contract_checks() {
  local prompt template setup codex_ref config_example
  prompt="$(cat "$ROOT/skills/dev-loop/skills/dev-loop/SKILL.md")"
  template="$(cat "$ROOT/skills/dev-loop/templates/project-config.md")"
  setup="$(cat "$ROOT/skills/dev-loop/skills/setup-dev-loop/SKILL.md")"
  codex_ref="$(cat "$ROOT/skills/dev-loop/references/codex-tools.md")"
  config_example="$(cat "$ROOT/.claude/dev-loop.config.example.md")"

  assert_contains "dev-loop parses prep mode" "$prompt" 'MODE = prep'
  assert_contains "dev-loop qualified grill-with-docs drift fallback" "$prompt" \
    '`grill-with-docs:grill-with-docs`, `grill-me:grilling`, or'
  assert_contains "dev-loop qualified domain-modeling drift fallback" "$prompt" \
    '`domain-modeling:domain-modeling` is in `DEP_DRIFT`'
  assert_contains "dev-loop qualified grilling drift fallback" "$prompt" \
    'If `grill-me:grilling` is in `DEP_DRIFT`'
  assert_contains "dev-loop invokes maintained grilling backend" "$prompt" \
    'load `grill-me:grilling`'
  assert_contains "dev-loop dispatches prep mode" "$prompt" '**`prep`**'
  assert_contains "dev-loop references preflight inventory helper" "$prompt" 'preflight-inventory.js'
  assert_contains "dev-loop status mode documented" "$prompt" 'MODE = status'
  assert_contains "dev-loop status pipeline" "$prompt" 'Status pipeline'
  assert_contains "dev-loop status helper script" "$prompt" 'dev-loop-status.js'
  assert_contains "dev-loop status HUD helper" "$prompt" 'dev-loop-status-hud.js'
  assert_contains "dev-loop status-worker agent doc" "$prompt" 'dev-loop:status-worker'
  [ -f "$ROOT/skills/dev-loop/agents/status-worker.md" ] ||
    fail "skills/dev-loop/agents/status-worker.md missing"
  assert_contains "status-worker read-only contract" "$(cat "$ROOT/skills/dev-loop/agents/status-worker.md")" 'writes_executed === false'
  assert_contains "codex reference documents status-worker" "$codex_ref" 'dev-loop:status-worker'
  assert_contains "dev-loop config-lint mode" "$prompt" 'MODE = config-lint'
  assert_contains "dev-loop config-lint script" "$prompt" 'dev-loop-config-lint.js'
  assert_contains "dev-loop config migrate script" "$prompt" 'dev-loop-config-migrate.js'
  assert_contains "dev-loop schema parser contract" "$prompt" 'dev-loop-config-schema.js'
  assert_contains "dev-loop refuses regex parser fallback" "$prompt" 'Never fall back to'
  [ -f "$ROOT/skills/dev-loop/scripts/dev-loop-config-schema.py" ] ||
    fail "skills/dev-loop/scripts/dev-loop-config-schema.py missing"
  [ -f "$ROOT/skills/dev-loop/scripts/dev-loop-config-schema.js" ] ||
    fail "skills/dev-loop/scripts/dev-loop-config-schema.js missing"
  [ -f "$ROOT/skills/dev-loop/scripts/dev-loop-workflow-profile.js" ] ||
    fail "skills/dev-loop/scripts/dev-loop-workflow-profile.js missing"
  assert_contains "dev-loop resolves workflow profiles" "$prompt" 'Workflow Profile Resolver'
  assert_contains "dev-loop full profile explicit only" "$prompt" '`full` is explicit-only'
  assert_contains "dev-loop installation is availability only" "$prompt" 'Installation proves availability, never activation.'
  assert_not_contains "dev-loop no installed superpowers auto selection" "$prompt" 'if `superpowers:brainstorming` is available →'
  assert_contains "project config documents workflow selection" "$template" 'workflow_selection: adaptive'
  assert_contains "project config documents guided profile" "$template" '`guided`'
  assert_contains "setup presents workflow profiles" "$setup" '**Section A — Workflow profile.**'
  assert_contains "repo example defaults adaptive" "$config_example" 'workflow_selection: adaptive'
  assert_contains "dev-loop dashboard script" "$prompt" 'dev-loop-dashboard.js'
  assert_contains "dev-loop dashboard mode" "$prompt" 'MODE = dashboard'
  assert_contains "dev-loop why-skipped script" "$prompt" 'dev-loop-why-skipped.js'
  assert_contains "dev-loop write preflight script" "$prompt" 'dev-loop-write-preflight.js'
  assert_contains "dev-loop verification dispatch script" "$prompt" 'dev-loop-verification-dispatch.js'
  [ -f "$ROOT/skills/dev-loop/scripts/dev-loop-verification-dispatch.js" ] ||
    fail "skills/dev-loop/scripts/dev-loop-verification-dispatch.js missing"
  [ -f "$ROOT/skills/dev-loop/scripts/dev-loop-write-preflight.js" ] ||
    fail "skills/dev-loop/scripts/dev-loop-write-preflight.js missing"
  assert_contains "dev-loop status read-only deny" "$prompt" 'Read-only deny-list'
  assert_contains "dev-loop resolves preflight policy" "$prompt" 'PREFLIGHT_POLICY'
  assert_contains "dev-loop gates automation readiness" "$prompt" 'automation_ready'
  assert_contains "dev-loop reports readiness skips" "$prompt" 'Automation Readiness Skips'
  assert_contains "dev-loop prep never starts goal" "$prompt" 'Do not start `/goal`'
  assert_contains "dev-loop resolves merge policy independently" "$prompt" 'Store the normalized result as `MERGE_POLICY` independently of `CI_DISCOVERY`'
  assert_contains "dev-loop manages merge auto approval" "$prompt" '`merge_auto_approved`'
  assert_contains "dev-loop exact healthy CI gate" "$prompt" 'Only an exact `healthy` classification satisfies the CI gate.'
  assert_not_contains "dev-loop no degraded auto merge" "$prompt" '`healthy` or `degraded`: Enable auto-merge'

  assert_contains "project config includes preflight block" "$template" 'preflight:'
  assert_contains "project config documents parser prerequisite" "$template" 'Runtime parsing requires Python 3 and'
  assert_contains "project config documents deep merge" "$template" 'Maps merge recursively'
  assert_contains "project config documents source provenance" "$template" 'one-based source line'
  assert_contains "project config includes unattended skip behavior" "$template" 'unattended_not_ready_behavior: skip'
  assert_contains "project config includes readiness state" "$template" 'preflight_state: ready'
  assert_contains "project config includes independent merge policy" "$template" 'merge_policy:'
  assert_contains "project config uses repo policy strategy" "$template" 'strategy: repo-policy'
  assert_contains "project config defaults auto merge off" "$template" 'auto_merge: false'
  assert_contains "project config requires work-item merge approval" "$template" 'require_work_item_approval: true'
  assert_contains "setup separates merge authority from CI" "$setup" '**Section F2 — Isolation and merge landing.**'
  assert_contains "setup proposes isolation recommended" "$setup" 'Isolate (recommended)'
  assert_contains "setup proposes landing recommended" "$setup" 'PR from feature branch (recommended)'
  assert_contains "setup emits allow local merge false default" "$setup" 'allow_local_merge: false'
  assert_contains "setup emits worktree policy enabled default" "$setup" 'worktree_policy:
  enabled: true'
  assert_contains "setup offers attended local merge menu" "$setup" 'Attended local-merge menu'
  assert_contains "setup distinguishes auto merge and local merge" "$setup" '`auto_merge` is GitHub and `allow_local_merge` is local finishing'
  assert_not_contains "setup no direct push recommended phrase" "$setup" 'direct push on the release branch, PR on feature branches'
  assert_contains "project config requires simplify base skill" "$template" 'The base `simplify:simplify`'
  assert_contains "project config simplify always runs" "$template" 'skill always runs for code changes'
  assert_contains "project config prefers simplify-worker" "$template" '`dev-loop:simplify-worker` subagent adapter when worker dispatch is available'
  assert_contains "project config inline simplify fallback" "$template" 'inline `Skill("simplify:simplify")` when worker dispatch'

  assert_contains "project config uses portable skillwiki vault auto" "$template" 'vault: auto'
  assert_contains "project config documents legacy top-level vault alias" "$template" 'Legacy top-level `vault` is still supported as an alias'
  assert_contains "dev-loop documents vault auto resolution" "$prompt" '`vault: auto`'
  assert_contains "dev-loop documents skillwiki path precedence" "$prompt" 'run `skillwiki path`'
  assert_contains "dev-loop documents validated wiki fallback" "$prompt" 'validated `~/wiki` fallback'
  assert_contains "dev-loop documents explicit vault mismatch warning" "$prompt" 'Configured SkillWiki vault'
  assert_contains "repo example includes independent merge policy" "$config_example" 'merge_policy:'

  assert_contains "dev-loop requires simplify skill review" "$prompt" '**REQUIRED SUB-SKILL:** Use `simplify:simplify`'
  assert_contains "dev-loop prefers simplify-worker adapter" "$prompt" 'Default to the `dev-loop:simplify-worker` subagent adapter'
  assert_contains "dev-loop inline simplify is fallback" "$prompt" 'inline `Skill("simplify:simplify")` only when'
  assert_contains "setup documents simplify worker preference" "$setup" 'prefer `dev-loop:simplify-worker` for subagent isolation'
  assert_contains "codex reference documents multi-agent gate" "$codex_ref" 'multi_agent = true'
  assert_contains "codex reference maps spawn_agent task name" "$codex_ref" '`Agent(subagent_type=X, model=…)` (spawn worker) | `spawn_agent(task_name=X, prompt=...)`'
  assert_contains "codex reference documents simplify-worker adapter" "$codex_ref" '`dev-loop:simplify-worker` | REVIEW step 6 | preferred isolated adapter for `simplify:simplify`'
  assert_contains "codex reference documents sdd-execute-worker adapter" "$codex_ref" '`dev-loop:sdd-execute-worker` | EXECUTE step 5 | preferred isolated adapter for `superpowers:subagent-driven-development`'
  assert_contains "dev-loop prompt documents sdd-execute-worker adapter" "$prompt" 'superpowers:subagent-driven-development (prefer `dev-loop:sdd-execute-worker` when worker dispatch is available)'
  assert_not_contains "dev-loop no stale simplify-worker base backend" "$prompt" 'Always include `dev-loop:simplify-worker` (base backend)'
  assert_not_contains "setup no stale simplify-worker base backend" "$setup" 'Always includes `dev-loop:simplify-worker`'
  assert_not_contains "template no stale simplify-worker base backend" "$template" 'backend (`dev-loop:simplify-worker`) always runs'
}

run_dev_loop_status_companion_contract_checks() {
  local skill_root canonical
  skill_root="$ROOT/skills/dev-loop"
  canonical="$skill_root/skills/status/SKILL.md"
  [ -f "$canonical" ] || fail "${canonical#$ROOT/} missing"
  assert_contains "dev-loop status companion deny-list" "$(cat "$canonical")" 'Hard deny-list'
  assert_contains "dev-loop references status companion" "$(cat "$skill_root/skills/dev-loop/SKILL.md")" 'status/SKILL.md'
  assert_contains "status companion HUD section" "$(cat "$canonical")" 'dev-loop-status-hud.js'
}

run_dev_loop_command_surface_contract_checks() {
  local skill_root umbrella hint helper body helper_body
  local helper_name helper_field helper_hint

  skill_root="$ROOT/skills/dev-loop"
  umbrella="$skill_root/skills/dev-loop/SKILL.md"
  [ -f "$umbrella" ] || fail "${umbrella#$ROOT/} missing"

  hint="$(read_frontmatter_field "$umbrella" "argument-hint")"
  [ -n "$hint" ] || fail "dev-loop umbrella SKILL.md missing argument-hint"
  assert_contains "dev-loop argument hint includes status" "$hint" "status"
  assert_contains "dev-loop argument hint includes doctor" "$hint" "doctor"
  assert_contains "dev-loop argument hint includes investigate" "$hint" "investigate"
  assert_contains "dev-loop argument hint includes ranked-audit" "$hint" "ranked-audit"
  assert_contains "dev-loop argument hint includes office-hours" "$hint" "office-hours"
  assert_contains "dev-loop argument hint includes setup" "$hint" "setup"
  assert_contains "dev-loop argument hint includes setup-dev-loop" "$hint" "setup-dev-loop"
  assert_contains "dev-loop argument hint includes config-lint" "$hint" "config-lint"
  assert_contains "dev-loop argument hint includes dashboard" "$hint" "dashboard"

  body="$(cat "$umbrella")"
  assert_contains "dev-loop parses ranked-audit mode" "$body" "MODE = ranked-audit"
  assert_contains "dev-loop parses office-hours mode" "$body" "MODE = office-hours"
  assert_contains "dev-loop parses setup mode" "$body" "MODE = setup"
  assert_contains "dev-loop setup-dev-loop alias" "$body" "setup-dev-loop"
  assert_contains "dev-loop standard office-hours example" "$body" "/dev-loop office-hours"
  assert_contains "dev-loop standard ranked-audit example" "$body" "/dev-loop ranked-audit --top 20"
  assert_contains "dev-loop standard setup example" "$body" "/dev-loop setup"
  assert_contains "dev-loop standard Codex entrypoint" "$body" '$dev-loop'
  assert_not_contains "dev-loop does not expose research mode" "$body" "/dev-loop research"
  assert_not_contains "dev-loop parent no status colon command" "$body" "/dev-loop:status"
  assert_not_contains "dev-loop parent no investigate colon command" "$body" "/dev-loop:investigate"
  assert_not_contains "dev-loop parent no office-hours colon command" "$body" "/dev-loop:office-hours"
  assert_not_contains "dev-loop parent no research colon command" "$body" "/dev-loop:research"
  assert_not_contains "dev-loop parent no setup colon command" "$body" "/dev-loop:setup-dev-loop"

  for helper_name in status investigate ranked-audit office-hours research setup-dev-loop; do
    helper="$skill_root/skills/$helper_name/SKILL.md"
    [ -f "$helper" ] || fail "${helper#$ROOT/} missing"

    helper_field="$(read_frontmatter_field "$helper" "user-invocable")"
    assert_eq "$helper_name user-invocable" "$helper_field" "false"

    helper_hint="$(read_frontmatter_field "$helper" "argument-hint")"
    assert_eq "$helper_name argument-hint" "$helper_hint" ""

    helper_body="$(cat "$helper")"
    assert_not_contains "$helper_name no Claude colon command docs" "$helper_body" "/dev-loop:$helper_name"
    assert_not_contains "$helper_name no Codex colon command docs" "$helper_body" '$dev-loop:'"$helper_name"
  done
}

run_dev_loop_office_hours_contract_checks() {
  local skill_root canonical body

  skill_root="$ROOT/skills/dev-loop"
  canonical="$skill_root/skills/office-hours/SKILL.md"

  [ -f "$canonical" ] || fail "${canonical#$ROOT/} missing"

  body="$(cat "$canonical")"

  assert_contains "office-hours uses inventory helper" "$body" 'preflight-inventory.js'
  assert_contains "office-hours documents all-projects input" "$body" '/dev-loop office-hours --all-projects'
  assert_not_contains "office-hours no colon command example" "$body" '/dev-loop:office-hours'
  assert_contains "office-hours documents all-projects helper flag" "$body" '  --all-projects --vault <vault> --limit <n>'
  assert_contains "office-hours documents project repo metadata" "$body" 'project-repos.yaml'
  assert_contains "office-hours documents vault-only cross-project discovery" "$body" 'Cross-project discovery is vault-only'
  assert_contains "office-hours resolves repo after project selection" "$body" 'resolve the selected project repository'
  assert_contains "office-hours documents no remote SSH evidence" "$body" 'Office-hours v1 does not SSH'
  assert_contains "office-hours documents degraded unresolved status" "$body" '`unresolved`'
  assert_contains "office-hours documents degraded ambiguous status" "$body" '`ambiguous`'
  assert_contains "office-hours documents degraded wrong remote status" "$body" '`wrong_remote`'
  assert_contains "office-hours documents degraded host unknown status" "$body" '`host_unknown`'
  assert_contains "office-hours groups cross-project candidates by slug" "$body" 'grouped by `project_slug`'
  assert_contains "office-hours reports selected project slug" "$body" 'record the selected `project_slug`'
  assert_contains "office-hours refreshes memory index" "$body" 'skillwiki memory index'
  assert_contains "office-hours lists memory topics" "$body" 'skillwiki memory topics'
  assert_contains "office-hours reads project index" "$body" 'skillwiki project-index'
  assert_contains "office-hours report path contract" "$body" 'projects/<slug>/requirements/YYYY-MM-DD-office-hours-<topic>.md'
  assert_contains "office-hours no raw mutation rule" "$body" 'Do NOT modify raw transcripts'
  assert_contains "office-hours no automatic promotion rule" "$body" 'Do NOT auto-create planned work'
  assert_contains "office-hours no preflight readiness rule" "$body" 'Do NOT set preflight readiness'
  assert_contains "office-hours no goal lifecycle rule" "$body" 'Do NOT start or manage `/goal`'
  assert_contains "office-hours Claude structured questions" "$body" 'AskUserQuestion'
  assert_contains "office-hours Codex request_user_input mapping" "$body" 'Codex CLI or Codex App | `request_user_input` in Codex Plan mode; numbered conversational fallback in Codex Default mode'
  assert_contains "office-hours Codex live tool probe" "$body" 'Probe the live tool surface before calling a structured question tool'
  assert_contains "office-hours Codex Plan-mode gate" "$body" 'In Codex App/CLI, use `request_user_input` only in Plan mode when the tool is exposed'
  assert_contains "office-hours Codex Default fallback" "$body" 'In Codex Default mode, do not call it; use conversational fallback'
  assert_not_contains "office-hours no stale Codex ask_user_question mapping" "$body" 'Codex CLI or Codex App | `ask_user_question`'
  assert_contains "office-hours Antigravity structured questions" "$body" 'ask_question'
  assert_contains "office-hours conversational fallback" "$body" 'conversational fallback'
  assert_contains "office-hours prompts in main session only" "$body" 'main session only'
  assert_contains "office-hours forbids subagent prompts" "$body" 'Do NOT call structured question tools from subagents'
  assert_contains "office-hours stale implemented recheck" "$body" 'possibly_implemented_without_closure'
  assert_contains "office-hours stale handling remains human-controlled" "$body" 'hygiene-cleanup'
  assert_contains "office-hours optional grill hook" "$body" 'grill-me'
}

run_dev_loop_ranked_audit_contract_checks() {
  local skill_root audit_skill audit_helper office_hours

  skill_root="$ROOT/skills/dev-loop"
  audit_skill="$skill_root/skills/ranked-audit/SKILL.md"
  audit_helper="$skill_root/scripts/ranked-audit.js"
  office_hours="$skill_root/skills/office-hours/SKILL.md"

  [ -f "$audit_helper" ] || fail "${audit_helper#$ROOT/} missing"

  assert_contains "ranked-audit is read-only" "$(cat "$audit_skill")" 'read-only'
  assert_contains "ranked-audit forbids lifecycle mutation" "$(cat "$audit_skill")" 'Do NOT change work-item lifecycle status'
  assert_contains "ranked-audit helper records no writes" "$(cat "$audit_helper")" 'writes_executed: false'
  assert_contains "ranked-audit delivered classification" "$(cat "$audit_helper")" 'delivered-close-candidate'
  assert_contains "ranked-audit active classification" "$(cat "$audit_helper")" 'active-code-work'
  assert_contains "ranked-audit verification classification" "$(cat "$audit_helper")" 'verification-only'
  assert_contains "ranked-audit human classification" "$(cat "$audit_helper")" 'human-gated'
  assert_contains "ranked-audit stale classification" "$(cat "$audit_helper")" 'stale-or-superseded'
  assert_contains "ranked-audit unverifiable classification" "$(cat "$audit_helper")" 'unverifiable'
  assert_contains "office-hours reconciliation input" "$(cat "$office_hours")" '<audit-report> --reconcile'
  assert_contains "office-hours reconciliation asks one at a time" "$(cat "$office_hours")" 'one verdict question at a time'
  assert_contains "office-hours reconciliation final batch approval" "$(cat "$office_hours")" 'final batch approval'
  assert_contains "office-hours reconciliation no early mutation" "$(cat "$office_hours")" 'Do not mutate any work item before final batch approval'
  assert_contains "office-hours reconciliation meta report" "$(cat "$office_hours")" 'meta/YYYY-MM-DD-ranked-audit-reconciliation.md'
  assert_contains "office-hours reconciliation stops ordinary flow" "$(cat "$office_hours")" 'Do not enter the ordinary Refresh'
}

run_dev_loop_investigate_queue_contract_checks() {
  local canonical prompt

  canonical="$(cat "$ROOT/skills/dev-loop/skills/investigate/SKILL.md")"
  prompt="$(cat "$ROOT/skills/dev-loop/skills/dev-loop/SKILL.md")"

  assert_contains "investigate uses disposable schema probe" "$canonical" 'disposable schema-probe candidate'
  assert_contains "investigate documents current-schema raw fallback" "$canonical" 'Current SkillWiki schemas such as 0.9.16 reject `status: proposed`'
  assert_contains "dev-loop summary documents current-schema raw fallback" "$prompt" 'Current SkillWiki schemas such as 0.9.16 reject `status: proposed`'
  assert_not_contains "investigate no durable proposed workdir probe" "$canonical" 'Draft a single candidate non-executing work item in the target project'
}

run_codex_dispatch_contract_checks() {
  local skill canonical_ref
  skill="$(cat "$ROOT/skills/dev-loop/skills/dev-loop/SKILL.md")"
  canonical_ref="$(cat "$ROOT/skills/dev-loop/references/codex-tools.md")"

  [ -f "$ROOT/skills/dev-loop/references/codex-tools.md" ] ||
    fail "skills/dev-loop/references/codex-tools.md missing"

  assert_not_contains "dev-loop SKILL Codex spawn argument" "$skill" 'spawn_agent(agent_name='
  assert_not_contains "dev-loop codex-tools Codex spawn argument" "$canonical_ref" 'spawn_agent(agent_name='
  assert_contains "dev-loop SKILL Codex task_name example" "$skill" 'spawn_agent(task_name="doctor-worker"'
  assert_contains "dev-loop codex-tools task_name mapping" "$canonical_ref" 'task_name'
  assert_contains "dev-loop SKILL instruction-level dispatch wording" "$skill" 'instruction-level dispatch'
  assert_contains "dev-loop codex-tools custom agent TOML location" "$canonical_ref" '.codex/agents/'
  assert_contains "Codex discovery uses supported installer" "$canonical_ref" 'codex plugin add dev-loop@karlorz-agent-skills --json'
  assert_contains "Codex drift requires new session" "$canonical_ref" 'Start a new Codex chat or CLI session'
  assert_not_contains "Codex guidance never deletes sessions" "$canonical_ref" 'rm -rf ~/.codex/sessions'
  assert_not_contains "Codex guidance never recommends reload-plugins" "$canonical_ref" '/reload-plugins'
  assert_not_contains "Codex guidance never recommends cache helper" "$canonical_ref" 'sync-plugin-cache.sh'
}

assert_json_array_contains() {
  local label="$1" file="$2" jq_filter="$3" expected="$4"
  if ! jq -e --arg expected "$expected" "$jq_filter | index(\$expected) != null" "$file" >/dev/null; then
    fail "$label: missing '$expected'"
  fi
}

run_model_routing_contract_checks() {
  local prompt
  prompt="$(cat "$ROOT/skills/dev-loop/skills/dev-loop/SKILL.md")"

  assert_contains "proj-decide inherits parent model at dispatch" "$prompt" \
    'subagent_type: "skillwiki:proj-decide", model: "inherit"'
  assert_not_contains "proj-decide is not pinned to sonnet" "$prompt" \
    'subagent_type: "skillwiki:proj-decide", model: "sonnet"'
  assert_contains "decision routing policy is explicit" "$prompt" \
    'Planning and decision agents inherit the invoking parent model'
  assert_contains "mechanical maintenance stays on sonnet" "$prompt" \
    'wiki-lint, wiki-audit, wiki-crystallize, and proj-distill remain on `sonnet`'
}

run_dev_loop_metadata_contract_checks() {
  local skill_root skill_version claude_manifest codex_manifest marketplace
  local claude_description codex_description marketplace_description
  local setup_source setup_mirror

  skill_root="$ROOT/skills/dev-loop"
  claude_manifest="$skill_root/.claude-plugin/plugin.json"
  codex_manifest="$skill_root/.codex-plugin/plugin.json"
  marketplace="$ROOT/.claude-plugin/marketplace.json"
  skill_version="$(read_json_version "$claude_manifest")"

  assert_eq "dev-loop Claude manifest version" "$(read_json_version "$claude_manifest")" "$skill_version"
  assert_eq "dev-loop Codex manifest version" "$(read_json_version "$codex_manifest")" "$skill_version"
  assert_eq "dev-loop marketplace version" "$(read_market_version "$marketplace" dev-loop)" "$skill_version"

  claude_description="$(jq -r '.description' "$claude_manifest")"
  codex_description="$(jq -r '.description' "$codex_manifest")"
  marketplace_description="$(jq -r '.plugins[] | select(.name == "dev-loop") | .description' "$marketplace")"

  # Descriptions are stable prose: no v<semver>: release markers anywhere.
  assert_no_release_markers "dev-loop SKILL.md description" "$(read_frontmatter_field "$skill_root/skills/dev-loop/SKILL.md" description)"
  assert_no_release_markers "dev-loop Claude manifest description" "$claude_description"
  assert_no_release_markers "dev-loop Codex manifest description" "$codex_description"
  assert_no_release_markers "dev-loop marketplace description" "$marketplace_description"
  assert_eq "dev-loop Claude/Codex release headline" "$claude_description" "$codex_description"
  assert_eq "dev-loop Claude/marketplace release headline" "$claude_description" "$marketplace_description"

  assert_contains "dev-loop Claude manifest mentions prep mode" "$claude_description" "preflight prep"
  assert_contains "dev-loop Codex manifest mentions prep mode" "$codex_description" "preflight prep"
  assert_contains "dev-loop marketplace mentions prep mode" "$marketplace_description" "preflight prep"

  [ -f "$skill_root/CHANGELOG.md" ] || fail "skills/dev-loop/CHANGELOG.md missing"
  assert_contains "dev-loop CHANGELOG current version entry" "$(cat "$skill_root/CHANGELOG.md")" "## [$skill_version]"

  assert_json_array_contains "dev-loop Claude manifest prep keyword" "$claude_manifest" ".keywords" "prep"
  assert_json_array_contains "dev-loop Claude manifest preflight keyword" "$claude_manifest" ".keywords" "preflight"
  assert_json_array_contains "dev-loop Codex manifest prep keyword" "$codex_manifest" ".keywords" "prep"
  assert_json_array_contains "dev-loop Codex manifest preflight keyword" "$codex_manifest" ".keywords" "preflight"
  assert_json_array_contains "dev-loop marketplace prep keyword" "$marketplace" '.plugins[] | select(.name == "dev-loop") | .keywords' "prep"
  assert_json_array_contains "dev-loop marketplace preflight keyword" "$marketplace" '.plugins[] | select(.name == "dev-loop") | .keywords' "preflight"

  setup_mirror="$skill_root/skills/setup-dev-loop/SKILL.md"
  [ -f "$setup_mirror" ] || fail "${setup_mirror#$ROOT/} missing setup-dev-loop skill"
}

run_agent_plugin_porter_release_workflow_contract_checks() {
  local skill_root skill_body version

  skill_root="$ROOT/skills/agent-plugin-porter"
  skill_body="$(cat "$skill_root/skills/agent-plugin-porter/SKILL.md")"
  version="$(read_json_version "$skill_root/.claude-plugin/plugin.json")"

  assert_contains "agent-plugin-porter SKILL.md release workflow heading" "$skill_body" "## GitHub Release Workflow"
  assert_contains "agent-plugin-porter SKILL.md contents permission" "$skill_body" "contents: write"
  assert_contains "agent-plugin-porter SKILL.md oidc permission" "$skill_body" "id-token: write"
  assert_contains "agent-plugin-porter SKILL.md GitHub token" "$skill_body" 'GH_TOKEN: ${{ github.token }}'
  assert_contains "agent-plugin-porter SKILL.md idempotent release check" "$skill_body" 'gh release view "$GITHUB_REF_NAME"'
  assert_contains "agent-plugin-porter SKILL.md release create" "$skill_body" 'gh release create "$GITHUB_REF_NAME" --generate-notes --title "$GITHUB_REF_NAME"'
  assert_contains "agent-plugin-porter SKILL.md missing release remediation" "$skill_body" 'gh release create vX.Y.Z --repo <owner>/<repo> --title "vX.Y.Z" --generate-notes'
  assert_contains "agent-plugin-porter current version" "$version" "0.2.1"
}

run_deep_research_freshness_contract_checks() {
  local skill_root skill_body agent agent_body vault_pipeline

  skill_root="$ROOT/skills/deep-research"
  skill_body="$(cat "$skill_root/skills/deep-research/SKILL.md")"
  agent="$skill_root/agents/deep-research.md"
  [ -f "$agent" ] || fail "${agent#$ROOT/} missing"
  agent_body="$(cat "$agent")"
  vault_pipeline="$(cat "$skill_root/references/vault-pipeline.md")"

  assert_contains "deep-research source triage" "$skill_body" "Phase 1.5: Source Triage"
  assert_contains "deep-research grok-search freshness" "$skill_body" "grok-search"
  assert_contains "deep-research freshness status section" "$skill_body" "Freshness & Verification Status"
  assert_contains "deep-research key claims table" "$skill_body" "| Claim | Status | Source route | Notes |"
  assert_contains "deep-research local inline triage" "$skill_body" "local triage inline"
  assert_contains "deep-research publisher capability gate" "$vault_pipeline" 'skillwiki page publish --help'
  assert_contains "deep-research transactional publisher" "$vault_pipeline" 'skillwiki page publish'
  assert_contains "deep-research unpublished draft" "$vault_pipeline" 'outside the vault'
  assert_not_contains "deep-research old direct publish sequence" "$vault_pipeline" 'write the typed page, validate it, update index.md, then log.md'
  assert_contains "deep-research skill delegates publisher" "$skill_body" 'page publish'

  assert_contains "deep-research agent reads canonical skill" "$agent_body" 'skills/deep-research/SKILL.md'
  assert_contains "deep-research agent fail closed" "$agent_body" 'do not invent a shorter'
  assert_not_contains "deep-research agent former twin recipe removed" "$agent_body" 'Phase 1.5: Source Triage'
  assert_not_contains "deep-research agent no mandatory web search" "$agent_body" "always spawn at least 1"
}

run_deep_research_dev_metadata_contract_checks() {
  local skill_root claude_manifest codex_manifest marketplace
  local version claude_description codex_description marketplace_description
  local marketplace_count marketplace_source

  skill_root="$ROOT/skills/deep-research-dev"
  claude_manifest="$skill_root/.claude-plugin/plugin.json"
  codex_manifest="$skill_root/.codex-plugin/plugin.json"
  marketplace="$ROOT/.claude-plugin/marketplace.json"

  [ -f "$claude_manifest" ] || fail "deep-research-dev Claude manifest missing"
  [ -f "$codex_manifest" ] || fail "deep-research-dev Codex manifest missing"
  version="$(read_json_version "$claude_manifest")"
  assert_eq "deep-research-dev Claude manifest name" "$(jq -r '.name' "$claude_manifest")" "deep-research-dev"
  assert_eq "deep-research-dev Codex manifest name" "$(jq -r '.name' "$codex_manifest")" "deep-research-dev"
  assert_eq "deep-research-dev Codex manifest version" "$(read_json_version "$codex_manifest")" "$version"

  marketplace_count="$(jq -r '[.plugins[] | select(.name == "deep-research-dev")] | length' "$marketplace")"
  assert_eq "deep-research-dev root marketplace entry count" "$marketplace_count" "1"
  marketplace_source="$(jq -r '.plugins[] | select(.name == "deep-research-dev") | .source' "$marketplace")"
  assert_eq "deep-research-dev root marketplace source" "$marketplace_source" "./skills/deep-research-dev"
  assert_eq "deep-research-dev marketplace version" "$(read_market_version "$marketplace" deep-research-dev)" "$version"

  claude_description="$(jq -r '.description' "$claude_manifest")"
  codex_description="$(jq -r '.description' "$codex_manifest")"
  marketplace_description="$(jq -r '.plugins[] | select(.name == "deep-research-dev") | .description' "$marketplace")"
  assert_eq "deep-research-dev Claude/Codex description" "$claude_description" "$codex_description"
  assert_eq "deep-research-dev marketplace/Claude description" "$marketplace_description" "$claude_description"
  assert_contains "deep-research-dev prerelease version" "$version" "-beta."
  assert_contains "deep-research-dev experimental description" "$claude_description" "Experimental prerelease"
  assert_contains "deep-research-dev non-production description" "$claude_description" "Not for production use."

  [ -f "$skill_root/CHANGELOG.md" ] || fail "skills/deep-research-dev/CHANGELOG.md missing"
  assert_contains "deep-research-dev CHANGELOG current version entry" "$(cat "$skill_root/CHANGELOG.md")" "## [$version]"
  assert_contains "deep-research-dev README marketplace installer" "$(cat "$skill_root/README.md")" \
    "codex plugin add deep-research-dev@karlorz-agent-skills --json"
  assert_contains "deep-research-dev README Claude marketplace installer" "$(cat "$skill_root/README.md")" \
    "claude plugin install deep-research-dev@karlorz-agent-skills"
  assert_json_array_contains "deep-research-dev marketplace experimental keyword" "$marketplace" \
    '.plugins[] | select(.name == "deep-research-dev") | .keywords' "experimental"
  assert_json_array_contains "deep-research-dev marketplace prerelease keyword" "$marketplace" \
    '.plugins[] | select(.name == "deep-research-dev") | .keywords' "prerelease"
  assert_json_array_contains "deep-research-dev marketplace evaluation keyword" "$marketplace" \
    '.plugins[] | select(.name == "deep-research-dev") | .keywords' "evaluation"
}

run_deep_research_dev_generated_report_checks() {
  local skill_root

  skill_root="$ROOT/skills/deep-research-dev"
  python3 "$skill_root/scripts/test-research-contract.py"
  python3 "$skill_root/scripts/test-report-presentation-template.py"
  python3 "$skill_root/scripts/test-lint-report.py"
  python3 "$skill_root/scripts/test-capture-session-provenance.py"
  bash "$skill_root/scripts/test-smoke-ephemeral.sh"
}

run_skill_frontmatter_contract_checks() {
  while IFS= read -r skill; do
    validate_skill_frontmatter "$ROOT/$skill"
  done < <(
    cd "$ROOT" && find skills -maxdepth 4 -type f -name SKILL.md \
      -not -path '*/skills/*' \
      -print | sort
  )
}

run_plugin_version_sync_contract_checks() {
  local name version source root claude_manifest codex_manifest cursor_manifest

  while IFS=$'\t' read -r name version source; do
    root="$ROOT/${source#./}"
    claude_manifest="$root/.claude-plugin/plugin.json"
    codex_manifest="$root/.codex-plugin/plugin.json"
    cursor_manifest="$root/.cursor-plugin/plugin.json"

    [ -d "$root" ] || fail "$name source directory missing: $source"
    [ -f "$claude_manifest" ] || fail "$name missing Claude plugin manifest"

    assert_eq "$name Claude manifest name" "$(jq -r '.name' "$claude_manifest")" "$name"
    assert_eq "$name Claude manifest version" "$(read_json_version "$claude_manifest")" "$version"

    if [ -f "$codex_manifest" ]; then
      assert_eq "$name Codex manifest name" "$(jq -r '.name' "$codex_manifest")" "$name"
      assert_eq "$name Codex manifest version" "$(read_json_version "$codex_manifest")" "$version"
    fi
    if [ -f "$cursor_manifest" ]; then
      assert_eq "$name Cursor manifest name" "$(jq -r '.name' "$cursor_manifest")" "$name"
      assert_eq "$name Cursor manifest version" "$(read_json_version "$cursor_manifest")" "$version"
    fi
  done < <(
    jq -r '.plugins[] | select(.source | startswith("./skills/")) | [.name, .version, .source] | @tsv' \
      "$ROOT/.claude-plugin/marketplace.json" | sort
  )
}

assert_no_release_markers() {
  local label="$1" description="$2"

  # Descriptions are stable prose and must NEVER carry v<semver>: release
  # markers; release notes live in skills/<skill>/CHANGELOG.md instead.
  local marker
  marker="$(
    python3 - "$description" <<'PY'
import re
import sys

description = sys.argv[1]
markers = re.findall(r"\bv([0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.]+)?):", description)
if markers:
    print(markers[0])
PY
  )"
  [ -z "$marker" ] ||
    fail "$label: unexpected v<semver>: release marker 'v$marker:' in description"
}

run_plugin_metadata_contract_checks() {
  local marketplace="$ROOT/.claude-plugin/marketplace.json"
  local duplicate_names duplicate_sources
  local name version source root claude_manifest codex_manifest
  local marketplace_description claude_description codex_description
  local config_example

  duplicate_names="$(jq -r '.plugins[] | .name' "$marketplace" | sort | uniq -d)"
  [ -z "$duplicate_names" ] || fail "duplicate marketplace name: $duplicate_names"

  duplicate_sources="$(jq -r '.plugins[] | .source' "$marketplace" | sort | uniq -d)"
  [ -z "$duplicate_sources" ] || fail "duplicate marketplace source: $duplicate_sources"

  while IFS=$'\t' read -r name version source marketplace_description; do
    root="$ROOT/${source#./}"
    claude_manifest="$root/.claude-plugin/plugin.json"
    codex_manifest="$root/.codex-plugin/plugin.json"

    [ -d "$root" ] || fail "marketplace source directory missing: $source"
    [ -f "$claude_manifest" ] || fail "$name marketplace source missing Claude manifest"

    assert_eq "$name marketplace/Claude name" "$(jq -r '.name' "$claude_manifest")" "$name"
    assert_eq "$name marketplace/Claude version" "$(read_json_version "$claude_manifest")" "$version"
    claude_description="$(jq -r '.description // empty' "$claude_manifest")"
    assert_no_release_markers "$name marketplace" "$marketplace_description"
    assert_no_release_markers "$name Claude manifest" "$claude_description"

    if [ -f "$codex_manifest" ]; then
      assert_eq "$name Codex/Claude name" "$(jq -r '.name' "$codex_manifest")" "$name"
      assert_eq "$name Codex/Claude version" "$(read_json_version "$codex_manifest")" "$version"
      codex_description="$(jq -r '.description // empty' "$codex_manifest")"
      assert_no_release_markers "$name Codex manifest" "$codex_description"
    fi
  done < <(
    jq -r '.plugins[] | [.name, .version, .source, (.description // "")] | @tsv' "$marketplace" | sort
  )

  while IFS= read -r root; do
    name="$(jq -r '.name' "$root/.claude-plugin/plugin.json")"
    version="$(read_json_version "$root/.claude-plugin/plugin.json")"
    claude_description="$(jq -r '.description // empty' "$root/.claude-plugin/plugin.json")"
    assert_no_release_markers "$name Claude manifest" "$claude_description"
    if [ -f "$root/.codex-plugin/plugin.json" ]; then
      codex_description="$(jq -r '.description // empty' "$root/.codex-plugin/plugin.json")"
      assert_no_release_markers "$name Codex manifest" "$codex_description"
    fi
  done < <(
    find "$ROOT/skills" -mindepth 3 -maxdepth 3 -type f \
      -path '*/.claude-plugin/plugin.json' -print0 |
      xargs -0 -n1 dirname |
      xargs -n1 dirname |
      sort
  )

  config_example="$ROOT/.claude/dev-loop.config.example.md"
  assert_contains "example nested skill source glob" "$(cat "$config_example")" "skills/*/skills/*/SKILL.md"
  assert_contains "example per-plugin manifest count" "$(cat "$config_example")" "manifests_count: 3"
  assert_not_contains "example does not version SKILL.md" "$(cat "$config_example")" "version bump touches SKILL.md"
}

run_marketplace_inventory_contract_checks() {
  local root name source count version marketplace_version

  while IFS= read -r root; do
    name="$(jq -r '.name' "$root/.claude-plugin/plugin.json")"
    version="$(read_json_version "$root/.claude-plugin/plugin.json")"
    source="./skills/${root##*/}"

    count="$(
      jq -r --arg name "$name" '[.plugins[] | select(.name == $name)] | length' \
        "$ROOT/.claude-plugin/marketplace.json"
    )"
    assert_eq "$name root marketplace entry count" "$count" "1"

    assert_eq "$name root marketplace source" "$(
      jq -r --arg name "$name" '.plugins[] | select(.name == $name) | .source' \
        "$ROOT/.claude-plugin/marketplace.json"
    )" "$source"

    marketplace_version="$(read_market_version "$ROOT/.claude-plugin/marketplace.json" "$name")"
    assert_eq "$name root marketplace version" "$marketplace_version" "$version"
  done < <(
    find "$ROOT/skills" -mindepth 3 -maxdepth 3 -type f \
      -path '*/.claude-plugin/plugin.json' -print0 |
      xargs -0 -n1 dirname |
      xargs -n1 dirname |
      sort
  )
}

run_cursor_marketplace_inventory_contract_checks() {
  local marketplace="$ROOT/.cursor-plugin/marketplace.json"
  local name source root manifest

  [ -f "$marketplace" ] || fail ".cursor-plugin/marketplace.json missing"
  assert_eq "Cursor marketplace name" "$(jq -r '.name' "$marketplace")" "karlorz-agent-skills"

  while IFS=$'\t' read -r name source; do
    root="$ROOT/$source"
    manifest="$root/.cursor-plugin/plugin.json"
    [ -d "$root" ] || fail "$name Cursor marketplace source directory missing: $source"
    [ -f "$manifest" ] || fail "$name Cursor marketplace source missing .cursor-plugin/plugin.json"
    assert_eq "$name Cursor manifest name" "$(jq -r '.name' "$manifest")" "$name"
  done < <(jq -r '.plugins[] | [.name, .source] | @tsv' "$marketplace" | sort)
}

run_plugin_manifest_contract_checks() {
  local manifest rel root skills_path type

  while IFS= read -r manifest; do
    rel="${manifest#$ROOT/}"
    type="$(jq -r '.skills | type' "$manifest")"
    assert_eq "$rel skills field type" "$type" "string"
  done < <(
    find "$ROOT/skills" -maxdepth 3 -type f \
      \( -path '*/.codex-plugin/plugin.json' -o -path '*/.claude-plugin/plugin.json' -o -path '*/.cursor-plugin/plugin.json' \) \
      -print | sort
  )

  while IFS= read -r root; do
    for kind in .claude-plugin .codex-plugin .cursor-plugin; do
      manifest="$root/$kind/plugin.json"
      rel="${manifest#$ROOT/}"
      [ -f "$manifest" ] || continue
      skills_path="$(jq -r '.skills // empty' "$manifest")"
      assert_eq "$rel skills path" "$skills_path" "./skills/"
    done
  done < <(active_plugin_roots)
}

run_codex_skill_mirror_contract_checks() {
  local root
  # Nested-only contract: ship skills under skills/<name>/SKILL.md only.
  # Root-level SKILL.md causes Grok to register duplicate slash commands.
  while IFS= read -r root; do
    if [ -f "$root/SKILL.md" ]; then
      fail "${root#$ROOT/}/SKILL.md must not exist (nested-only layout)"
    fi
    if ! find "$root/skills" -mindepth 2 -maxdepth 2 -type f -name SKILL.md 2>/dev/null | grep -q .; then
      fail "${root#$ROOT/}/skills/*/SKILL.md missing"
    fi
  done < <(active_plugin_roots)
}

run_bump_version_checks
run_bump_version_changelog_checks
run_doctor_prompt_contract_checks
run_sync_script_contract_checks
run_simplify_skill_contract_checks
run_grill_me_skill_contract_checks
run_brainstorming_skill_contract_checks
run_domain_modeling_skill_contract_checks
run_grill_with_docs_skill_contract_checks
run_playwright_cli_skill_contract_checks
run_simplify_worker_adapter_contract_checks
run_sdd_execute_worker_adapter_contract_checks
run_dev_loop_dependency_contract_checks
run_dev_loop_prep_prompt_contract_checks
run_dev_loop_status_companion_contract_checks
run_dev_loop_command_surface_contract_checks
run_dev_loop_office_hours_contract_checks
run_dev_loop_ranked_audit_contract_checks
run_dev_loop_investigate_queue_contract_checks
run_codex_dispatch_contract_checks
run_dev_loop_metadata_contract_checks
run_model_routing_contract_checks
run_agent_plugin_porter_release_workflow_contract_checks
run_deep_research_freshness_contract_checks
run_deep_research_dev_metadata_contract_checks
run_deep_research_dev_generated_report_checks
run_skill_frontmatter_contract_checks
run_plugin_metadata_contract_checks
run_marketplace_inventory_contract_checks
run_cursor_marketplace_inventory_contract_checks
run_plugin_version_sync_contract_checks
run_plugin_manifest_contract_checks
run_codex_skill_mirror_contract_checks

run_ci_workflow_contract_checks() {
  local ci_workflow="$ROOT/.github/workflows/ci.yml"
  [ -f "$ci_workflow" ] || fail ".github/workflows/ci.yml missing"

  assert_contains "CI runs grok-search plugin test" "$(cat "$ci_workflow")" "bash scripts/test-grok-search-plugin.sh"
  assert_contains "CI runs approval-desk-mcp plugin test" "$(cat "$ci_workflow")" \
    "bash scripts/test-approval-desk-mcp-plugin.sh"
  assert_contains "CI runs brainstorming visual companion smoke test" "$(cat "$ci_workflow")" \
    "bash skills/brainstorming/scripts/test-visual-companion.sh"
}
run_ci_workflow_contract_checks
python3 "$ROOT/scripts/test-web-connector-packages.py"

node "$ROOT/scripts/check-plugin-release-drift.js" --repo "$ROOT" --skill dev-loop
bash "$ROOT/scripts/test-plugin-release-drift.sh"
bash "$ROOT/scripts/test-dev-loop-config-schema.sh"
bash "$ROOT/scripts/test-dev-loop-workflow-profile.sh"
bash "$ROOT/scripts/test-dev-loop-isolation-landing.sh"
bash "$ROOT/scripts/test-dev-loop-write-preflight.sh"
bash "$ROOT/scripts/test-dev-loop-verification-dispatch.sh"
bash "$ROOT/scripts/test-dev-loop-config-lint.sh"
bash "$ROOT/scripts/test-dev-loop-status.sh"
bash "$ROOT/scripts/test-dev-loop-config-migrate.sh"
bash "$ROOT/scripts/test-dev-loop-dashboard.sh"
bash "$ROOT/scripts/test-dev-loop-ranked-audit.sh"
bash "$ROOT/scripts/test-design-guide-usage.sh"

printf 'test-dev-loop-release-tooling: ok\n'
