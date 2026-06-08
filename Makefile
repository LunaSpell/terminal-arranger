APP_NAME := TerminalArranger
BUNDLE_ID := com.sackzero.TerminalArranger
LAUNCH_AGENT_LABEL := com.sackzero.terminal-arranger

BUILD_DIR := build
BUNDLE := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS := $(BUNDLE)/Contents
EXECUTABLE := $(CONTENTS)/MacOS/$(APP_NAME)
PLIST := $(CONTENTS)/Info.plist

INSTALL_DIR ?= $(HOME)/Applications
INSTALLED_BUNDLE := $(INSTALL_DIR)/$(APP_NAME).app
LAUNCH_AGENT := $(HOME)/Library/LaunchAgents/$(LAUNCH_AGENT_LABEL).plist
DIST_DIR := dist

SIGN_IDENTITY ?= -
SWIFTC ?= swiftc
CODESIGN ?= codesign
LIPO ?= lipo
PLISTBUDDY ?= /usr/libexec/PlistBuddy

.PHONY: all build universal open install install-app install-login start stop uninstall package clean lint

all: build

build: $(EXECUTABLE)

$(EXECUTABLE): TerminalArranger.swift Info.plist
	mkdir -p "$(CONTENTS)/MacOS"
	cp Info.plist "$(PLIST)"
	$(SWIFTC) -O TerminalArranger.swift -o "$(EXECUTABLE)" -framework AppKit -framework ApplicationServices -framework Carbon
	$(CODESIGN) --force --deep --sign "$(SIGN_IDENTITY)" "$(BUNDLE)"

universal:
	rm -rf "$(BUNDLE)"
	mkdir -p "$(CONTENTS)/MacOS" "$(BUILD_DIR)/universal"
	cp Info.plist "$(PLIST)"
	$(SWIFTC) -O TerminalArranger.swift -o "$(BUILD_DIR)/universal/$(APP_NAME)-arm64" -target arm64-apple-macos13.0 -framework AppKit -framework ApplicationServices -framework Carbon
	$(SWIFTC) -O TerminalArranger.swift -o "$(BUILD_DIR)/universal/$(APP_NAME)-x86_64" -target x86_64-apple-macos13.0 -framework AppKit -framework ApplicationServices -framework Carbon
	$(LIPO) -create "$(BUILD_DIR)/universal/$(APP_NAME)-arm64" "$(BUILD_DIR)/universal/$(APP_NAME)-x86_64" -output "$(EXECUTABLE)"
	$(CODESIGN) --force --deep --sign "$(SIGN_IDENTITY)" "$(BUNDLE)"

open: build
	open -g "$(BUNDLE)"

install: install-login start

install-app: build
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALLED_BUNDLE)"
	cp -R "$(BUNDLE)" "$(INSTALLED_BUNDLE)"

install-login: install-app
	mkdir -p "$(HOME)/Library/LaunchAgents"
	launchctl bootout "gui/$$(id -u)" "$(LAUNCH_AGENT)" 2>/dev/null || true
	rm -f "$(LAUNCH_AGENT)"
	plutil -create xml1 "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :Label string $(LAUNCH_AGENT_LABEL)" "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :ProgramArguments array" "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :ProgramArguments:0 string /usr/bin/open" "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :ProgramArguments:1 string -gj" "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :ProgramArguments:2 string $(INSTALLED_BUNDLE)" "$(LAUNCH_AGENT)"
	$(PLISTBUDDY) -c "Add :RunAtLoad bool true" "$(LAUNCH_AGENT)"
	plutil -lint "$(LAUNCH_AGENT)"
	launchctl bootstrap "gui/$$(id -u)" "$(LAUNCH_AGENT)"
	launchctl enable "gui/$$(id -u)/$(LAUNCH_AGENT_LABEL)"

start:
	open -gj "$(INSTALLED_BUNDLE)"

stop:
	launchctl bootout "gui/$$(id -u)" "$(LAUNCH_AGENT)" 2>/dev/null || true
	pkill -x "$(APP_NAME)" 2>/dev/null || true

uninstall: stop
	rm -rf "$(INSTALLED_BUNDLE)"
	rm -f "$(LAUNCH_AGENT)"

package: universal
	rm -rf "$(DIST_DIR)"
	mkdir -p "$(DIST_DIR)"
	ditto -c -k --keepParent "$(BUNDLE)" "$(DIST_DIR)/$(APP_NAME).zip"

lint:
	plutil -lint Info.plist
	$(SWIFTC) -parse TerminalArranger.swift -framework AppKit -framework ApplicationServices -framework Carbon

clean:
	rm -rf "$(BUILD_DIR)" "$(DIST_DIR)"
