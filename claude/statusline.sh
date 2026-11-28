#!/usr/bin/env bash
# Claude Code status line: current dir, git branch and status, shown like
# starship's defaults (cyan dir, magenta branch, red [=$✘»!+?⇡] badge).

dir=$(jq -r '.cwd // .workspace.current_dir')
out=$'\033[1;36m'"${dir/#$HOME/\~}"$'\033[0m'

git=$(git --no-optional-locks -C "$dir" status --porcelain=v2 --branch --show-stash 2>/dev/null |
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
    }')

[ -n "$git" ] && out="$out on $git"
printf '%s\n' "$out"
