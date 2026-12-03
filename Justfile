app := "build/Periphery.app"
install_dir := env("HOME") / "Applications"

# List recipes
default:
    @just --list

# Debug build of all targets
build:
    swift build

# Run the PeripheryCore checks
test:
    swift run CoreChecks

# Build and ad-hoc sign build/Periphery.app
app:
    ./scripts/build-app.sh

# Quit any running copy
[private]
quit:
    -pkill -x Periphery
    @sleep 0.3

# Build and launch from build/
run: app quit
    open {{app}}

# Build, copy to ~/Applications, and launch
install: app quit
    mkdir -p "{{install_dir}}"
    rm -rf "{{install_dir}}/Periphery.app"
    cp -R {{app}} "{{install_dir}}/"
    open "{{install_dir}}/Periphery.app"

# Launch against a generated sample calendar (leaves your real config alone)
demo: app quit
    PERIPHERY_CONFIG="$(./scripts/demo-feed.py)" {{app}}/Contents/MacOS/Periphery > /dev/null 2>&1 &

# Remove build products
clean:
    rm -rf .build build
