#!/usr/bin/env bash
# ccm-style pane picker: every pane of every session, grouped by project
# (git repo root, or the dir itself outside a repo), in an fzf list.
#   pane-picker.sh                    open the picker
#   pane-picker.sh --list             print the list (fzf reloads it)
#   pane-picker.sh --on-load DIR Q    fzf load hook: keep the cursor, schedule the next refresh
# Each list line is "pane_id<TAB>dir<TAB>display"; project headers have an
# empty pane_id, so pane actions on them do nothing.

self=$(readlink -f "$0")
refresh=2 # seconds between list refreshes while the picker is open

# "pane_id status" for every claude session in tmux, from
# ~/.claude/sessions/<pid>.json (never the .key files). Files of dead pids
# pile up there, so only the ones whose process is alive are read.
claude_status() {
  local f pid
  for f in ~/.claude/sessions/[0-9]*.json; do
    pid=${f##*/}
    [ -d "/proc/${pid%.json}" ] && jq -r 'select(.tmux) | "\(.tmux | sub(".*\\."; "")) \(.status)"' "$f" 2>/dev/null
  done
}

# Git branch and status of a repo, shown like starship's defaults (same as ccm):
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

list() {
  local now cur status
  now=$(date +%s)
  cur=$(tmux display -p '#{pane_id}')
  status=$(claude_status | tr ' \n' '= ')
  declare -A root info
  tmux list-panes -a -F '#{pane_id}	#{pane_current_path}	#{window_index}.#{pane_index}	#{session_name}	#{pane_current_command}	#{window_activity}	#{pane_title}' |
    while IFS=$'\t' read -r id path wp sess cmd act title; do
      if [ -z "${root[$path]+x}" ]; then
        root[$path]=$(git -C "$path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$path")
      fi
      r=${root[$path]}
      [ -n "${info[$r]+x}" ] || info[$r]=$(git_info "$r")
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "${r##*/}" "$r" "${info[$r]}" "$sess" "$wp" "$id" "$path" "$cmd" "$((now - act))" "$title"
    done |
    sort -t $'\t' -k1,1 -k2,2 -k4,4 -k5,5V |
    awk -F '\t' -v home="$HOME" -v cur="$cur" -v status="$status" \
      -v i_claude=$'󰭹 ' -v i_nvim=$'' -v i_term=$'' '
            function tilde(p) { return index(p, home) == 1 ? "~" substr(p, length(home) + 1) : p }
            function age(s) {
                if (s < 60) return s "s"
                if (s < 3600) return int(s / 60) "m"
                if (s < 86400) return int(s / 3600) "h"
                return int(s / 86400) "d"
            }
            BEGIN {
                R = "\033[0m"; DIM = "\033[90m"
                n = split(status, kv, " ")
                for (i = 1; i <= n; i++) { split(kv[i], p, "="); st[p[1]] = p[2] }
            }
            {
                name = $1; root = $2; git = $3; sess = $4; wp = $5; id = $6; path = $7; cmd = $8; idle = $9; title = $10
                if (root != last) {
                    h = "\033[1m" name R
                    if (git != "") h = h " on " git
                    h = h "  " DIM tilde(root) R
                    printf "\t%s\t%s\n", root, h
                    last = root
                }
                # claude titles itself "<glyph> <chat name>"; status: ● working, ○ waiting for you
                if (cmd == "claude") {
                    icon = "\033[38;5;208m" i_claude R
                    label = title; sub(/^[^[:alnum:]]+ /, "", label)
                    mark = st[id] == "busy" ? "\033[32m●" R : st[id] == "idle" ? "\033[33m○" R : DIM "?" R
                } else {
                    # icon color: nvim green, shells uncolored, anything else yellow
                    shell = cmd ~ /^-?(ba|z|fi|da)?sh$/
                    icon = (cmd == "nvim") ? "\033[32m" i_nvim R : shell ? i_term : "\033[33m" i_term R
                    label = cmd
                    mark = shell ? " " : DIM "·" R
                }
                # dir inside the project, when the pane is not at its root
                sub_dir = (path != root && index(path, root "/") == 1) ? substr(path, length(root) + 2) : ""
                line = "  " mark " " DIM sess ":" R wp "  " icon "  " label
                if (sub_dir != "") line = line "  " DIM sub_dir R
                line = line "  " DIM age(idle) R
                if (id == cur) line = line "  \033[36m◂ here" R
                printf "%s\t%s\t%s\n", id, path, line
            }'
}

# Line number of pane $2 in list file $1.
line_of() { awk -F '\t' -v id="$2" '$1 == id { print NR; exit }' "$1"; }

case $1 in
--list)
  list
  exit
  ;;
--on-load)
  # Runs after every (re)load. Put the cursor back on the pane it was on
  # (not while searching: positions then refer to the filtered list), then
  # reload again after a pause; reload-sync keeps the old list meanwhile.
  dir=$2 query=$3
  if [ -z "$query" ]; then
    n=$(line_of "$dir/list" "$(cat "$dir/focus")")
    [ -n "$n" ] && printf 'pos(%s)+' "$n"
  fi
  printf "refresh-preview+reload-sync(sleep %s; '%s' --list | tee '%s/list')" "$refresh" "$self" "$dir"
  exit
  ;;
esac

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
# the list is piped into fzf as it is built, so the popup opens right away
# start on the pane that was focused when the picker opened
tmux display -p '#{pane_id}' >"$dir/focus"

reload="reload('$self' --list | tee '$dir/list')"
# after moving, step once more if the cursor landed on a project header
skip_down="transform([ -z {1} ] && echo down || :)"
skip_up="transform([ -z {1} ] && { [ {n} = 0 ] && echo down || echo up; } || :)"

sel=$(
  fzf --ansi --no-sort --reverse --no-input --prompt 'search> ' \
    --delimiter '\t' --with-nth 3 \
    --footer 'enter go · / search · x kill · r rename window · n new window here · q quit' \
    --bind "load:transform('$self' --on-load '$dir' {q})" \
    --bind "focus:execute-silent([ -n {1} ] && echo {1} >'$dir/focus')" \
    --bind "j:down+$skip_down,k:up+$skip_up,g:first+$skip_down,G:last,q:abort" \
    --bind '/:show-input+unbind(j,k,g,G,q,x,r,n,/)' \
    --bind "x:execute([ -n {1} ] && { printf 'kill this pane? [y/N] '; read -rn1 a; [ \"\$a\" = y ] && tmux kill-pane -t {1}; })+$reload" \
    --bind "r:execute([ -n {1} ] && { read -rp 'window name: ' n && [ -n \"\$n\" ] && tmux rename-window -t {1} \"\$n\"; })+$reload" \
    --bind 'n:execute-silent(tmux new-window -c {2})+abort' \
    --preview '[ -n {1} ] && tmux capture-pane -ep -t {1}' \
    --preview-window 'right,50%' < <(list | tee "$dir/list")
)

id=${sel%%$'\t'*}
[ -n "$id" ] || exit 0
tmux switch-client -t "$id" \; select-window -t "$id" \; select-pane -t "$id"
