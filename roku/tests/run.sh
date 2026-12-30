#!/bin/bash
# Run the golden-vector tests off-device in the RokuCommunity brs interpreter.
# The interpreter is a first check only: it gets some LongInteger operations
# wrong, and the port avoids those, but a pass here is confirmed on a TV with
# `scripts/deploy.sh --test`.
#
# The port lives at roku/ in the Nostalgex repo. data/ holds symlinks to the
# repo root's channels.json, channels-memberships.json and franchises.json, and
# tests/vectors/ is generated here, on every run, from the same tree's JS
# engine, so the port is always checked against the code and data it ships
# next to. An outside $NOSTALGEX_DIR is ignored: the vectors and data/ must
# come from one tree.
set -euo pipefail
cd "$(dirname "$0")/.."
upstream=$(cd .. && pwd)
for f in channels.json channels-memberships.json franchises.json; do
    [ -f "data/$f" ] || { echo "FAIL data/$f does not resolve; it links to the repo root's $f" >&2; exit 1; }
done
# Upstream's own builder, filter, ratings, WATERSHED, music titles and seasons must pass their golden files, or
# the files prove nothing, and its collections module its own smoke test, or
# the vectors from it don't.
(cd "$upstream" && node scripts/nostalgex-franchise-smoke.mjs && node scripts/nostalgex-filter-golden-smoke.mjs && node scripts/nostalgex-rating-smoke.mjs && node scripts/nostalgex-watershed-smoke.mjs && node scripts/nostalgex-music-title-smoke.mjs && node scripts/nostalgex-collections-smoke.mjs && node scripts/nostalgex-season-smoke.mjs)
NOSTALGEX_DIR=$upstream node tests/gen-vectors.mjs
# The grep guards (no secret in a print, saved data only through NxRegSection and
# NxCacheRoot, no variable named m or run): tests/tools/check-guards.sh.
bash tests/tools/check-guards.sh

python3 tests/tools/check-includes.py
# A name an if / while condition reads but this path never assigned stops the app
# on a TV and passes every other check (SettingsView, 2026-10-27).
python3 tests/tools/check-uninit.py
# A merge that dropped a suite from a list, repeated a line or kept both sides of a
# key (tests/pr-check.sh runs the same two, so they also run on a push to main).
python3 tests/tools/check-testlists.py
python3 tests/tools/check-dupkeys.py
# An observer callback reading a node its component clears stops the app in the debugger.
python3 tests/tools/check-observers.py
bash tests/stamp-test.sh

brs=$(npx -y -p @rokucommunity/brs@0.47.6 -c 'command -v brs')

# The components never run here, so a parse error in one (a reserved word
# such as `box` or `pos` as a name) would show only on a TV: parse each, all
# at once.
# getconf, not nproc: macOS has no nproc.
cpus=$(getconf _NPROCESSORS_ONLN)
# One interpreter takes up to 1.7 GB, so at most one per 2 GB free: 20 at once
# filled a 31 GB Linux desktop and the kernel killed the desktop, not them
# (2026-10-25). Free memory is MemAvailable on Linux. macOS has no
# /proc/meminfo: there it is vm_stat's free, inactive and purgeable pages, as
# the whole RAM still started 12 at once on a 24 GB Mac (#168). If neither
# gives a number, it is the whole RAM.
mem_mb=0
if [ -r /proc/meminfo ]; then
    mem_mb=$(awk '/^MemAvailable:/ { print int($2 / 1024) }' /proc/meminfo)
elif command -v vm_stat >/dev/null 2>&1; then
    mem_mb=$(vm_stat | awk '
        /page size of/ { for (i = 1; i < NF; i++) if ($i == "of") size = $(i + 1) }
        /^Pages (free|inactive|purgeable):/ { pages += $NF }
        END { if (size > 0) print int(pages * size / 1048576); else print 0 }')
fi
if [ "${mem_mb:-0}" -le 0 ]; then
    mem_mb=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1048576 ))
fi
jobs=$cpus
if [ "${mem_mb:-0}" -gt 0 ] && [ $((mem_mb / 2048)) -lt "$jobs" ]; then
    jobs=$((mem_mb / 2048))
    [ "$jobs" -gt 0 ] || jobs=1
