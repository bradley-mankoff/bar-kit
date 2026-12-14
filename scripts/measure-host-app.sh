#!/bin/sh
# Measures how much memory one app showing all three Bars uses, beside the
# three Bars running today, and writes the numbers to a dated results file
# in this repo (measurement-results/host-app-memory-<date>.md by default, or
# $MEASURE_RESULTS_FILE, or the first argument).
#
# It builds the BarKitHost test app in release (`swift build -c release
# --product BarKitHost` from this package), puts it in two LSUIElement app
# bundles in the build folder — BarKitHostThree.app showing all three Bars,
# and BarKitHostOne.app, the same binary launched with `--only usage-bar` so
# it shows one Bar built the same way — and launches each bundle's executable
# from the build folder. Nothing is installed and nothing is made a login
# item; every launch is quit before the next, and a launch left running by a
# failure is quit by the exit trap.
#
# For each launch it waits for the app to settle ($MEASURE_SETTLE_SECONDS,
# default 5), then takes `footprint` of the launched pid. The launches are:
# the three-Bar app with its menus closed; with each menu opened in turn
# (`--open <source>`); with all three opened once each (`--open-all`, given
# $MEASURE_ALL_OPEN_EXTRA_SECONDS more, default 6, for the three openings);
# and the one-Bar app closed and with its menu open. It also takes the
# footprint of UsageBar, ArchonBar and MemoryBar as they run today, in the
# same measurement run, and writes the total beside the Host app's closed
# number and the difference between them.
#
# Opening a menu goes through the Host app's own launch argument, which
# opens a panel hosting that Bar's Popup under its menu bar item: the
# measurement drives no clicks on the person's screen. SwiftUI offers no
# way to open a MenuBarExtra's window from code, so the panel the argument
# opens is the Host app's own; what footprint measures either way is the
# same Popup drawn in the same process (see Sources/BarKitHost).
#
# The Mac's model and macOS version come from sysctl and sw_vers, and the
# date from `date`, so the results file says on what they were taken.
#
# Tests run this script with stand-ins for swift, footprint, codesign,
# sysctl and sw_vers on PATH and the MEASURE_* values above set to a
# temporary folder and short settles (Tests/MeasurementTests).
set -eu

package_path=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
build=${MEASURE_BUILD_DIR:-$package_path/.build/host-measurement}
settle=${MEASURE_SETTLE_SECONDS:-5}
all_open_extra=${MEASURE_ALL_OPEN_EXTRA_SECONDS:-6}
measure_date=$(date +%Y-%m-%d)
results_file=${MEASURE_RESULTS_FILE:-${1:-$package_path/measurement-results/host-app-memory-$measure_date.md}}

apps_dir=$build/apps
logs_dir=$build/logs
mkdir -p "$apps_dir" "$logs_dir" "$(dirname -- "$results_file")"

launched_pid=
# Quits the Host app this script launched, if it is still running: the
# measurement never leaves a test app behind, on failure any more than on
# success.
quit_launched() {
	if [ -n "$launched_pid" ]; then
		kill "$launched_pid" 2>/dev/null || true
		wait "$launched_pid" 2>/dev/null || true
		launched_pid=
	fi
}
trap quit_launched EXIT

swift build -c release --package-path "$package_path" --scratch-path "$build" --product BarKitHost

# Puts the built BarKitHost binary in an LSUIElement bundle named $1 with
# bundle identifier $2, in the build folder, signed ad hoc so macOS opens
# it. The bundle is only ever launched from here, never installed.
make_app() {
	app=$apps_dir/$1.app
	mkdir -p "$app/Contents/MacOS"
	cp -f "$build/release/BarKitHost" "$app/Contents/MacOS/BarKitHost"
	chmod +x "$app/Contents/MacOS/BarKitHost"
	cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>BarKitHost</string>
	<key>CFBundleIdentifier</key><string>$2</string>
	<key>CFBundleName</key><string>$1</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
	codesign --force --sign - "$app"
}

make_app BarKitHostThree com.example.bar-kit-host-three
make_app BarKitHostOne com.example.bar-kit-host-one

# The footprint figure on footprint's summary line for one process: the
# number and unit after "Footprint:", such as "52 MB".
footprint_figure() {
	awk '/Footprint:/ { for (i = 1; i <= NF; i++) if ($i == "Footprint:") { print $(i + 1) " " $(i + 2); exit } }'
}

