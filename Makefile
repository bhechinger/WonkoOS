.PHONY: hugepages-inputs refresh-pwppp refresh-gigglesomething refresh-wabba-weewa refresh-packwiz boot switch build generations update build-deepthought deploy-deepthought boot-deepthought needs-reboot-deepthought build-bob deploy-bob boot-bob needs-reboot-bob build-wintermute deploy-wintermute boot-wintermute build-minecraft stage-minecraft deploy-minecraft rollback-minecraft
.PHONY: build-pwppp build-gigglesomething build-wabba-weewa stage-pwppp stage-gigglesomething stage-wabba-weewa deploy-pwppp deploy-gigglesomething deploy-wabba-weewa rollback-pwppp rollback-gigglesomething rollback-wabba-weewa

override SHELL := /bin/sh
override .SHELLFLAGS := -c
ifneq ($(wildcard /proc/sys/kernel/hostname),)
override HOST := $(firstword $(subst ., ,$(file </proc/sys/kernel/hostname)))
else
override HOST := $(shell /bin/hostname -s)
endif

define check-reboot
set -eu; \
need_reboot=false; \
for part in initrd kernel kernel-modules; do \
	new="$$(readlink "result/$$part")"; \
	booted="$$( $(2) "/run/booted-system/$$part")"; \
	if [ "$$new" != "$$booted" ]; then \
		echo "$$part changed"; \
		need_reboot=true; \
	fi; \
done; \
if "$$need_reboot"; then \
	echo "$(1): reboot required"; \
else \
	echo "$(1): reboot not required"; \
fi
endef

hugepages-inputs:
	./scripts/generate_hugepages_inputs.sh

ifneq ($(filter $(HOST),deepthought bob),)
refresh-pwppp refresh-gigglesomething refresh-wabba-weewa: refresh-%:
	cd systems/bob/minecraft/$* && nix shell ../../../..#nixosConfigurations.bob.pkgs.packwiz -c packwiz refresh
	@set -eu; \
	output="$$(nix build --impure --expr 'let pkgs = (builtins.getFlake (toString ./.)).nixosConfigurations.bob.pkgs; in pkgs.fetchPackwizModpack { src = ./systems/bob/minecraft/$*; side = "server"; packHash = pkgs.lib.fakeHash; }' --no-link 2>&1 || :)"; \
	hash="$$(printf '%s\n' "$$output" | sed -n 's/^ *got: *\(sha256-[A-Za-z0-9+/]\{43\}=\)$$/\1/p')"; \
	test -n "$$hash" || { printf '%s\n' "$$output" >&2; exit 1; }; \
	sed -i "/pname = \"$*-server\"/,/^  };/s|packHash = \".*\";|packHash = \"$$hash\";|" systems/bob/services/minecraft.nix; \
	echo "Updated $* packHash to $$hash"
else
refresh-pwppp refresh-gigglesomething refresh-wabba-weewa:
	$(error Only deepthought or bob may run this target (current host: $(HOST)).)
endif

refresh-packwiz: refresh-pwppp refresh-gigglesomething refresh-wabba-weewa

ifneq ($(filter $(HOST),deepthought bob wintermute),)
build: build-$(HOST)

switch: deploy-$(HOST)

boot: boot-$(HOST)

generations:
	./scripts/generations.sh "$(HOST)"

update:
	./scripts/update-flake.sh
else
build switch boot generations update:
	$(error Unsupported host '$(HOST)'; expected one of: deepthought bob wintermute.)
endif

ifeq ($(HOST),deepthought)
build-deepthought:
	nh os build -H deepthought . --no-nom
	nh home build . -c deepthought --no-nom

deploy-deepthought:
	nh os switch -H deepthought . --no-nom
	nh home switch . -c deepthought --no-nom

boot-deepthought:
	nh os boot -H deepthought . --no-nom

needs-reboot-deepthought:
	@$(call check-reboot,deepthought,readlink)
else
build-deepthought deploy-deepthought boot-deepthought needs-reboot-deepthought:
	$(error This target must run on deepthought (current host: $(HOST)).)
endif

ifneq ($(filter $(HOST),deepthought bob),)
build-bob:
	nh os build -H bob --diff never . --no-nom
	#nix copy --to ssh-ng://wonko@bob.4amlunch.net ./result
	#ssh wonko@bob.4amlunch.net nix store diff-closures /run/current-system "$$(readlink -f result)"

ifeq ($(HOST),bob)
deploy-bob:
	nh os switch -H bob --diff never . --no-nom

boot-bob:
	nh os boot -H bob --diff never . --no-nom

needs-reboot-bob:
	@$(call check-reboot,bob,readlink)
else
deploy-bob: build-bob
	NIX_SSHOPTS='-F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none' nix copy --no-check-sigs --to ssh-ng://wonko@bob.4amlunch.net ./result
	ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo --non-interactive "$$(readlink -f result)/bin/switch-to-configuration" switch

boot-bob: build-bob
	NIX_SSHOPTS='-F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none' nix copy --no-check-sigs --to ssh-ng://wonko@bob.4amlunch.net ./result
	ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo --non-interactive nix build --no-link --profile /nix/var/nix/profiles/system "$$(readlink -f result)"
	ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo --non-interactive "$$(readlink -f result)/bin/switch-to-configuration" boot

needs-reboot-bob:
	@$(call check-reboot,bob,ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net readlink)
