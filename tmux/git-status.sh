#!/usr/bin/env bash
# git status popup for the repo of the current dir (tmux prefix g), grouped
# like `git status`: conflicts, staged, unstaged, untracked.
#   git-status.sh            open it
#   git-status.sh --list     print the list (fzf reloads it)
#   git-status.sh --header   print the branch line (fzf refreshes it)
# Each line is "group<TAB>path<TAB>display", group being C, S, U or N
# (conflict, staged, unstaged, untracked). Group titles have an empty group.

self=$(readlink -f "$0")
root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    printf 'not a git repo: %s\n\npress any key' "${PWD/#$HOME/\~}"
    read -rsn1
    exit 0
}
cd "$root" || exit 1

case $1 in
--list)
    # -z keeps paths with spaces intact; a rename is followed by its old path.
    # A file with staged and unstaged changes shows up in both groups.
    git --no-optional-locks status --porcelain=v1 -z --untracked-files=all |
        awk 'BEGIN { RS = "\0"; G = "\033[32m"; Rd = "\033[31m"; R = "\033[0m" }
            function add(g, letter, color, path) { n[g]++; item[g, n[g]] = color letter R "  " path; file[g, n[g]] = path }
            skip { skip = 0; next }
            {
                xy = substr($0, 1, 2); path = substr($0, 4)
                x = substr(xy, 1, 1); y = substr(xy, 2, 1)
                if (x == "R" || x == "C") skip = 1
                if (xy == "??") add("N", "?", Rd, path)
                else if (xy ~ /^(DD|AU|UD|UA|DU|AA|UU)$/) add("C", xy, "\033[1;31m", path)
                else {
                    if (x != " ") add("S", x, G, path)
                    if (y != " ") add("U", y, Rd, path)
                }
            }
            END {
                title["C"] = "Conflicts"; title["S"] = "Staged"; title["U"] = "Unstaged"; title["N"] = "Untracked"
                split("C S U N", order, " ")
                for (o = 1; o <= 4; o++) {
                    g = order[o]
                    if (!n[g]) continue
                    printf "\t\t\033[1m%s\033[0m \033[90m(%d)\033[0m\n", title[g], n[g]
                    for (i = 1; i <= n[g]; i++) printf "%s\t%s\t  %s\n", g, file[g, i], item[g, i]
                    shown = 1
                }
                if (!shown) printf "\t\t\033[32mnothing to commit, working tree clean\033[0m\n"
            }'
    exit
    ;;
--header)
    git -c color.status=always status -sb | head -1
    exit
    ;;
esac

# the diff of the group the line is in
preview='case {1} in
    S) git diff --color=always --cached -- {2} ;;
    U | C) git diff --color=always -- {2} ;;
    N) git diff --no-index --color=always /dev/null {2} ;;
    *) exit ;;
esac'
command -v delta >/dev/null && preview="($preview) | delta --width \$FZF_PREVIEW_COLUMNS"
# the same diff full screen, in git's pager (delta: n/N jump between files, q back)
fullscreen='case {1} in
    S) git diff --cached -- {2} ;;
    U | C) git diff -- {2} ;;
    N) git diff --no-index /dev/null {2} ;;
esac'

# staged: unstage; anything else: stage (for a conflict, marks it resolved)
toggle='case {1} in S) git restore --staged -- {2} ;; U | N | C) git add -- {2} ;; esac'
# after moving or reloading, step once more if the cursor is on a group title
skip_down="transform([ -z {1} ] && echo down || :)"
skip_up="transform([ -z {1} ] && { [ {n} = 0 ] && echo down || echo up; } || :)"
reload="reload('$self' --list)+transform-header('$self' --header)"

"$self" --list | fzf --ansi --no-sort --reverse --no-input --prompt 'search> ' \
    --delimiter '\t' --with-nth 3 \
    --header "$("$self" --header)" \
    --footer 'enter edit · s stage/unstage · a stage all · c commit · J/K ^d/^u scroll diff · v full diff · / search · q quit' \
    --bind "load:$skip_down" \
    --bind "j:down+$skip_down,k:up+$skip_up,g:first+$skip_down,G:last,q:abort" \
    --bind 'enter:execute([ -n {1} ] && nvim {2})' \
    --bind 'J:preview-down,K:preview-up,ctrl-d:preview-half-page-down,ctrl-u:preview-half-page-up' \
    --bind "v:execute($fullscreen)" \
    --bind '/:show-input+unbind(j,k,g,G,q,s,a,c,J,K,v,/)' \
    --bind "s:execute-silent($toggle)+$reload" \
    --bind "a:execute-silent(git add -A)+$reload" \
    --bind "c:execute(git commit)+$reload" \
    --preview "$preview" \
    --preview-window 'right,60%'