# The footprint of the process named $1, by name.
footprint_of_name() {
	footprint -p "$1" | footprint_figure
}

# Launches the bundle at $1 with the rest of the arguments, waits $2
# seconds for it to settle, prints its footprint figure, and quits it. A
# launch that is not still running after the settle is a failed
# measurement, not a number.
measure_launch() {
	app_binary=$1
	wait_seconds=$2
	shift 2
	label=$(basename -- "$app_binary")
	"$app_binary" "$@" >"$logs_dir/$label.log" 2>&1 &
	launched_pid=$!
	sleep "$wait_seconds"
	if ! kill -0 "$launched_pid" 2>/dev/null; then
		echo "measure-host-app.sh: $app_binary $* did not stay running; see $logs_dir/$label.log" >&2
		exit 1
	fi
	figure=$(footprint "$launched_pid" | footprint_figure)
	quit_launched
	printf '%s\n' "$figure"
}

# The number in MB of a footprint figure such as "52 MB": a figure in
# KB counts as that many thousandths of a MB, so a total built from
# these numbers is honest whatever footprint prints.
to_mb() {
	awk -v figure="$1" 'BEGIN { split(figure, parts, " "); printf "%g", (parts[2] == "KB") ? parts[1] / 1024 : parts[1] }'
}

rows=
add_row() {
	rows="$rows| $1 | $2 | $3 |
"
}

# Today's three Bars first, so their numbers are taken in the same minute
# as the Host app's: the launches below take well under a minute in all.
usage_today=$(footprint_of_name UsageBar)
archon_today=$(footprint_of_name ArchonBar)
memory_today=$(footprint_of_name MemoryBar)
add_row UsageBar "running today" "$usage_today"
add_row ArchonBar "running today" "$archon_today"
add_row MemoryBar "running today" "$memory_today"

three_app=$apps_dir/BarKitHostThree.app/Contents/MacOS/BarKitHost
one_app=$apps_dir/BarKitHostOne.app/Contents/MacOS/BarKitHost

three_closed=$(measure_launch "$three_app" "$settle")
add_row "Host app, three Bars" "closed" "$three_closed"
for source in usage-bar archon-bar memory-bar; do
	figure=$(measure_launch "$three_app" "$settle" --open "$source")
	add_row "Host app, three Bars" "$source open" "$figure"
done
all_open_wait=$((settle + all_open_extra))
all_opened=$(measure_launch "$three_app" "$all_open_wait" --open-all)
add_row "Host app, three Bars" "all three opened once each" "$all_opened"
one_closed=$(measure_launch "$one_app" "$settle" --only usage-bar)
add_row "Host app, one Bar" "closed" "$one_closed"
one_open=$(measure_launch "$one_app" "$settle" --only usage-bar --open usage-bar)
add_row "Host app, one Bar" "usage-bar open" "$one_open"

today_total_mb=$(
	for figure in "$usage_today" "$archon_today" "$memory_today"; do
		to_mb "$figure"
		printf '\n'
	done | awk '{ total += $1 } END { printf "%g", total }'
)
three_closed_mb=$(to_mb "$three_closed")
difference_mb=$(awk -v today="$today_total_mb" -v host="$three_closed_mb" 'BEGIN { printf "%g", today - host }')

mac_model=$(sysctl -n hw.model)
mac_cpu=$(sysctl -n machdep.cpu.brand_string)
macos_version=$(sw_vers -productVersion)
macos_build=$(sw_vers -buildVersion)

{
	printf '# Host app memory measurement\n\n'
	printf -- '- Date: %s\n' "$measure_date"
	printf -- '- Mac model: %s (%s)\n' "$mac_model" "$mac_cpu"
	printf -- '- macOS version: %s (%s)\n' "$macos_version" "$macos_build"
	printf -- '- Host app: BarKitHostThree.app (three Bars, one process), BarKitHostOne.app (one Bar, the same binary with --only usage-bar), each measured with footprint of its launched pid after settling\n\n'
	printf '| App | Popup | Footprint |\n'
	printf '|---|---|---|\n'
	printf '%s' "$rows"
	printf '\nToday'\''s three Bars total: %s MB\n' "$today_total_mb"
	printf 'Host app, three Bars, menus closed: %s\n' "$three_closed"
	printf 'Difference, today'\''s total minus the Host app closed: %s MB\n' "$difference_mb"
} >"$results_file"

echo "Wrote $results_file"
