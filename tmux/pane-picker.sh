#!/usr/bin/env bash
# ccm-style pane picker (tmux prefix w): every pane of every session, grouped
# by project (git repo root, or the dir itself outside a repo), in an fzf list.
#   pane-picker.sh                    open the picker
#   pane-picker.sh --list             print the list (fzf reloads it)
#   pane-picker.sh --on-load DIR Q    fzf load hook (see picker_dispatch in lib.sh)
#   pane-picker.sh --open URL         open URL in the browser (nothing when empty)
# Each list line is "pane_id<TAB>dir<TAB>display<TAB>pr_url<TAB>card_url"; project
# headers have an empty pane_id, so pane actions on them do nothing. The PR comes
# from the @prr pane option set by prr, the Jira card from a code in the title.

self=$(readlink -f "$0")
. "${self%/*}/lib.sh"

list() {
  local now
  now=$(date +%s)
  declare -A root info prs
  tmux list-panes -a -F '#{pane_id}	#{pane_current_path}	#{window_index}.#{pane_index}	#{session_name}	#{pane_current_command}	#{window_activity}	#{?@prr,#{@prr},-}	#{pane_title}' |
    {
      while IFS=$'\t' read -r id path wp sess cmd act pr title; do
        [ -n "${root[$path]+x}" ] || root[$path]=$(project_root "$path")
        r=${root[$path]}
        [ -n "${info[$r]+x}" ] || info[$r]=$(git_info_cached "$r")
        [ "$pr" = - ] || [ -n "${prs[$pr]+x}" ] || prs[$pr]=$(pr_info_cached "$pr")
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
          "${r##*/}" "$r" "${info[$r]}" "$sess" "$wp" "$id" "$path" "$cmd" "$((now - act))" "$pr" "${prs[$pr]}" "$title"
      done
      git_cache_refresh "${!info[@]}"
      pr_cache_refresh "${!prs[@]}"
    } |
    sort -t $'\t' -k1,1 -k2,2 -k4,4 -k5,5V |
    pane_awk '
            # colors text, where it is in LABEL, in the blue of the PR icon
            function highlight(text,    from, i) {
                from = index(LABEL, R) # skip the colored PR icon
                i = index(substr(LABEL, from + 1), text)
                if (i) LABEL = substr(LABEL, 1, from + i - 1) "\033[38;2;122;162;247m" text R substr(LABEL, from + i + length(text))
            }
            # pr_info ("state,review,ci") as "✓ approved": ci mark, then the review
            # decision; merged/closed alone. Empty when unknown.
            function pr_badge(s,    f, out) {
                if (split(s, f, ",") < 3) return ""
                if (f[1] == "MERGED") return "\033[38;2;187;154;247mmerged" R
                if (f[1] == "CLOSED") return DIM "closed" R
                if (f[3] == "pass") out = "\033[38;2;158;206;106m✓" R
                else if (f[3] == "fail") out = "\033[38;2;247;118;142m✗" R
                else if (f[3] == "pending") out = "\033[38;2;224;175;104m●" R
                if (f[2] == "APPROVED") out = out (out != "" ? " " : "") "\033[38;2;158;206;106mapproved" R
                else if (f[2] == "CHANGES_REQUESTED") out = out (out != "" ? " " : "") "\033[38;2;247;118;142mchanges" R
                return out
            }
            {
                name = $1; root = $2; git = $3; sess = $4; wp = $5; id = $6; path = $7; cmd = $8; idle = $9; pr = $10; prinfo = $11; title = $12
                if (root != last) {
                    h = "\033[1m" name R
                    if (git != "") h = h " on " git
                    h = h "  " DIM tilde(root) R
                    printf "\t%s\t%s\n", root, h
                    last = root
                }
                pane_parts(id, cmd, title)
                pr_url = card_url = ""
                # card first: it comes after the PR number, and highlight adds an R that the next call would skip to
                if (cmd == "claude" && match(title, /[A-Z][A-Z]+-[0-9][0-9]+/)) {
                    card = substr(title, RSTART, RLENGTH)
                    card_url = "https://tarken.atlassian.net/browse/" card
                    highlight(card)
                }
                # @prr is "owner/repo#N"
                if (cmd == "claude" && split(pr, p, "#") == 2 && index(p[1], "/")) {
                    pr_url = "https://github.com/" p[1] "/pull/" p[2]
                    highlight(p[2])
                }
                # release branches stand out: "release" in soft red
                if (cmd == "claude" && match(LABEL, /[Rr]elease\//))
                    LABEL = substr(LABEL, 1, RSTART - 1) "\033[38;2;247;118;142m" substr(LABEL, RSTART, RLENGTH - 1) R substr(LABEL, RSTART + RLENGTH - 1)
                # dir inside the project, when the pane is not at its root
                sub_dir = (path != root && index(path, root "/") == 1) ? substr(path, length(root) + 2) : ""
                line = "  " MARK " " (sessions > 1 ? DIM sess ":" R : "") wp "  " ICON "  " LABEL
                if (sub_dir != "") line = line "  " DIM sub_dir R
                if (pr_url != "" && (badge = pr_badge(prinfo)) != "") line = line "  " badge
                line = line "  " pane_age(id, cmd, idle) here_tag(id)
                printf "%s\t%s\t%s\t%s\t%s\n", id, path, line, pr_url, card_url
            }' -v sessions="$(tmux list-sessions | wc -l)"
}

# --jump LIST N DIR: fzf action moving from item N (0-based) to the first
# pane of the next project (DIR=1) or of this one, then the one before (DIR=-1)
if [ "$1" = --jump ]; then
  awk -F '\t' -v cur="$(($3 + 1))" -v dir="$4" '
        $1 == "" { if (NR <= cur) { prev = here; here = NR } else if (!next_h) next_h = NR }
        END {
            if (dir > 0) t = next_h
            else t = (cur > here + 1) ? here : prev
            if (t) print "pos(" t + 1 ")"
        }' "$2"
  exit
fi

if [ "$1" = --open ]; then
  [ -n "$2" ] && "${BROWSER:-explorer.exe}" "$2" >/dev/null 2>&1
  exit 0
fi

picker_dispatch "$@"
# start on the pane that was focused when the picker opened
picker_init "$(tmux display -p '#{pane_id}')"

# after moving, step once more if the cursor landed on a project header
skip_down="transform([ -z {1} ] && echo down || :)"
skip_up="transform([ -z {1} ] && { [ {n} = 0 ] && echo down || echo up; } || :)"

sel=$(
  picker_fzf --with-nth 3 \
    --footer 'enter go · J/K next/prev project · / search · p open PR · c open card · x kill · r rename window · n new window here · q quit' \
    --bind "j:down+$skip_down,k:up+$skip_up,g:first+$skip_down,G:last,q:abort" \
    --bind "J:transform('$self' --jump '$picker_dir/list' {n} 1),K:transform('$self' --jump '$picker_dir/list' {n} -1)" \
    --bind '/:show-input+unbind(j,k,J,K,g,G,q,p,c,x,r,n,/)' \
    --bind "p:execute-silent('$self' --open {4}),c:execute-silent('$self' --open {5})" \
    --bind "x:execute([ -n {1} ] && { printf 'kill this pane? [y/N] '; read -rn1 a; [ \"\$a\" = y ] && tmux kill-pane -t {1}; })+$reload" \
    --bind "r:execute([ -n {1} ] && { read -rp 'window name: ' n && [ -n \"\$n\" ] && tmux rename-window -t {1} \"\$n\"; })+$reload" \
    --bind 'n:execute-silent(tmux new-window -c {2})+abort' \
    --preview '[ -n {1} ] && tmux capture-pane -ep -t {1}'
)

id=${sel%%$'\t'*}
[ -n "$id" ] || exit 0
tmux switch-client -t "$id" \; select-window -t "$id" \; select-pane -t "$id"
