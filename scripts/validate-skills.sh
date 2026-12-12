#!/usr/bin/env sh
# Validates SKILL.md files:
#   1. Every skills/<dir>/ contains a SKILL.md.
#   2. Every SKILL.md begins with YAML frontmatter containing `name:` and `description:`.
#   3. `name:` matches the directory name.
#   4. Canonical-home canaries: if a canary string appears anywhere in skills/*/SKILL.md
#      it MUST be in its declared owner. Missing entirely is OK (warns) — that just
#      means the canonical owner's body hasn't been written yet.
#   5. Agent manifest: every skill named in manifests/agent-contexts.json resolves
#      to an existing skills/<name>/SKILL.md.
#
#   6. Public-leak denylist over every tracked file.
#   7. Bounded reads: no skill file shows `fianu api <inventory route> --paginate`
#      (assets, notes, releases). Filter, count or read one page instead.
#
# Exits non-zero on any violation.
#
#   sh scripts/validate-skills.sh --leaks FILE...   runs only the leak denylist,
#                                                   over FILE (e.g. a PR body)

set -eu

# Internal references (check 6). Kept here so --leaks can use it alone.
LEAKS='\.\./(core|fianu-cloud|controllers|entities-as-code|official-controls|fianu-plugins|documentation|controls|ui-fianu)\b'
LEAKS="$LEAKS|arn:aws:|svc\.cluster\.local|docs/superpowers|\bui-fianu/"
LEAKS="$LEAKS|\bfianu-(dev|qa|prod|cloud)\b|\b(dictator|onboarder|fior)\b"
LEAKS="$LEAKS|\b(pkg|external|server|cmd|internal)/[A-Za-z0-9_./-]*\.go\b"
if [ "${1:-}" = "--leaks" ]; then
    shift
    if grep -nIE -- "$LEAKS" "$@"; then
        echo "FAIL: internal references in $*" >&2
        exit 1
    fi
    exit 0
fi

REPO_ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$REPO_ROOT"

FAIL=0

# Each canary line below is "<canary string><TAB><expected owner skill>". The
# script fails if the canary appears in a SKILL.md outside its expected owner.
# If the canary does not appear anywhere, that's a warning (the owner's body is
# still a stub). TAB delimiter is required because some canaries contain pipes.
CANARIES="$(printf '%s\t%s\n' \
    'config.resolved_approvers' 'working-with-tickets' \
    'bot|fianu-agent'           'working-with-tickets' \
    'GET /pods/entities'        'working-with-llm-context-rules' \
    'import rego.v1'            'writing-rego-rules' \
    '/evidence/submit/'         'working-with-attestations' \
    '/assets/releases/'         'working-with-release-gating' \
    'recomputeStatus'           'working-with-indexes' \
    '.(list_string)'            'writing-cel-expressions' \
    '/notes/:uuid/findings'     'working-with-findings-and-violations' \
    '/evidence/assets/by-series' 'working-with-asset-series' \
    'series_catalog'            'working-with-asset-series' \
    'attestations/export'       'working-with-asset-series' \
    'attestations/snapshot'     'working-with-asset-series' \
    'policy.evaluation.logs'    'working-with-attestations' \
    'record_violation'          'working-with-findings-and-violations' \
)"

# --- Check 1+2+3: frontmatter ---
if [ ! -d skills ]; then
    echo "FAIL: skills/ directory does not exist" >&2
    exit 1
fi

skill_dirs="$(find skills -mindepth 1 -maxdepth 1 -type d | sort)"
if [ -z "$skill_dirs" ]; then
    echo "FAIL: skills/ contains no skill directories" >&2
    exit 1
fi