endif
else
build-bob deploy-bob boot-bob needs-reboot-bob:
	$(error Only deepthought or bob may run this target (current host: $(HOST)).)
endif

ifeq ($(HOST),wintermute)
build-wintermute:
	nix build .\#homeConfigurations.wintermute.activationPackage --no-link --print-out-paths

deploy-wintermute:
	@set -eu; \
	generation="$$(nix build .\#homeConfigurations.wintermute.activationPackage --no-link --print-out-paths)"; \
	"$$generation/activate"
else ifeq ($(HOST),deepthought)
build-wintermute:
	@NIX_SSHOPTS='-F /dev/null -o BatchMode=yes' nix build --eval-store daemon --store ssh-ng://wonko@wintermute.lan .\#homeConfigurations.wintermute.activationPackage --no-link --print-out-paths

deploy-wintermute:
	@set -eu; \
	generation="$$(NIX_SSHOPTS='-F /dev/null -o BatchMode=yes' nix build --eval-store daemon --store ssh-ng://wonko@wintermute.lan .\#homeConfigurations.wintermute.activationPackage --no-link --print-out-paths)"; \
	ssh -F /dev/null -o BatchMode=yes -T wonko@wintermute.lan "$$generation/activate"
else
build-wintermute deploy-wintermute:
	$(error Only deepthought or wintermute may run this target (current host: $(HOST)).)
endif

boot-wintermute:
	$(error Wintermute uses Home Manager; make boot is unsupported.)

ifneq ($(filter $(HOST),deepthought bob),)
build-pwppp build-gigglesomething build-wabba-weewa: build-%: refresh-%
	nix build .#nixosConfigurations.bob.config.system.build.minecraftDeployments.$* --out-link result-minecraft-$*

stage-pwppp stage-gigglesomething stage-wabba-weewa: stage-%: build-%
	@new="$$(readlink -f result-minecraft-$*)"; \
	old="$$(ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net readlink -f /nix/var/nix/profiles/per-user/root/minecraft-$* 2>/dev/null || :)"; \
	if [ "$$new" = "$$old" ]; then \
		echo "$*: unchanged; skipping stage"; \
	else \
		nix copy --no-check-sigs --to ssh-ng://wonko@bob.4amlunch.net ./result-minecraft-$*; \
	fi

# Resolve web symlinks first: nix-env truncates unresolved store subpaths.
deploy-pwppp deploy-gigglesomething deploy-wabba-weewa: deploy-%: stage-%
	@set -eu; \
	new="$$(readlink -f result-minecraft-$*)"; \
	web="$$(readlink -e "$$new/web")"; \
	old_web="$$(ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net readlink -f /nix/var/nix/profiles/per-user/root/minecraft-site 2>/dev/null || :)"; \
	if [ "$$web" != "$$old_web" ]; then \
		ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo nix-env --profile /nix/var/nix/profiles/per-user/root/minecraft-site --set "$$web"; \
	fi; \
	old="$$(ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net readlink -f /nix/var/nix/profiles/per-user/root/minecraft-$* 2>/dev/null || :)"; \
	if [ "$$new" = "$$old" ]; then \
		echo "$*: unchanged; skipping deploy"; \
	else \
		ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo nix-env --profile /nix/var/nix/profiles/per-user/root/minecraft-$* --set "$$new" && \
		ssh -F /home/wonko/.ssh/config -o ControlMaster=no -o ControlPath=none -T wonko@bob.4amlunch.net sudo systemctl restart minecraft-server-$*.service; \
	fi

rollback-pwppp rollback-gigglesomething rollback-wabba-weewa: rollback-%:
	@set -eu; \
	old="$$(ssh wonko@bob.4amlunch.net readlink -f /nix/var/nix/profiles/per-user/root/minecraft-$*)"; \
	ssh wonko@bob.4amlunch.net sudo nix-env --profile /nix/var/nix/profiles/per-user/root/minecraft-$* --rollback; \
	if ! web="$$(ssh wonko@bob.4amlunch.net readlink -e /nix/var/nix/profiles/per-user/root/minecraft-$*/web)" || \
	   ! ssh wonko@bob.4amlunch.net sudo nix-env --profile /nix/var/nix/profiles/per-user/root/minecraft-site --set "$$web"; then \
		ssh wonko@bob.4amlunch.net sudo nix-env --profile /nix/var/nix/profiles/per-user/root/minecraft-$* --set "$$old"; \
		echo 'Could not activate the rolled-back web page; restored the previous pack profile.' >&2; \
		exit 1; \
	fi; \
	ssh wonko@bob.4amlunch.net sudo systemctl restart minecraft-server-$*.service
else
build-pwppp build-gigglesomething build-wabba-weewa stage-pwppp stage-gigglesomething stage-wabba-weewa deploy-pwppp deploy-gigglesomething deploy-wabba-weewa rollback-pwppp rollback-gigglesomething rollback-wabba-weewa:
	$(error Only deepthought or bob may run this target (current host: $(HOST)).)
endif

build-minecraft: build-pwppp build-gigglesomething build-wabba-weewa

stage-minecraft: stage-pwppp stage-gigglesomething stage-wabba-weewa

deploy-minecraft: deploy-pwppp deploy-gigglesomething deploy-wabba-weewa

rollback-minecraft: rollback-pwppp rollback-gigglesomething rollback-wabba-weewa
