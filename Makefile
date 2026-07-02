APP_NAME := FaceMonitor
BUILD_DIR ?= /private/tmp/FaceMonitorBuild
INSTALL_DIR ?= $(HOME)/Applications
MODULE_CACHE_DIR := $(BUILD_DIR)/ModuleCache
APP_DIR := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS_DIR := $(APP_DIR)/Contents
MACOS_DIR := $(CONTENTS_DIR)/MacOS
RESOURCES_DIR := $(CONTENTS_DIR)/Resources
EXECUTABLE := $(MACOS_DIR)/$(APP_NAME)
SOURCES := $(shell find Sources -name '*.swift')

.PHONY: all build run clean install

all: build

build: $(EXECUTABLE)

$(EXECUTABLE): $(SOURCES) Info.plist
	mkdir -p "$(MACOS_DIR)" "$(RESOURCES_DIR)" "$(MODULE_CACHE_DIR)"
	cp Info.plist "$(CONTENTS_DIR)/Info.plist"
	CLANG_MODULE_CACHE_PATH="$(abspath $(MODULE_CACHE_DIR))" swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
		-framework AppKit \
		-framework AVFoundation \
		-framework CoreImage \
		-framework UserNotifications \
		-framework Vision \
		$(SOURCES) \
		-o "$(EXECUTABLE)"
	xattr -cr "$(APP_DIR)"
	codesign --force --sign - "$(APP_DIR)"

run: build
	open "$(APP_DIR)"

install: build
	mkdir -p "$(INSTALL_DIR)"
	ditto "$(APP_DIR)" "$(INSTALL_DIR)/$(APP_NAME).app"
	xattr -cr "$(INSTALL_DIR)/$(APP_NAME).app"
	codesign --force --sign - "$(INSTALL_DIR)/$(APP_NAME).app"

clean:
	rm -rf "$(BUILD_DIR)"
