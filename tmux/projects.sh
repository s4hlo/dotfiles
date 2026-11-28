#!/usr/bin/env bash
# Project opener (tmux prefix o): zoxide's dirs, most used first. Enter jumps
# to a pane already in that project, or opens a new window there.
# Each line is "dir<TAB>display".

# project of every pane: its git repo root, or its dir outside a repo
panes=$(tmux list-panes -a -F '#{pane_id}	#{pane_current_path}' |
    while IFS=$'\t' read -r id path; do
        printf '%s\t%s\t%s\n' "$id" "$path" "$(git -C "$path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$path")"
    done)

# first pane in project $1: one whose repo root or dir is $1
pane_in() { awk -F '\t' -v d="$1" '$3 == d || $2 == d { print $1; exit }' <<<"$panes"; }

sel=$(
    zoxide query -l | awk -F '\t' -v home="$HOME" -v panes="$panes" '
        BEGIN {
            n = split(panes, l, "\n")
            for (i = 1; i <= n; i++) { split(l[i], f, "\t"); open[f[3]]++; if (f[2] != f[3]) open[f[2]]++ }
        }
        {
            name = $0; sub(/.*\//, "", name)
            p = index($0, home) == 1 ? "~" substr($0, length(home) + 1) : $0
            mark = open[$0] ? "\033[32m●\033[0m" : " "
            printf "%s\t%s \033[1m%s\033[0m  \033[90m%s\033[0m\n", $0, mark, name, p
        }' |
        fzf --ansi --no-sort --reverse --no-input --prompt 'search> ' \
            --delimiter '\t' --with-nth 2 \
            --footer 'enter go (● already open) · n new window · / search · q quit' \
            --bind 'j:down,k:up,g:first,G:last,q:abort,n:execute-silent(tmux new-window -c {1})+abort' \
            --bind '/:show-input+unbind(j,k,g,G,q,n,/)' \
            --preview 'git -C {1} -c color.status=always status -sb 2>/dev/null | head -20; echo; ls -A --color=always {1}' \
            --preview-window 'right,50%'
)

dir=${sel%%$'\t'*}
[ -n "$dir" ] || exit 0

id=$(pane_in "$dir")
if [ -n "$id" ]; then
    tmux switch-client -t "$id" \; select-window -t "$id" \; select-pane -t "$id"
else
    tmux new-window -c "$dir"
fi
