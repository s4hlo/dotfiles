#!/usr/bin/env bash
# Project opener (tmux prefix o): zoxide's dirs, most used first. Enter jumps
# to a pane already in that project, or opens a new window there.
# The list shows up at once and gets its git info a moment later (fzf
# reloads it with --list-git), since git status on every dir takes a while.
# Each line is "dir<TAB>display".

self=$(readlink -f "$0")

# project of every pane: its git repo root, or its dir outside a repo
panes=$(tmux list-panes -a -F '#{pane_id}	#{pane_current_path}' |
    while IFS=$'\t' read -r id path; do
        printf '%s\t%s\t%s\n' "$id" "$path" "$(git -C "$path" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$path")"
    done)

# Git branch and status of a dir, shown like starship's defaults (same as the
# pane picker): magenta branch, red [=$✘»!+?⇡] badge, empty when clean.
git_info() {
    git --no-optional-locks -C "$1" status --porcelain=v2 --branch --show-stash 2>/dev/null |
        awk -v i_branch=$'\ue725' '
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

# first pane in project $1: one whose repo root or dir is $1
pane_in() { awk -F '\t' -v d="$1" '$3 == d || $2 == d { print $1; exit }' <<<"$panes"; }

# "dir<TAB>git info" per zoxide dir; the git calls run in parallel
with_git() {
    local tmp i=0 d
    tmp=$(mktemp -d)
    while IFS= read -r d; do
        { printf '%s\t%s\n' "$d" "$(git_info "$d")" >"$tmp/$i"; } &
        i=$((i + 1))
    done < <(zoxide query -l)
    wait
    for ((j = 0; j < i; j++)); do cat "$tmp/$j"; done
    rm -rf "$tmp"
}

render() {
    awk -F '\t' -v home="$HOME" -v panes="$panes" '
    BEGIN {
        n = split(panes, l, "\n")
        for (i = 1; i <= n; i++) { split(l[i], f, "\t"); open[f[3]]++; if (f[2] != f[3]) open[f[2]]++ }
    }
    {
        dir = $1; git = $2
        name = dir; sub(/.*\//, "", name)
        p = index(dir, home) == 1 ? "~" substr(dir, length(home) + 1) : dir
        mark = open[dir] ? "\033[32m●\033[0m" : " "
        line = mark " \033[1m" name "\033[0m"
        if (git != "") line = line " on " git
        printf "%s\t%s  \033[90m%s\033[0m\n", dir, line, p
    }'
}

if [ "$1" = --list-git ]; then
    with_git | render
    exit
fi

sel=$(
    zoxide query -l | sed 's/$/\t/' | render |
        fzf --ansi --no-sort --reverse --no-input --prompt 'search> ' \
            --bind "load:reload-sync('$self' --list-git)+unbind(load)" \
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
