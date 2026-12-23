# Else exist specifically for clang
ifeq ($(CXX),g++)
    EXTRA_FLAGS = --no-gnu-unique
else
    EXTRA_FLAGS =
endif

CXXFLAGS ?= -O2
CXXFLAGS += -shared -fPIC -std=c++2b -Wno-c++11-narrowing
INCLUDES = `pkg-config --cflags pixman-1 libdrm hyprland libinput libudev wayland-server xkbcommon`
LIBS =

SRC = main.cpp tabDeco.cpp
TARGET = hypr-group-tabs.so

# The plugin compiles in the commit hash of the Hyprland headers it is built against (src/version.h, GIT_COMMIT_HASH), and at
# load it refuses a running Hyprland with another hash ("Version mismatch"). A Hyprland update changes that hash and nothing
# the plugin's own files show, so the build follows it: HASH_STAMP holds the hash of the last build and is rewritten (the .so
# rebuilt) only when the headers' hash differs. The headers are wherever pkg-config's hyprland.pc says (here hyprpm's root).
HYPR_SRC_DIR  := $(patsubst -I%,%,$(filter %/hyprland/src,$(shell pkg-config --cflags-only-I hyprland)))
HYPR_VERSION_H = $(HYPR_SRC_DIR)/version.h
HASH_STAMP     = .hyprland-hash
hash_of        = sed -n 's/^\#define GIT_COMMIT_HASH *"\(.*\)"/\1/p'
# The hash Hyprland compares is NOT the commit alone: PluginAPI.hpp's __hyprland_api_get_client_hash() is
# <commit>_aq_<x.y>_hu_<x.y>_hg_<x.y>_hc_<x.y>_hlg_<x.y> (the libraries' versions without the patch), so a library update
# under the same Hyprland commit (hyprgraphics 0.7 -> 0.8 with hyprland 0.57.2-3, 2026-12-08) is a mismatch too. The stamp
# holds both, and either moving rebuilds.
HYPR_LIBS      = aquamarine hyprutils hyprgraphics hyprcursor hyprlang
libs_of        = pkg-config --modversion $(HYPR_LIBS) | sed 's/\.[^.]*$$//' | paste -sd' '

all: $(TARGET)

$(TARGET): $(SRC) $(wildcard *.hpp) $(HASH_STAMP)
	$(CXX) $(CXXFLAGS) $(LDFLAGS) $(EXTRA_FLAGS) $(INCLUDES) $(SRC) -o $@ $(LIBS)

$(HASH_STAMP): FORCE
	@h=$$($(hash_of) "$(HYPR_VERSION_H)"); \
	 [ -n "$$h" ] || { echo "no GIT_COMMIT_HASH in $(HYPR_VERSION_H): are the hyprland headers installed?" >&2; exit 1; }; \
	 l=$$($(libs_of)) || { echo "pkg-config cannot read $(HYPR_LIBS)" >&2; exit 1; }; h="$$h libs $$l"; \
	 [ "$$h" = "$$(cat $@ 2>/dev/null)" ] || { echo "$$h" > $@; echo "Hyprland headers are $$h: building for them"; }

# The four hashes that must agree, read only: the headers, the running Hyprland, this build, the installed copy.
status:
	@echo "headers   $$($(hash_of) "$(HYPR_VERSION_H)")  ($(HYPR_VERSION_H))"
	@echo "running   $$(hyprctl -j version 2> /dev/null | sed -n 's/.*"commit": *"\([0-9a-f]*\)".*/\1/p')  (hyprctl version)"
	@echo "built     $$(strings $(TARGET) 2> /dev/null | grep -m1 -E '^[0-9a-f]{40}$$')  ($(TARGET))"
	@echo "installed $$(strings $(DEST)/$(TARGET) 2> /dev/null | grep -m1 -E '^[0-9a-f]{40}$$')  ($(DEST)/$(TARGET))"
	@echo "libs now  $$($(libs_of))  ($(HYPR_LIBS), major.minor: part of the hash too)"
	@echo "libs built $$(sed -n 's/.* libs //p' $(HASH_STAMP) 2> /dev/null)  ($(HASH_STAMP); empty = built before the libs were stamped)"

# The user's own layout for hand-built plugins (glasscope lives beside it).
# Not run by anyone but the user.
DEST = $(HOME)/.local/lib/hyprland-plugins/hypr-group-tabs

install: $(TARGET)
	install -Dm755 $(TARGET) $(DEST)/$(TARGET)

clean:
	rm -f ./$(TARGET) ./$(HASH_STAMP)

FORCE:

.PHONY: all clean install status FORCE
