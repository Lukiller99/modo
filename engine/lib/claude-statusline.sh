#!/bin/zsh
# Status line for Claude Code: Claude Code sends a JSON on stdin each time it refreshes; this keeps its "rate_limits"
# (the 5-hour session and the weekly usage, as percentages, with their reset times) in a file that Modo reads.
# It prints nothing, so it adds no text to the status line. It only reads the JSON it is given: no network, no credentials.
DATA="${MODO_HOME:-$HOME/Library/Application Support/Modo}"
limits=$(/usr/bin/plutil -extract rate_limits json -o - - 2>/dev/null) || exit 0
[[ -n "$limits" ]] || exit 0
mkdir -p "$DATA" 2>/dev/null
print -r -- "$limits" > "$DATA/.claude-usage.tmp" 2>/dev/null && mv -f "$DATA/.claude-usage.tmp" "$DATA/claude-usage.json"
exit 0