fi
jobs=${NX_TEST_JOBS:-$jobs}
# If the guess is still wrong, the tests die first: on Linux every process
# from here on is the kernel's first pick, and with a systemd user session the
# interpreters run in a scope held to the memory free now, with no swap.
echo 1000 2>/dev/null >/proc/self/oom_score_adj || true
# --expand-environment=no (systemd 254 and later) keeps systemd-run off the
# $ in the sh -c scripts; an older systemd runs the pools without the scope.
scope=(systemd-run --user --scope -q --expand-environment=no)
scoped=0
[ "${mem_mb:-0}" -gt 0 ] && "${scope[@]}" true 2>/dev/null && scoped=1
pool() {
    if [ "$scoped" = 1 ]; then
        "${scope[@]}" -p MemoryMax="${mem_mb}M" -p MemorySwapMax=0 "$@"
    else
        "$@"
    fi
}
echo "tests: $jobs at a time ($cpus CPU threads, ${mem_mb:-?} MB free, memory scope $scoped)"
bad=$(printf '%s\0' components/*.brs | pool xargs -0 -P "$jobs" -I{} sh -c '
    "$1" --root . "$2" 2>&1 | grep -q "Error occurred parsing" && echo "$2"' _ "$brs" {} || true)
if [ -n "$bad" ]; then
    for f in $bad; do
        echo "FAIL $f doesn't parse:" >&2
        "$brs" --root . "$f" 2>&1 | grep -v "^Warning: XML" | head -5 >&2
    done
    exit 1
fi

# Each suite in tests/main.brs runs in its own interpreter, all at once, and
# the slowest split across several: the filter vectors by channel (345 s
# in one), the QR codes by case (71 s), the coverage cases by case (#207).
# out/test-parts/<part>.brs defines
# NxTestShard for that interpreter. The suites are read from main.brs, so
# none is left out. Plain variables, not an associative array: macOS's
# /bin/bash is 3.2.
filter_parts=${NX_FILTER_SHARDS:-10}
qr_parts=${NX_QR_SHARDS:-4}
coverage_parts=${NX_COVERAGE_SHARDS:-7}
parts=out/test-parts
rm -rf "$parts" && mkdir -p "$parts"
suites=$(grep -oE 'NxTestWants\("[a-z-]+"\)' tests/main.brs | sed -E 's/.*"(.*)".*/\1/')
[ -n "$suites" ] || { echo "FAIL no NxTestWants suites found in tests/main.brs" >&2; exit 1; }
for suite in $suites; do
    case $suite in
        filter) n=$filter_parts ;;
        qr) n=$qr_parts ;;
        coverage) n=$coverage_parts ;;
        *) n=1 ;;
    esac
    [[ $n =~ ^[1-9][0-9]*$ ]] || { echo "FAIL $suite would split into '$n' parts; give 1 or more" >&2; exit 1; }
    for i in $(seq 0 $((n - 1))); do
        printf 'function NxTestShard() as Dynamic\n    return { suite: "%s", index: %d, count: %d }\nend function\n' "$suite" "$i" "$n" >"$parts/$suite-$i.brs"
    done
