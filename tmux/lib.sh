# Shared by the tmux fzf popups (pane-picker.sh, window-picker.sh,
# projects.sh). Sourced, not run; the script sourcing it sets $self.

# Git branch and status of a repo, shown like starship's defaults:
# magenta branch, then a red [=$✘»!+?⇡] badge, empty when clean and in sync.
git_info() {
  git --no-optional-locks -C "$1" status --porcelain=v2 --branch --show-stash 2>/dev/null |
    awk -v i_branch=$'' '
        /^# branch.oid/  { oid = $3 == "(initial)" ? "" : substr($3, 1, 7) }
        /^# branch.head/ { head = $3 }
        /^# branch.ab/   { ahead = substr($3, 2) + 0 > 0; behind = substr($4, 2) + 0 > 0 }
        /^# stash/       { stashed = $3 + 0 > 0 }
        /^[12] / {
            x = substr($2, 1, 1); y = substr($2, 2, 1)
            if (x != ".") staged = 1
            if (y == "M") modified = 1
            if (x == "D" || y == "D") deleted = 1
            if ($1 == "2" && x == "R") renamed = 1
        }
        /^u /  { conflicted = 1 }
        /^\? / { untracked = 1 }
        END {
            if (head == "") exit
            R = "\033[0m"
            br = head == "(detached)" ? oid : head
            out = br != "" ? "\033[1;35m" i_branch " " br R : ""
            b = (conflicted ? "=" : "") (stashed ? "$" : "") (deleted ? "✘" : "") (renamed ? "»" : "") \
                (modified ? "!" : "") (staged ? "+" : "") (untracked ? "?" : "") \
                (ahead && behind ? "⇕" : ahead ? "⇡" : behind ? "⇣" : "")
            if (b != "") out = out " \033[1;31m[" b "]" R
            print out
        }'
}

# git status is slow on big repos, so pickers show the last known git_info
# from a cache and refresh it in the background; the next list reload
# (every $refresh seconds) picks up the fresh value.
git_cache=${XDG_CACHE_HOME:-$HOME/.cache}/tmux-pickers/git

# git_info_cached DIR: last known git_info of DIR, empty the first time
git_info_cached() {
  local f="$git_cache/${1//\//%}"
  [ -f "$f" ] && printf '%s' "$(<"$f")"
}

