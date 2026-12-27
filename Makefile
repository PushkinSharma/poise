APP_NAME := Poise
BUILD_DIR ?= /private/tmp/PoiseBuild
INSTALL_DIR ?= $(HOME)/Applications
MODULE_CACHE_DIR := $(BUILD_DIR)/ModuleCache
APP_DIR := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS_DIR := $(APP_DIR)/Contents
MACOS_DIR := $(CONTENTS_DIR)/MacOS
RESOURCES_DIR := $(CONTENTS_DIR)/Resources
EXECUTABLE := $(MACOS_DIR)/$(APP_NAME)
SOURCES := $(shell find Sources -name '*.swift')
CORE_SOURCES := $(wildcard Sources/Core/*.swift)
# Ad-hoc signatures change with every build, which makes macOS forget the camera permission.
# Pinning the designated requirement to the bundle ID keeps the permission across rebuilds.
# The app used to be called FaceMonitor. Keeping its ID keeps permissions, settings and calibration.
BUNDLE_ID := local.pushkin.FaceMonitor
CODESIGN := codesign --force --sign - --identifier $(BUNDLE_ID) -r='designated => identifier "$(BUNDLE_ID)"'

.PHONY: all build run test clean install

all: build

build: $(EXECUTABLE)

$(EXECUTABLE): $(SOURCES) Info.plist
	mkdir -p "$(MACOS_DIR)" "$(RESOURCES_DIR)" "$(MODULE_CACHE_DIR)"
	cp Info.plist "$(CONTENTS_DIR)/Info.plist"
	CLANG_MODULE_CACHE_PATH="$(abspath $(MODULE_CACHE_DIR))" swiftc -O -target arm64-apple-macosx14.0 \
		$(SOURCES) \
		-o "$(EXECUTABLE)"
	xattr -cr "$(APP_DIR)"
	$(CODESIGN) "$(APP_DIR)"

run: build
	open "$(APP_DIR)"

test:
	mkdir -p "$(MODULE_CACHE_DIR)"
	CLANG_MODULE_CACHE_PATH="$(abspath $(MODULE_CACHE_DIR))" swiftc -O $(CORE_SOURCES) Tests/main.swift -o "$(BUILD_DIR)/tests"
	"$(BUILD_DIR)/tests"

install: build
	mkdir -p "$(INSTALL_DIR)"
	-pkill -f "$(INSTALL_DIR)/FaceMonitor.app/Contents/MacOS/FaceMonitor"
	rm -rf "$(INSTALL_DIR)/FaceMonitor.app"
	-pkill -f "$(INSTALL_DIR)/$(APP_NAME).app/Contents/MacOS/$(APP_NAME)"
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	ditto "$(APP_DIR)" "$(INSTALL_DIR)/$(APP_NAME).app"
	xattr -cr "$(INSTALL_DIR)/$(APP_NAME).app"
	$(CODESIGN) "$(INSTALL_DIR)/$(APP_NAME).app"

clean:
	rm -rf "$(BUILD_DIR)"