done
files=(tests/main.brs tests/runtime-interpreter.brs tests/ScheduleTests.brs tests/FilterTests.brs tests/FilterGoldenTests.brs tests/RatingGoldenTests.brs tests/WatershedGoldenTests.brs tests/MusicTitleGoldenTests.brs tests/AudioPickGoldenTests.brs tests/GuideTimeoutTests.brs tests/GuideTimeCursorTests.brs tests/GuideStripesTests.brs tests/LineupTests.brs tests/ScheduleDSTGoldenTests.brs tests/ScheduleParityGoldenTests.brs tests/FilmRotationTests.brs tests/EpisodeOrderTests.brs tests/FranchiseTests.brs tests/FranchiseGuideTests.brs tests/EnrichmentTests.brs tests/SubtitleTests.brs tests/SrtTests.brs tests/GuideNavTests.brs tests/ColdBootSeedTests.brs tests/TuneQueueTests.brs tests/AdvanceTests.brs tests/FallbackTests.brs tests/SleepTimerTests.brs tests/DeepLinkTests.brs tests/CollectionTests.brs tests/FranchiseLineupTests.brs tests/ServerChoiceTests.brs tests/ServerResolveTests.brs tests/SnapshotTests.brs tests/StallTests.brs tests/SeasonalTests.brs tests/MediaBrowserTests.brs tests/SignInFlowTests.brs tests/QrTests.brs tests/VersionTests.brs tests/PlexAudioTests.brs tests/PlexSubtitlesTests.brs tests/PosterTests.brs tests/RescanTests.brs tests/CoverageTests.brs tests/LaunchGuardTests.brs tests/LastChannelTests.brs tests/LiveChannelsTests.brs tests/CountryRuleTests.brs tests/HiddenLibrariesTests.brs tests/LibraryPickerGoldenTests.brs tests/WeatherTests.brs tests/ScanGapTests.brs tests/MemoryBudgetTests.brs tests/LibrarySectionsTests.brs tests/LoadStateTests.brs tests/DolbyVisionTests.brs tests/DailyRefreshTests.brs tests/SmallLibraryTests.brs tests/MultiServerFilterTests.brs tests/FilterCaseTests.brs tests/ReportTests.brs tests/PlaybackInfoTests.brs tests/StreamQualityTests.brs tests/Utf8RepairTests.brs tests/CrossChannelTests.brs tests/SettingsChannelsTests.brs tests/SettingsRailTests.brs tests/ChannelsMissingTests.brs tests/DesignTokensTests.brs tests/GuideLookTests.brs source/plex/PlexPoster.brs source/plex/ServerChoice.brs source/plex/ServerResolve.brs source/plex/LibrarySnapshot.brs source/plex/PlexLibrary.brs source/plex/PlexApi.brs source/plex/PlexPlayback.brs source/util/*.brs source/schedule/*.brs source/filter/*.brs source/guide/*.brs source/franchise/*.brs source/enrich/*.brs source/subtitles/*.brs source/collections/*.brs source/mediabrowser/*.brs source/ui/*.brs source/weather/*.brs)
# $jobs parts at a time ($NX_TEST_JOBS overrides), the slowest first, so the
# small ones fill in around them and the run doesn't wait on one started late.
# How long each part took is kept in out/test-times.tsv (part, seconds) from
# the run before; a part it doesn't list goes first, and with no file (a fresh
# checkout, CI) the split suites' parts go first, as before.
times=out/test-times.tsv
export brs
{
    if [ -s "$times" ]; then
        for part in "$parts"/*.brs; do
            name=$(basename "${part%.brs}")
            t=$(awk -F '\t' -v n="$name" '$1 == n { print $2 }' "$times")
            printf '%s\t%s\n' "${t:-999999}" "$part"
        done | sort -t "$(printf '\t')" -k1,1nr | cut -f2
    else
        ls "$parts"/filter-*.brs "$parts"/qr-*.brs "$parts"/coverage-*.brs
        ls "$parts"/*.brs | grep -v -e /filter- -e /qr- -e /coverage-
    fi
} | pool xargs -P "$jobs" -I{} sh -c 'start=$(date +%s); "$brs" --root . "$@" "$0" >"${0%.brs}.log" 2>&1; echo $(( $(date +%s) - start )) >"${0%.brs}.secs"' {} "${files[@]}" || true
for part in "$parts"/*.brs; do
    [ -f "${part%.brs}.secs" ] && printf '%s\t%s\n' "$(basename "${part%.brs}")" "$(cat "${part%.brs}.secs")"
done | sort -t "$(printf '\t')" -k2,2nr >"$times.new" && mv "$times.new" "$times"
echo "slowest parts (seconds): $(head -5 "$times" | tr '\t\n' ' ,')"
# A part that crashed has no ALL TESTS PASSED line, so the check below fails it.
failed=0
for part in "$parts"/*.brs; do
    log=${part%.brs}.log
    grep -v '^ALL TESTS PASSED$' "$log"
    grep -qx 'ALL TESTS PASSED' "$log" || { echo "FAIL part $(basename "${part%.brs}") did not pass (full output in $log)" >&2; failed=1; }
done
[ "$failed" = 0 ] || { echo "TESTS FAILED"; exit 1; }
echo "ALL TESTS PASSED"