# Iterate via for-loop (not pipeline) so FAIL=1 stays in the parent shell.
# Skill directory names are kebab-case with no whitespace, so word-splitting is safe.
for dir in $skill_dirs; do
    name="$(basename "$dir")"
    skill="$dir/SKILL.md"

    if [ ! -f "$skill" ]; then
        echo "FAIL: missing $skill" >&2
        FAIL=1
        continue
    fi

    # Frontmatter must be the first line and be `---`.
    if ! head -n 1 "$skill" | grep -qx -- "---"; then
        echo "FAIL: $skill missing YAML frontmatter (must start with ---)" >&2
        FAIL=1
        continue
    fi

    declared="$(head -n 10 "$skill" | sed -n 's/^name: *//p' | head -n 1)"
    if [ -z "$declared" ]; then
        echo "FAIL: $skill missing 'name:' in frontmatter" >&2
        FAIL=1
        continue
    fi
    if [ "$declared" != "$name" ]; then
        echo "FAIL: $skill declares name=$declared but directory is $name" >&2
        FAIL=1
    fi

    desc="$(head -n 10 "$skill" | sed -n 's/^description: *//p' | head -n 1)"
    if [ -z "$desc" ]; then
        echo "FAIL: $skill missing or empty 'description:' in frontmatter" >&2
        FAIL=1
    fi

    # Size limits: a long skill or description costs every agent that loads it.
    lines="$(awk 'END { print NR }' "$skill")" # counts a last line with no newline
    if [ "$lines" -gt 500 ]; then
        echo "FAIL: $skill is $lines lines (limit 500); move detail into references/" >&2
        FAIL=1
    fi
    # The value is read from one line, so it must be on one line to be measured.
    case "$desc" in
        '>'*|'|'*) echo "FAIL: $skill description must be on one line, not a block scalar" >&2; FAIL=1 ;;
        '"'*) case "$desc" in ?*'"') ;; *) echo "FAIL: $skill description must be on one line" >&2; FAIL=1 ;; esac ;;
    esac
    # Characters, not bytes, in any locale: drop UTF-8 continuation bytes, count the rest.
    chars="$(printf %s "$desc" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' ')"
    if [ "$chars" -gt 1024 ]; then
        echo "FAIL: $skill description is $chars characters (limit 1024)" >&2
        FAIL=1
    fi
    # Emphasis words outside code fences: a warning, never a failure.
    loud="$(awk '/^```/ {f=!f; next} !f' "$skill" | grep -cwE 'CRITICAL|MUST|NEVER|ALWAYS|IMPORTANT' || true)"
    if [ "$loud" -gt 0 ]; then
        echo "WARN: $skill: $loud lines use CRITICAL/MUST/NEVER/ALWAYS/IMPORTANT; say why instead of shouting" >&2
    fi
done

# --- Check 4: canary strings ---
# Canaries are scanned in SKILL.md BODIES only — everything after the closing
# `---` of the YAML frontmatter. Descriptions in frontmatter are load-trigger
# text and naturally reference canonical keywords; only the body content
# carries the canonical-home obligation.
#
# TAB-separated; use printf to declare the separator portably.
TAB="$(printf '\t')"
echo "$CANARIES" | while IFS="$TAB" read -r canary owner; do
    [ -z "$canary" ] && continue

    # Build a list of SKILL.md files whose BODY contains the canary.
    hits=""
    for d in $skill_dirs; do
        s="$d/SKILL.md"
        [ -f "$s" ] || continue
        # Body = everything after the second `---` line, with generated
        # facts regions stripped first — a region can legitimately list a
        # canonical-home term (e.g. a Rego builtin) without restating it.
        # One non-greedy, name-matched strip: a greedy `.*` would delete
        # everything between two regions sharing a line (prose included),
        # and an unmatched opening marker could never pair up to delete past
        # it, so nothing after it would be hidden either.
        body="$(awk 'NR>1 && /^---$/ {found=1; next} found' "$s" \
            | perl -0pe 's/<!-- facts:([a-z0-9-]+) -->.*?<!-- \/facts:\1 -->//gs')"
        if printf '%s' "$body" | grep -qF -- "$canary"; then
            hits="$hits $s"
        fi
    done

    if [ -z "$hits" ]; then
        echo "WARN: canary '$canary' not found in any SKILL.md body (expected owner: $owner)" >&2
        continue
    fi

    for h in $hits; do
        dir="$(basename "$(dirname "$h")")"
        if [ "$dir" != "$owner" ]; then
            echo "FAIL: canary '$canary' appears in skills/$dir/SKILL.md body but canonical home is skills/$owner/SKILL.md" >&2
            echo "_FAIL_" > /tmp/validate-skills.fail
        fi
    done
done

if [ -f /tmp/validate-skills.fail ]; then
    rm -f /tmp/validate-skills.fail
    FAIL=1
fi

