# Tom's defaults for interactive fish, loaded by ~/.config/fish/config.fish. Do
# not edit this file: updates replace it. Scripts keep using bash. History search,
# suggestions, completion, ll, la, open and most keys are fish's own.
status is-interactive; or return

set -q fish_greeting; or set -g fish_greeting

if not set -q EDITOR; and command -q nvim
    set -gx EDITOR nvim
end
if set -q EDITOR; and not set -q VISUAL
    set -gx VISUAL $EDITOR
end

# Super + K: clear the screen and what scrolled off it.
function _tom_clear_all
    printf '\e[3J'
    commandline -f clear-screen
end
bind ctrl-alt-l _tom_clear_all