# git_cache_refresh DIR...: recompute git_info of each DIR in the background,
# in parallel; skipped when a refresh is still running
git_cache_refresh() {
  [ $# -gt 0 ] || return
  mkdir -p "$git_cache"
  (
    flock -n 9 || exit
    for d in "$@"; do
      f="$git_cache/${d//\//%}"
      { git_info "$d" >"$f.tmp" && mv "$f.tmp" "$f"; } &
    done
    wait
  ) 9>"$git_cache/.lock" </dev/null >/dev/null 2>&1 &
}

# PR status for panes opened by prr (@prr = "owner/repo#number"), cached like git:
# pickers only read the cache; the refresh runs in the background and calls gh
# only when the cached value is older than 1 minute (30 once merged/closed),
# so an open picker makes at most one gh call per PR per minute.
pr_cache=${XDG_CACHE_HOME:-$HOME/.cache}/tmux-pickers/pr

# pr_info OWNER/REPO#N: "state,reviewDecision,ci" e.g. "OPEN,APPROVED,pass"
# (state is DRAFT for open drafts; ci: pass, fail, pending or empty when the PR has no checks)
pr_info() {
  gh pr view "${1#*#}" --repo "${1%%#*}" --json state,isDraft,reviewDecision,statusCheckRollup --jq '
    [.statusCheckRollup[]? | if .__typename == "StatusContext" then .state
                             elif .status != "COMPLETED" then "PENDING" else .conclusion end] as $c
    | [(if .state == "OPEN" and .isDraft then "DRAFT" else .state end), (.reviewDecision // ""),
       (if ($c | length) == 0 then ""
        elif any($c[]; IN("FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE")) then "fail"
        elif any($c[]; IN("PENDING", "EXPECTED")) then "pending"
        else "pass" end)]
    | join(",")' 2>/dev/null
}

# pr_info_cached REPO#N: last known pr_info, empty the first time
pr_info_cached() {
  local f="$pr_cache/${1//\//%}"
  [ -f "$f" ] && printf '%s' "$(<"$f")"
}

# pr_cache_refresh REPO#N...: refetch the stale ones in the background, in
# parallel; skipped when a refresh is still running
pr_cache_refresh() {
  [ $# -gt 0 ] || return
  mkdir -p "$pr_cache"
  (
    flock -n 9 || exit
    for k in "$@"; do
      f="$pr_cache/${k//\//%}"
      ttl=1
      [ -s "$f" ] && [[ $(<"$f") =~ ^(MERGED|CLOSED) ]] && ttl=30
      [ -n "$(find "$f" -mmin -$ttl 2>/dev/null)" ] && continue
      # on failure only touch the file, so it is retried after the ttl, not every reload
      { out=$(pr_info "$k") && printf '%s\n' "$out" >"$f.tmp" && mv "$f.tmp" "$f" || touch "$f"; } &
    done
    wait
  ) 9>"$pr_cache/.lock" </dev/null >/dev/null 2>&1 &
}

# PRs found by a GitHub search, listed by the pane picker. One request gets all
# that is shown (list and preview), cached as JSON and refreshed like pr_cache.
my_prs_query=${MY_PRS_QUERY:-'is:pr involves:@me state:open archived:false sort:updated-desc'}
my_prs_cache=${XDG_CACHE_HOME:-$HOME/.cache}/tmux-pickers/my-prs.json

# my_prs_cached: "@pr<TAB>owner/repo#N<TAB>pr_info<TAB>title<TAB>url" per PR
my_prs_cached() {
  [ -s "$my_prs_cache" ] || return 0
  jq -r '.[] | ["@pr", .key, .info, (.title | gsub("[[:cntrl:]]"; " ")), .url] | @tsv' "$my_prs_cache" 2>/dev/null
}

# my_pr_preview OWNER/REPO#N: branches, diff size and description, from the cache
my_pr_preview() {
  jq -r --arg k "$1" '.[] | select(.key == $k)
    | "\(.title)\n\(.author)  \(.head) -> \(.base)\n+\(.additions) -\(.deletions), \(.files) files\n\n\(.body)"
    | split("\n") | map(gsub("[[:cntrl:]]"; "")) | join("\n")' "$my_prs_cache" 2>/dev/null
}

# my_prs_refresh: search again in the background when the cache is older than 1 minute
my_prs_refresh() {
  mkdir -p "${my_prs_cache%/*}"
  (
    flock -n 9 || exit
    [ -n "$(find "$my_prs_cache" -mmin -1 2>/dev/null)" ] && exit
    gh api graphql -f q="$my_prs_query" -f query='
      query($q: String!) {
        search(query: $q, type: ISSUE, first: 50) {
          nodes { ... on PullRequest {
            url number title body state isDraft reviewDecision headRefName baseRefName
            additions deletions changedFiles author { login } repository { nameWithOwner }
            commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
          } }
        }
      }' --jq '[.data.search.nodes[] | {
        key: "\(.repository.nameWithOwner)#\(.number)", url, title, body, additions, deletions,
        files: .changedFiles, head: .headRefName, base: .baseRefName, author: (.author.login // "ghost"),
        info: ([(if .state == "OPEN" and .isDraft then "DRAFT" else .state end), (.reviewDecision // ""),
          ((.commits.nodes[0].commit.statusCheckRollup.state // "") as $s
            | {SUCCESS: "pass", FAILURE: "fail", ERROR: "fail", PENDING: "pending", EXPECTED: "pending"}[$s] // "")] | join(","))
      }]' >"$my_prs_cache.tmp" && mv "$my_prs_cache.tmp" "$my_prs_cache" || touch "$my_prs_cache"
  ) 9>"$my_prs_cache.lock" </dev/null >/dev/null 2>&1 &
}

# Git repo root of dir $1, or $1 itself outside a repo.
project_root() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$1"; }

# "pane_id status since" for every claude session in tmux, since being when the
# status last changed (epoch): idle, that is when claude last replied. From
# ~/.claude/sessions/<pid>.json (never the .key files). Files of dead pids
# pile up there, so only the ones whose process is alive are read.
claude_status() {
  local f pid live=()
  for f in ~/.claude/sessions/[0-9]*.json; do
    pid=${f##*/}
    [ -d "/proc/${pid%.json}" ] && live+=("$f")
  done
  [ ${#live[@]} -gt 0 ] || return 0
  local q='select(.tmux) | "\(.tmux | sub(".*\\."; "")) \(.status) \((.statusUpdatedAt // 0) / 1000 | floor)"' out
  # one jq for all files; if one is unreadable (e.g. caught mid-write) jq
  # stops there, so fall back to one jq per file
  if out=$(jq -r "$q" "${live[@]}" 2>/dev/null); then
    [ -n "$out" ] && printf '%s\n' "$out"
  else
    for f in "${live[@]}"; do jq -r "$q" "$f" 2>/dev/null; done
  fi
}

# ---- awk rendering of pane lines -------------------------------------------

# pane_awk PROGRAM [awk args...]: awk over tab-separated input with the helpers
# below prepended to PROGRAM. Before PROGRAM runs: R, DIM (colors), CUR (the
# focused pane id), st[pane_id] (claude status) and since[pane_id] (epoch of its
# last message) are set.
pane_awk() {
  local prog=$1
  shift
  awk -F '\t' -v home="$HOME" -v cur="$(tmux display -p '#{pane_id}')" -v now="$(date +%s)" \
    -v status="$(claude_status | tr ' \n' '= ')" \
    -v i_claude=$'\U000f0b79 ' -v i_nvim=$'' -v i_term=$'' \
    -v dot=$'●' -v ring=$'○' -v here=$'◂' -v middot=$'·' \
    -v i_pr=$'\uf407' -v i_msg=$'\U000f0361' -v i_win=$'\uf2d0' \
    -v i_merged=$'\uf419' -v i_closed=$'\uf4dc' -v i_draft=$'\uf4dd' -v i_changes=$'\uf41f' \
    "$@" "$_pane_awk_lib$prog"
}

_pane_awk_lib='
    BEGIN {
        R = "\033[0m"; DIM = "\033[90m"; CUR = cur
        n = split(status, kv, " ")
        for (i = 1; i <= n; i++) { split(kv[i], p, "="); st[p[1]] = p[2]; since[p[1]] = p[3] }
    }
    function tilde(p) { return index(p, home) == 1 ? "~" substr(p, length(home) + 1) : p }
    function age(s) {
        if (s < 60) return s "s"
        if (s < 3600) return int(s / 60) "m"
        if (s < 86400) return int(s / 3600) "h"
        return int(s / 86400) "d"
    }
    # Claude chats: "<message icon> 3h", time since the last message, orange after
    # 8 hours, empty when unknown. Other panes: "<window icon> 5m", time since the
    # last tmux activity in their window (idle seconds).
    function pane_age(id, cmd, idle,    s) {
        if (cmd != "claude") return DIM i_win " " age(idle) R
        if (!since[id]) return ""
        s = now - since[id]; if (s < 0) s = 0
        return (s >= 28800 ? "\033[38;5;208m" : DIM) i_msg " " age(s) R
    }
    # Sets MARK, ICON and LABEL for pane id/cmd/title. Claude titles itself
    # "<glyph> <chat name>"; its mark is ● working, ○ waiting for you.
    # Icon colors: claude orange, nvim green, shells uncolored, anything else yellow.
    function pane_parts(id, cmd, title,    shell) {
        if (cmd == "claude") {
            ICON = "\033[38;5;208m" i_claude R
            LABEL = title; sub(/^[^[:alnum:] ]+ /, "", LABEL)
            MARK = st[id] == "busy" ? "\033[32m" dot R : st[id] == "idle" ? "\033[33m" ring R : DIM "?" R
        } else {
            shell = cmd ~ /^-?(ba|z|fi|da)?sh$/
            ICON = (cmd == "nvim") ? "\033[32m" i_nvim R : shell ? i_term : "\033[33m" i_term R
            LABEL = cmd
            MARK = shell ? " " : DIM middot R
        }
    }
    # pr_info ("state,review,ci") as "● ✓": ci dot (green, red, yellow), then the review
    # decision (check: approved, orange balloon: changes requested); merged/closed: only their icon; drafts: their icon first. Empty when unknown.
    function pr_badge(s,    f, out) {
        if (split(s, f, ",") < 3) return ""
        if (f[1] == "MERGED") return "\033[38;2;187;154;247m" i_merged R
        if (f[1] == "CLOSED") return "\033[38;2;247;118;142m" i_closed R
        if (f[3] == "pass") out = "\033[38;2;158;206;106m" dot R
        else if (f[3] == "fail") out = "\033[38;2;247;118;142m" dot R
        else if (f[3] == "pending") out = "\033[38;2;224;175;104m" dot R
        if (f[2] == "APPROVED") out = out (out != "" ? " " : "") "\033[38;2;158;206;106m✓" R
        else if (f[2] == "CHANGES_REQUESTED") out = out (out != "" ? " " : "") "\033[38;2;255;158;100m" i_changes R
        if (f[1] == "DRAFT") out = DIM i_draft R (out != "" ? " " : "") out
        return out
    }
    # "  ◂ here" when pane id is the focused one
    function here_tag(id) { return id == CUR ? "  \033[36m" here " here" R : "" }
'

# ---- live fzf picker ----------------------------------------------------------
# A picker that refreshes its list every $refresh seconds while open and keeps
# the cursor on the same item. The script defines list(), which prints lines
# whose first tab field is the item id (empty on lines that can't be picked),
# and calls picker_dispatch "$@" before anything else, then:
#   picker_init FOCUS_ID      (sets $reload, for binds that change the list)
#   sel=$(picker_fzf [fzf args...])

refresh=2 # seconds between list refreshes while a picker is open

# Line number of item $2 in list file $1.
line_of() { awk -F '\t' -v id="$2" '$1 == id { print NR; exit }' "$1"; }

# Handles the calls fzf makes back into the script: --list (reload) and
# --on-load (after every load: put the cursor back on its item, unless
# searching, since positions then refer to the filtered list, then reload
# again after a pause; reload-sync keeps the old list meanwhile).
picker_dispatch() {
  case $1 in
  --list)
    list
    exit
    ;;
  --on-load)
    local dir=$2 query=$3 n
    if [ -z "$query" ]; then
      n=$(line_of "$dir/list" "$(cat "$dir/focus")")
      [ -n "$n" ] && printf 'pos(%s)+' "$n"
    fi
    printf "refresh-preview+reload-sync(sleep %s; '%s' --list | tee '%s/list')" "$refresh" "$self" "$dir"
    exit
    ;;
  esac
}

picker_init() {
  picker_dir=$(mktemp -d)
  trap 'rm -rf "$picker_dir"' EXIT
  printf '%s\n' "$1" >"$picker_dir/focus"
  reload="reload('$self' --list | tee '$picker_dir/list')"
}

# fzf with the look shared by all popups (also used by projects.sh)
popup_fzf() {
  fzf --ansi --no-sort --reverse --no-input --prompt 'search> ' \
    --delimiter '\t' --preview-window 'right,50%' "$@"
}

# popup_fzf fed by list(), the list piped in as it is built so the popup opens right away
picker_fzf() {
  popup_fzf \
    --bind "load:transform('$self' --on-load '$picker_dir' {q})" \
    --bind "focus:execute-silent([ -n {1} ] && echo {1} >'$picker_dir/focus')" \
    "$@" < <(list | tee "$picker_dir/list")
}
