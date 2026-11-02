#!/usr/bin/env bash

export NEWT_COLORS="
root=white,black
window=black,black
border=white,black
button=white,blue
buttonActive=black,cyan
entry=white,black
entryAct=blue,black
label=white,black
listbox=white,black
listboxAct=black,cyan
"

exec kitty --title "NetMan" -- nmtui