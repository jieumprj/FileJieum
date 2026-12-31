export ZDOTDIR=$_fj_dot
[[ ! -r "$ZDOTDIR/.zprofile" ]] || source "$ZDOTDIR/.zprofile"
_fj_dot=${ZDOTDIR:-$HOME}
export ZDOTDIR=$_fj_boot
