APP := build/Periphery.app
INSTALL_DIR := $(HOME)/Applications

.PHONY: build app run install test demo clean

build:
	swift build

test:
	swift run CoreChecks

app:
	./scripts/build-app.sh

# Run the bundled app from build/ (quits any running copy first).
run: app
	-pkill -x Periphery; sleep 0.3
	open $(APP)

install: app
	-pkill -x Periphery; sleep 0.3
	mkdir -p $(INSTALL_DIR)
	rm -rf $(INSTALL_DIR)/Periphery.app
	cp -R $(APP) $(INSTALL_DIR)/
	open $(INSTALL_DIR)/Periphery.app

# Runs against a generated sample calendar, without touching your real config.
demo: app
	-pkill -x Periphery; sleep 0.3
	PERIPHERY_CONFIG=$$(./scripts/demo-feed.py) $(APP)/Contents/MacOS/Periphery &

clean:
	rm -rf .build build
