export ZDOTDIR=$_fj_dot
# /etc/zshrc sets HISTFILE before this file is loaded.
[[ $HISTFILE != "$_fj_boot/.zsh_history" ]] || HISTFILE="$ZDOTDIR/.zsh_history"
unset _fj_boot _fj_dot
[[ ! -r "$ZDOTDIR/.zshrc" ]] || source "$ZDOTDIR/.zshrc"

# A separate socket carries NUL-delimited directory names, never shell source.
# ZLE reads it at the prompt only, leaving foreground jobs and BUFFER intact.
function _fj_report_pwd {
    builtin printf '%s\0' "$PWD" >&7
}
function _fj_change_folder {
    emulate -L zsh
    local destination
    if ! IFS= builtin read -r -d '' -u 7 destination; then
        zle -F 7
        return
    fi
    if [[ $destination == /* && $destination != $PWD ]]; then
        zle -I
        builtin print -r -- "cd -- ${(q)destination}"
        builtin cd -- "$destination"
        zle reset-prompt
        zle -R
    fi
    _fj_report_pwd
}
typeset -ga chpwd_functions
chpwd_functions+=(_fj_report_pwd)
zle -N _fj_change_folder
zle -F -w 7 _fj_change_folder
_fj_report_pwd
