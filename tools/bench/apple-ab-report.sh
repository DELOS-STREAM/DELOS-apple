#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The Apple A/B measurement (DELOS-android #173; docs/ARCHITECTURE.md, "A/B measurement"): prints the last measured streams'
# "[A/B apple] summary" lines metric by metric, side by side, each under its "run:" line (what it measured). A port of the
# Android repository's tools/perf/android-ab-report.sh.
#
#   tools/bench/apple-ab-report.sh [-n RUNS] [LOG_FILE]
#
# Reads LOG_FILE (a saved `xcrun devicectl ... --console` output, the diagnostic log or a `log show` export), else the
# Mac's own log of the last hour (DELOS for Mac). RUNS defaults to 2.
set -eu
runs=2
while [ $# -gt 0 ]; do
    case "$1" in
        -n) runs=$2; shift 2 ;;
        *) break ;;
    esac
done
if [ $# -gt 0 ]; then
    text=$(cat "$1")
else
    text=$(log show --last 1h --style compact \
        --predicate 'subsystem == "io.github.meitoncz.delos" AND category == "DelosAB"')
fi
printf '%s\n' "$text" | awk -v want="$runs" '
    /\[A\/B apple\] run: / { run = substr($0, index($0, "run: ") + 5) }
    /\[A\/B apple\] summary / {
        n++
        title[n] = run
        rest = substr($0, index($0, "] summary ") + 10)
        k = split(rest, parts, " ")
        for (i = 1; i <= k; i++) { split(parts[i], kv, "="); if (kv[1] != "") value[n, kv[1]] = kv[2] }
        run = ""
    }
    function show(r, key) { return ((r, key) in value) ? value[r, key] : "-" }
    END {
        if (n == 0) { print "No [A/B apple] summary in the log yet"; exit 1 }
        first = n - want + 1; if (first < 1) first = 1
        for (r = first; r <= n; r++) printf "run %d: %s\n", r - first + 1, (title[r] != "" ? title[r] : "(no run line)")
        printf "\n%-20s", "metric"
        for (r = first; r <= n; r++) printf " %10s %10s", "run" (r - first + 1) " avg", "worst"
        printf "\n"
        m = split("duration samples drops stalls", head, " ")
        for (i = 1; i <= m; i++) {
            printf "%-20s", head[i]
            for (r = first; r <= n; r++) printf " %10s %10s", show(r, head[i]), ""
            printf "\n"
        }
        m = split("receivedFps decodedFps drawnFps onePercentLowFps decodeMs handOffMs frameWaitMs frameWaitP95Ms presentMs toPresentMs toPresentP95Ms lossPct rttMs rttVarMs hostMs cpuPct", names, " ")
        for (i = 1; i <= m; i++) {
            printf "%-20s", names[i]
            for (r = first; r <= n; r++) printf " %10s %10s", show(r, names[i] ".avg"), show(r, names[i] ".worst")
            printf "\n"
        }
        print "\nfps: higher is better (worst = lowest sample); the rest: lower is better (worst = highest sample); - = not measured."
        print "frameWait = the picture came back from VideoToolbox until the display link callback that took it;"
        print "toPresent = the picture came back until the display presented it (none in the simulator)."
    }
'