# --- Check 5: agent manifest resolves ---
# Every skill named in the agent manifest must map to an existing SKILL.md.
# Value lines are bare quoted strings (optionally comma-terminated); key lines
# end with ": [" and are excluded by the trailing anchor. Names are kebab-case
# with no whitespace, so word-splitting the result is safe.
MANIFEST="manifests/agent-contexts.json"
if [ -f "$MANIFEST" ]; then
    manifest_names="$(sed -n 's/^[[:space:]]*"\([a-z0-9-]*\)"[,]*[[:space:]]*$/\1/p' "$MANIFEST")"
    for mname in $manifest_names; do
        if [ ! -f "skills/$mname/SKILL.md" ]; then
            echo "FAIL: $MANIFEST references '$mname' but skills/$mname/SKILL.md does not exist" >&2
            FAIL=1
        fi
    done
fi

# --- Check 6: public-repo leak denylist ---
# This repo is public. Nothing in it may point at Fianu-internal repos, internal
# roles, cloud accounts, cluster hostnames, or backend source files. Maintainer
# provenance for these skills lives in the private fianulabs/skills repo.
# Scans every tracked file except this script (which has to spell the patterns)
# and the vendored provider docs (copied verbatim from the public provider repo;
# fix leaks there, then re-sync).
if git rev-parse --git-dir >/dev/null 2>&1; then
    files="$(git ls-files | grep -vE '^scripts/validate-skills\.sh$|/references/provider-docs/')"
else
    files="$(find . -type f ! -path './.git/*' ! -path './scripts/validate-skills.sh' ! -path '*/references/provider-docs/*')"
fi
# shellcheck disable=SC2086 # tracked paths contain no whitespace
leak_hits="$(printf '%s\n' $files | xargs grep -nIE -- "$LEAKS" 2>/dev/null || true)"
if [ -n "$leak_hits" ]; then
    echo "FAIL: internal references in the public repo:" >&2
    printf '%s\n' "$leak_hits" >&2
    FAIL=1
fi

# --- Check 7: bounded reads ---
# An inventory route grows with the tenant: assets, notes and releases. A skill
# that follows its pages to the end puts every row in the model's context. So
# no skill file may show `fianu api <inventory route> ... --paginate`. A work
# queue (tickets) may. The vendored provider docs are not ours to change.
# Only the command itself counts, so a note after it ("never add --paginate")
# does not fail the check. The command ends where the shell ends it: at a
# backtick, a pipe, a semicolon, a comment (a # after a space) or a lone or
# double ampersand. A quoted argument (a --jq filter with a pipe) and a # or
# an & inside a word (a query string) stay part of the command.
INVENTORY='(assets|assets/summaries|releases|notes|evidence/notes)'
ARGS="([^\`'\"|;#& ]|[^\`'\"|;#& ]#|&[^\`'\"|;#& ]| |'[^']*'|\"[^\"]*\")*"
# The endpoint can be quoted, as a shell needs for a query string.
ROUTE="/?(api/)?$INVENTORY"
QUOTED="'$ROUTE(\\?[^']*)?'( $ARGS)?|\"$ROUTE(\\?[^\"]*)?\"( $ARGS)?"
calls="$(grep -rnoE --include='*.md' "fianu api +($ROUTE([ ?]$ARGS)?|$QUOTED)" skills 2>/dev/null \
    | grep -v '/references/provider-docs/' || true)"
paged="$(printf '%s\n' "$calls" | grep -e '--paginate' || true)"
if [ -n "$paged" ]; then
    echo "FAIL: --paginate on an inventory route. Filter the read, ask for a count, or read one page:" >&2
    printf '%s\n' "$paged" >&2
    FAIL=1
fi
# A field (-f, -F) or --input makes the CLI send a POST unless -X names the
# method: on an inventory route that is the create route, not a read. A read
# with fields says -X GET, or puts them in the query string. A call that
# names a method chose it. Quoted text (a --jq filter) is not a flag.
posted="$(printf '%s\n' "$calls" \
    | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" \
    | grep -E ' (-f|-F|--raw-field|--field|--input)( |=)' \
    | grep -vE ' (-X ?=?|--request[ =])[A-Za-z]' || true)"
if [ -n "$posted" ]; then
    echo "FAIL: a field on an inventory route sends a POST. Add -X GET, or put the fields in the query string:" >&2
    printf '%s\n' "$posted" >&2
    FAIL=1
fi

if [ "$FAIL" -eq 0 ]; then
    echo "validate-skills: OK"
fi
exit "$FAIL"
