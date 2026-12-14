#!/bin/sh
# Builds a Bar in release and installs it as ~/Applications/<app name>.app, signed ad hoc so
# macOS opens it without a developer certificate, then gives it the login job that opens it
# at login and starts it again if it dies. Running it again after changing a source file
# rebuilds the app and reloads the job only when the new build differs, because launchd pins
# a loaded job to the binary it first saw (macOS 27).
#
# A Bar's own install.sh runs this script from the bar-kit checkout SwiftPM resolves for it
# (.build/checkouts/bar-kit in the Bar's checkout, after `swift package resolve`), passing:
#
#   install-bar.sh <app name> <label> <Bar checkout>
#       [--remove-old <older label> <older app>] ...
#       [--command <command name>] ...
#
# <app name> is the name of the Bar's executable product, as its bundle file name, its
# executable and its Info.plist name it, so the build must produce a product with that name.
# <label> is the Bar's one reverse-DNS name: the bundle identifier macOS sees and the login
# job's label. <Bar checkout> is the folder holding the Bar's Package.swift; the build lands
# in its own .build, which git ignores.
#
# Each --remove-old names an older install to take off the Mac once the build has succeeded:
# its login job label and its app file name in ~/Applications (such as OldBar.app). Its job is
# stopped and its plist and app deleted, so no old job can start the old app beside the new one.
# Nothing is removed when the build fails, so a Mac that cannot build keeps the app it has.
#
# Each --command names a built product, such as <source>-snapshot, to copy into ~/.local/bin.
#
# A second install of an unchanged build changes nothing and does not restart the job. A
# changed build replaces the binary beside the running app, signs the app so the stored
# checksum that says whether a build is new is sealed by the signature, writes the login job
# with the login shell's PATH read in a clean environment and escaped for the plist, then
# stops the old job, waits for launchd to let it go, and starts the new one.
set -eu

usage() {
	printf '%s\n' \
		"usage: install-bar.sh <app name> <label> <Bar checkout> [--remove-old <older label> <older app>] [--command <command name>] ..." >&2
}

