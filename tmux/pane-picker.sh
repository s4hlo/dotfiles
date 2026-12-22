#!/usr/bin/env bash
# ccm-style pane picker (tmux prefix w): every pane of every session, grouped
# by project (git repo root, or the dir itself outside a repo), in an fzf list.
#   pane-picker.sh                    open the picker
#   pane-picker.sh --list             print the list (fzf reloads it)
#   pane-picker.sh --on-load DIR Q    fzf load hook (see picker_dispatch in lib.sh)
# Each list line is "pane_id<TAB>dir<TAB>display"; project headers have an
# empty pane_id, so pane actions on them do nothing.

self=$(readlink -f "$0")
. "${self%/*}/lib.sh"

list() {
  local now
  now=$(date +%s)
  declare -A root info
  tmux list-panes -a -F '#{pane_id}	#{pane_current_path}	#{window_index}.#{pane_index}	#{session_name}	#{pane_current_command}	#{window_activity}	#{pane_title}' |
    {
      while IFS=$'\t' read -r id path wp sess cmd act title; do
        [ -n "${root[$path]+x}" ] || root[$path]=$(project_root "$path")
        r=${root[$path]}
        [ -n "${info[$r]+x}" ] || info[$r]=$(git_info_cached "$r")
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
          "${r##*/}" "$r" "${info[$r]}" "$sess" "$wp" "$id" "$path" "$cmd" "$((now - act))" "$title"
      done
      git_cache_refresh "${!info[@]}"
    } |
    sort -t $'\t' -k1,1 -k2,2 -k4,4 -k5,5V |
    pane_awk '
            {
                name = $1; root = $2; git = $3; sess = $4; wp = $5; id = $6; path = $7; cmd = $8; idle = $9; title = $10
                if (root != last) {
                    h = "\033[1m" name R
                    if (git != "") h = h " on " git
                    h = h "  " DIM tilde(root) R
                    printf "\t%s\t%s\n", root, h
                    last = root
                }
                pane_parts(id, cmd, title)
                # dir inside the project, when the pane is not at its root
                sub_dir = (path != root && index(path, root "/") == 1) ? substr(path, length(root) + 2) : ""
                line = "  " MARK " " DIM sess ":" R wp "  " ICON "  " LABEL
                if (sub_dir != "") line = line "  " DIM sub_dir R
                line = line "  " pane_age(id, cmd, idle) here_tag(id)
                printf "%s\t%s\t%s\n", id, path, line
            }'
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

picker_dispatch "$@"
# start on the pane that was focused when the picker opened
picker_init "$(tmux display -p '#{pane_id}')"

# after moving, step once more if the cursor landed on a project header
skip_down="transform([ -z {1} ] && echo down || :)"
skip_up="transform([ -z {1} ] && { [ {n} = 0 ] && echo down || echo up; } || :)"

sel=$(
  picker_fzf --with-nth 3 \
    --footer 'enter go · J/K next/prev project · / search · x kill · r rename window · n new window here · q quit' \
    --bind "j:down+$skip_down,k:up+$skip_up,g:first+$skip_down,G:last,q:abort" \
    --bind "J:transform('$self' --jump '$picker_dir/list' {n} 1),K:transform('$self' --jump '$picker_dir/list' {n} -1)" \
    --bind '/:show-input+unbind(j,k,J,K,g,G,q,x,r,n,/)' \
    --bind "x:execute([ -n {1} ] && { printf 'kill this pane? [y/N] '; read -rn1 a; [ \"\$a\" = y ] && tmux kill-pane -t {1}; })+$reload" \
    --bind "r:execute([ -n {1} ] && { read -rp 'window name: ' n && [ -n \"\$n\" ] && tmux rename-window -t {1} \"\$n\"; })+$reload" \
    --bind 'n:execute-silent(tmux new-window -c {2})+abort' \
    --preview '[ -n {1} ] && tmux capture-pane -ep -t {1}'
)

id=${sel%%$'\t'*}
[ -n "$id" ] || exit 0
tmux switch-client -t "$id" \; select-window -t "$id" \; select-pane -t "$id"
