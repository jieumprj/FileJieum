# Load the user's normal startup files with their own ZDOTDIR.
typeset -g _fj_boot=$ZDOTDIR
export ZDOTDIR=$FJ_ORIGINAL_ZDOTDIR
unset FJ_ORIGINAL_ZDOTDIR
[[ ! -r "$ZDOTDIR/.zshenv" ]] || source "$ZDOTDIR/.zshenv"
typeset -g _fj_dot=${ZDOTDIR:-$HOME}
export ZDOTDIR=$_fj_boot
