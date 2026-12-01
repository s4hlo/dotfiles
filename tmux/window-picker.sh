#!/usr/bin/env bash
# Session/window picker (tmux prefix s): a tree of every session, its windows
# and their panes, in an fzf list, same look as pane-picker.sh (prefix w).
#   window-picker.sh                    open the picker
#   window-picker.sh --list             print the list (fzf reloads it)
#   window-picker.sh --on-load DIR Q    fzf load hook (see picker_dispatch in lib.sh)
# Each list line is "target<TAB>kind<TAB>dir<TAB>display", kind being s
# (session, target $N), w (window, target @N) or p (pane, target %N).
# All three ids are valid tmux targets, so most actions don't care which it is.

self=$(readlink -f "$0")
. "${self%/*}/lib.sh"

list() {
  local now fmt
  now=$(date +%s)
  # pane_title goes last: it can be empty, and empty tab fields would collapse in read
  fmt=$(
    IFS=$'\t'
    f=('#{session_id}' '#{session_name}' '#{session_attached}' '#{session_windows}' '#{session_path}'
      '#{window_id}' '#{window_index}' '#{automatic-rename}' '#{window_name}' '#{window_panes}'
      '#{window_zoomed_flag}' '#{window_activity}' '#{pane_id}' '#{pane_index}' '#{pane_active}'
      '#{pane_current_command}' '#{pane_current_path}' '#{pane_title}')
    echo "${f[*]}"
  )
  declare -A root
  tmux list-panes -a -F "$fmt" |
    while IFS=$'\t' read -r sid sname att nwin spath wid widx auto wname np zoom act pid pidx pact cmd path title; do
      [ -n "${root[$path]+x}" ] || root[$path]=$(project_root "$path")
      printf '%s\t' "$sid" "$sname" "$att" "$nwin" "$spath" "$wid" "$widx" "$auto" "$wname" "$np" \
        "$zoom" "$((now - act))" "$pid" "$pidx" "$pact" "$cmd" "$path" "${root[$path]}"
      printf '%s\n' "$title"
    done |
    sort -t $'\t' -k2,2 -k7,7n -k14,14n |
    pane_awk '
            # read everything first: a window line uses its active pane, which may
            # come after other panes of that window
            {
                row[NR] = $0
                if ($15 == 1) wroot[$6] = $18
                if ($13 == CUR) curwin = $6
            }
            END {
                for (i = 1; i <= NR; i++) {
                    split(row[i], f, "\t")
                    sid = f[1]; sname = f[2]; att = f[3]; nwin = f[4]; spath = f[5]
                    wid = f[6]; widx = f[7]; auto = f[8]; wname = f[9]; np = f[10]; zoom = f[11]; idle = f[12]
                    id = f[13]; pidx = f[14]; pact = f[15]; cmd = f[16]; path = f[17]; title = f[19]
                    if (sid != lasts) {
                        h = "\033[1m" sname R "  " DIM nwin (nwin == 1 ? " window" : " windows") R
                        if (att > 0) h = h "  \033[32m" dot " attached" R
                        h = h "  " DIM tilde(spath) R
                        printf "%s\ts\t%s\t%s\n", sid, spath, h
                        lasts = sid
                    }
                    wr = wroot[wid]
                    if (wid != lastw) {
                        # name like the old status bar: repo name, unless the window was renamed
                        name = auto == 1 ? wr : wname; if (auto == 1) sub(/.*\//, "", name)
                        h = "  " DIM widx R "  \033[1m" name R (zoom ? "\033[33m*" R : "")
                        h = h "  " DIM i_panes " " np R "  " DIM age(idle) R
                        if (wid == curwin) h = h "  \033[36m" here R
                        printf "%s\tw\t%s\t%s\n", wid, wr, h
                        lastw = wid
                    }
                    pane_parts(id, cmd, title)
                    line = "      " MARK " " DIM pidx R "  " ICON "  " LABEL
                    # where the pane is, relative to the window project when inside it
                    if (path != wr) line = line "  " DIM (index(path, wr "/") == 1 ? substr(path, length(wr) + 2) : tilde(path)) R
                    if (pact == 1 && np > 1) line = line "  " DIM "active" R
                    printf "%s\tp\t%s\t%s\n", id, path, line here_tag(id)
                }
            }' -v i_panes=$''
}

picker_dispatch "$@"
# start on the pane that was focused when the picker opened
picker_init "$(tmux display -p '#{pane_id}')"

# {2} is the kind: s session, w window, p pane
kill='k=$(case {2} in s) echo session;; w) echo window;; *) echo pane;; esac); printf "kill this %s? [y/N] " "$k"; read -rn1 a; [ "$a" = y ] && tmux kill-$k -t {1}'
# r on a session renames it; on a window or pane it renames the window
rename='read -rp "new name: " n && [ -n "$n" ] && { [ {2} = s ] && tmux rename-session -t {1} "$n" || tmux rename-window -t {1} "$n"; }'
# a new window goes right after the selected window, or at the end of the selected session
new='w=$([ {2} = s ] && tmux new-window -P -F "#{window_id}" -t {1}: -c {3} || tmux new-window -a -P -F "#{window_id}" -t {1} -c {3}) && tmux switch-client -t "$w"'

sel=$(
  picker_fzf --with-nth 4 \
    --footer 'enter go · / search · x kill · r rename · n new window · q quit' \
    --bind 'j:down,k:up,g:first,G:last,q:abort' \
    --bind '/:show-input+unbind(j,k,g,G,q,x,r,n,/)' \
    --bind "x:execute($kill)+$reload" \
    --bind "r:execute($rename)+$reload" \
    --bind "n:execute-silent($new)+abort" \
    --preview 'tmux capture-pane -ep -t {1}'
)

target=${sel%%$'\t'*}
[ -n "$target" ] || exit 0
# a window or pane id also moves the client to its session
tmux switch-client -t "$target" \; select-window -t "$target" \; select-pane -t "$target"
