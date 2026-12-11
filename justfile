# `default` pipes `just --list` through a small stock-perl filter that clips long recipe
# docs to your terminal width (…) instead of wrapping. Self-contained — no external files;
# falls back to plain `just --list` where perl is absent. Edit the recipes below, not this.
# List available recipes
default:
    @if command -v perl >/dev/null 2>&1; then just --color always --list | perl -CS -Mutf8 -lpe 'BEGIN{($w)=`stty size 2>/dev/null </dev/tty`=~/ (\d+)/; $w||=100; $col=(-t STDOUT && !exists $ENV{NO_COLOR})} s/\e\[[0-9;]*m//g unless $col; (my $v=$_)=~s/\e\[[0-9;]*m//g; if(length($v)>$w){my($o,$n)=("",0); while(length && $n<$w-1){ if($col && s/^(\e\[[0-9;]*m)//){$o.=$1}else{s/^(.)//;$o.=$1;$n++} } $_=$o."…".($col?"\e[0m":"")}'; else just --list; fi

# Run the unit tests
test:
    swift test

# Pre-merge gate: lint the installer, build everything and run the tests
gate:
    shellcheck install.sh
    swift build
    swift test

app := "build/roneo.app"
info_plist := "Support/Info.plist"

# Render Support/AppIcon.icns and the README's icon.png from the Support/icon.svg master
icons:
    plate icon --icns Support/AppIcon.icns --png 256:Support/icon.png Support/icon.svg

# Build build/roneo.app (version from VERSION, Sparkle embedded; signed with APPLE_SIGNING_IDENTITY, else the keychain's Developer ID, else ad-hoc)
bundle:
    #!/usr/bin/env bash
    set -euo pipefail
    swift build -c release --product Roneo
    bin=$(swift build -c release --show-bin-path)
    rm -rf {{app}}
    mkdir -p {{app}}/Contents/MacOS {{app}}/Contents/Resources {{app}}/Contents/Frameworks
    cp "$bin/Roneo" {{app}}/Contents/MacOS/Roneo
    cp Support/AppIcon.icns {{app}}/Contents/Resources/AppIcon.icns
    install_name_tool -add_rpath @executable_path/../Frameworks {{app}}/Contents/MacOS/Roneo
    ditto "$bin/Sparkle.framework" {{app}}/Contents/Frameworks/Sparkle.framework
    cp {{info_plist}} {{app}}/Contents/Info.plist
    plutil -replace CFBundleShortVersionString -string "$(cat VERSION)" {{app}}/Contents/Info.plist
    plutil -replace CFBundleVersion -string "$(cat VERSION)" {{app}}/Contents/Info.plist
    # Inside-out: each nested Sparkle helper before the framework, the framework before the app.
    # Unset APPLE_SIGNING_IDENTITY → this Mac's Developer ID when the keychain has one: its designated
    # requirement is bundle id + team, stable across builds, so privacy grants (folder access) survive
    # a rebuild. An ad-hoc signature's is the cdhash — every rebuild is a new app to TCC.
    identity=${APPLE_SIGNING_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application: /&&!f{print $2;f=1}' || true)}
    ts=--timestamp; [ -n "${APPLE_SIGNING_IDENTITY:-}" ] || ts=--timestamp=none
    if [ -n "$identity" ]; then
        sign=(codesign --force --options runtime "$ts" --sign "$identity")
    else
        sign=(codesign --force --sign -)
    fi
    sparkle={{app}}/Contents/Frameworks/Sparkle.framework
    "${sign[@]}" "$sparkle/Versions/B/XPCServices/Installer.xpc"
    "${sign[@]}" --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
    "${sign[@]}" "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"
    "${sign[@]}" {{app}}

# Print the directory holding Sparkle's sign_update and generate_keys (resolving packages first)
sparkle-bin:
    @swift package resolve >/dev/null
    @echo "{{justfile_directory()}}/.build/artifacts/sparkle/Sparkle/bin"

# Write the test PDFs into build/fixtures: long (pages, default 600), two-page, six-page, landscape, label sheet, locked (password roneo), no-assembly (opens freely, page editing forbidden; needs qpdf)
fixtures pages="600":
    swift scripts/fixtures.swift build/fixtures {{pages}}

# Build and launch the local bundle
run: bundle quit
    @just launch {{app}}

# Install to /Applications and launch
install: bundle quit
    rm -rf /Applications/roneo.app
    cp -R {{app}} /Applications/roneo.app
    @# records the commit this build came from (with -dirty for uncommitted changes), so an installer can tell whether a release is newer before replacing it
    xattr -w com.lockyc.build-commit "$(git rev-parse HEAD)$([ -n "$(git status --porcelain)" ] && echo -dirty)" /Applications/roneo.app
    @just launch /Applications/roneo.app

# Quits any running Roneo, force-killing one still alive after 3s.
[private]
quit:
    #!/usr/bin/env bash
    killall Roneo 2>/dev/null || exit 0
    for _ in {1..30}; do pgrep -x Roneo >/dev/null || exit 0; sleep 0.1; done
    killall -9 Roneo 2>/dev/null
    while pgrep -x Roneo >/dev/null; do sleep 0.1; done

# Opens the app at `path`, retrying for up to 5s: LaunchServices keeps a quit Roneo on its
# books briefly after the process is gone, and `open` fails with error -600 until it lets go.
[private]
launch path:
    #!/usr/bin/env bash
    for _ in {1..20}; do open "{{path}}" 2>/dev/null && exit 0; sleep 0.25; done
    open "{{path}}"

# Median first-draw-ms of build/roneo.app over 5 hidden launches on FILE (never shows a window; leaves any other Roneo running)
perf file: bundle
    #!/usr/bin/env bash
    set -euo pipefail
    app="{{justfile_directory()}}/{{app}}"
    exe="$app/Contents/MacOS/Roneo"
    out=$(mktemp)
    pid=""
    # Only the instance this run launched is ever signalled.
    trap 'rm -f "$out"; [ -z "$pid" ] || kill "$pid" 2>/dev/null || true' EXIT
    runs=()
    for _ in 1 2 3 4 5; do
        : > "$out"
        before=$(pgrep -f -- "$exe" || true)
        open -g -j -n --env RONEO_PERF=1 --stdout "$out" -a "$app" "{{file}}"
        pid=""
        for _ in {1..50}; do
            pid=$(pgrep -f -- "$exe" | grep -v -x -F -e "${before:-none}" | head -n 1 || true)
            [ -n "$pid" ] && break
            sleep 0.1
        done
        [ -n "$pid" ] || { echo "perf: the launched instance never appeared" >&2; exit 1; }
        for _ in {1..100}; do grep -q first-draw-ms "$out" && break; sleep 0.1; done
        grep -q first-draw-ms "$out" || { echo "perf: no first-draw-ms within 10 s" >&2; exit 1; }
        runs+=("$(awk '/first-draw-ms/{print $2}' "$out")")
        for _ in {1..50}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        kill "$pid" 2>/dev/null || true
        pid=""
    done
    printf '%s\n' "${runs[@]}" | tr '\n' ' '; echo
    printf '%s\n' "${runs[@]}" | sort -n | awk '{a[NR]=$1} END{print "median first-draw-ms", a[int((NR+1)/2)]}'