if [ $# -lt 3 ]; then
	usage
	exit 2
fi
app_name=$1
label=$2
package_path=$3
shift 3
# The older installs to remove and the commands to copy, gathered while the rest of the
# arguments are read: one label and app a line, tab between them, and the command names, a
# name a word. A label, an app file name and a command name hold neither a tab nor a space.
tab=$(printf '\t')
old_installs=
commands=
while [ $# -gt 0 ]; do
	case $1 in
	--remove-old)
		if [ $# -lt 3 ]; then
			usage
			exit 2
		fi
		# An empty name, "." or ".." would make the removal take the whole
		# ~/Applications folder (or its parent), and a name with a slash is
		# a path rather than an app file name in ~/Applications: refuse
		# every one here, before any build, rather than deleting by mistake.
		case $3 in
		"" | "." | ".." | */*)
			usage
			exit 2
			;;
		esac
		old_installs="$old_installs$2$tab$3
"
		shift 3
		;;
	--command)
		if [ $# -lt 2 ]; then
			usage
			exit 2
		fi
		commands="$commands $2"
		shift 2
		;;
	*)
		usage
		exit 2
		;;
	esac
done

build=$package_path/.build
app=$HOME/Applications/$app_name.app
job=$HOME/Library/LaunchAgents/$label.plist
# The launchd domain this user's GUI session lives in, named once for the launchctl calls below.
launchd_domain="gui/$(id -u)"
# Whether a file does not already hold exactly this text, so a second install leaves what
# the first one wrote alone.
differs() { [ ! -f "$1" ] || [ "$(cat "$1")" != "$2" ]; }

# Whether launchd has this label's job loaded now. A loaded job starts its program even when
# the plist is gone, so this, not the plist's presence, is what says a job has to be stopped.
job_loaded() { launchctl print "$launchd_domain/$1" >/dev/null 2>&1; }

# Stops an older install's login job and deletes its plist and app, so no old job can start
# the old app beside the new one. The label and the app file name in ~/Applications are the
# two names that install left on the Mac. The test for the job also runs when the plist is
# already gone, because a job still loaded without one would start the deleted app until
# the next login.
remove_old_install() {
	old_label=$1
	old_app=$HOME/Applications/$2
	old_job=$HOME/Library/LaunchAgents/$old_label.plist
	if [ -e "$old_app" ] || [ -e "$old_job" ] || job_loaded "$old_label"; then
		launchctl bootout "$launchd_domain/$old_label" 2>/dev/null || true
		rm -rf "$old_app"
		rm -f "$old_job"
	fi
}

swift build -c release --package-path "$package_path" --scratch-path "$build"
built_binary=$build/release/$app_name
binary=$app/Contents/MacOS/$app_name
# What the installed app was built from. Its binary carries an ad hoc signature, so it no
# longer matches the build byte for byte; this record is what says whether a build is new.
stamp=$app/Contents/Resources/build-sha256
built_sha=$(shasum -a 256 "$built_binary" | cut -d' ' -f1)

# The older installs go once the build has succeeded, so a Mac that cannot build keeps the
# app it has.
if [ -n "$old_installs" ]; then
	printf '%s' "$old_installs" |
		while IFS=$tab read -r old_label old_app; do
			[ -n "$old_label" ] || continue
			remove_old_install "$old_label" "$old_app"
		done
fi

# The commands the Bar names, from the build that just succeeded, into ~/.local/bin. A
# command already there with this build's bytes is left alone, as a second install of an
# unchanged build leaves the app alone.
for command_name in $commands; do
	command_source=$build/release/$command_name
	command_dest=$HOME/.local/bin/$command_name
	mkdir -p "$(dirname "$command_dest")"
	if [ ! -f "$command_dest" ] || ! cmp -s "$command_source" "$command_dest"; then
		cp -f "$command_source" "$command_dest"
		chmod +x "$command_dest"
	fi
done

app_changed=0
if differs "$stamp" "$built_sha"; then
	app_changed=1
	mkdir -p "$(dirname "$binary")" "$(dirname "$stamp")"
	# Copied beside the app and moved into place, so a running app keeps the file it
	# started with until launchd stops it.
	cp -f "$built_binary" "$binary.new"
	mv -f "$binary.new" "$binary"
	cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>$app_name</string>
	<key>CFBundleIdentifier</key><string>$label</string>
	<key>CFBundleName</key><string>$app_name</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
	# The stamp is written before signing so the signature seals it, and removed if signing
	# fails, so the next install does this build again instead of keeping an unsigned app.
	printf '%s\n' "$built_sha" > "$stamp"
	codesign --force --sign - "$app" || { rm -f "$stamp"; exit 1; }
fi

# The PATH the login job carries, read once from the user's login shell as a non-interactive
# login shell (`-lc`, which reads ~/.zprofile), so a terminal's tools are found. When that
# shell prints no PATH, the PATH of the shell running this install is used instead. The login
# shell is read rather than the caller's PATH because this install also runs from a git hook
# inside an agent's shell, whose PATH carries agent-only folders. Even so, a login shell
# inherits its caller's environment, and the profile files only add folders in front of the
# inherited PATH, so the caller's folders would survive into it. The shell is therefore run
# with a cleaned environment (`env -i`) holding only the identity it needs and the system
# PATH, which the profile files then build on as they would for a terminal. The PATH is asked
# for between two unique markers and cut out from between them, so anything a profile file
# prints on its way to setting the PATH does not become part of the PATH. The closing marker
# matters even when the PATH is empty: without it, capturing the output strips the empty line
# and `getline` at the end of the output would print the opening marker itself. A login shell
# that fails or prints nothing leaves the job the install shell's PATH below, so its errors are
# silenced rather than failing an install that would otherwise have worked.
login_shell_path=
if [ -n "${SHELL:-}" ]; then
	login_shell_output=$(
		# shellcheck disable=SC2016 # $PATH is the login shell's, expanded there, not here.
		env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${LOGNAME:-}" SHELL="$SHELL" \
			PATH=/usr/bin:/bin:/usr/sbin:/sbin "$SHELL" -lc \
			'printf "\n__bar_kit_login_path_begin__\n%s\n__bar_kit_login_path_end__\n" "$PATH"' \
			2>/dev/null || true
	)
	login_shell_path=$(printf '%s\n' "$login_shell_output" |
		awk '/^__bar_kit_login_path_begin__$/{getline; path=$0; getline; if ($0 ~ /^__bar_kit_login_path_end__$/) print path; exit}')
fi
[ -n "$login_shell_path" ] || login_shell_path=$PATH
# The PATH as it appears inside the job's plist, where a bare &, < or > in a folder name
# would make a plist launchd cannot load. The & goes first, or the escapes themselves
# would be escaped again.
login_shell_path_escaped=$(printf '%s' "$login_shell_path" |
	sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')

job_plist=$(cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$label</string>
	<key>ProgramArguments</key>
	<array><string>$binary</string></array>
	<key>RunAtLoad</key><true/>
	<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
	<key>EnvironmentVariables</key>
	<dict><key>PATH</key><string>$login_shell_path_escaped</string></dict>
</dict>
</plist>
PLIST
)
mkdir -p "$(dirname "$job")"
job_changed=0
if differs "$job" "$job_plist"; then
	printf '%s\n' "$job_plist" > "$job"
	job_changed=1
fi
if [ "$app_changed" = 1 ] || [ "$job_changed" = 1 ]; then
	launchctl bootout "$launchd_domain/$label" 2>/dev/null || true
	# bootout returns before the job is gone; bootstrapping too early fails with 5.
	for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
		job_loaded "$label" || break
		sleep 0.1
	done
fi
job_loaded "$label" || launchctl bootstrap "$launchd_domain" "$job"
