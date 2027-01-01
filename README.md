# rstl.sway

**the simple system that does things right.**

an ultra-lean, minimalistic sway desktop for arch, artix, fedora, and void linux. designed to make the most of your screen space while keeping essential desktop features and resource usage low, especially on laptops.

## features

- **lightweight:** low memory usage, small installations, and compact ISOs.
- **minimal:** a clean desktop without unnecessary components.
- **modular:** standard tools, each doing one job.
- **configurable:** straightforward configuration with support for custom overrides.
- **portable:** supports multiple distributions and init systems.

## installation

clone the repository and run the installer:

```sh
git clone https://github.com/arozoid/rstl.sway.git ~/.config/rstl.sway/
cd ~/.config/rstl.sway/
./bin/install
```

for an unattended installation:

```sh
./bin/install --yes --program vim --no-firefox
```

### editions

| edition | installer | description |
|---|---|---|
| full | `bin/install` | complete desktop with editor and extras |
| minimal | `bin/minstall` | desktop without additional extras |
| base | `bin/binstall` | smallest desktop configuration |

all editions share the same dotfiles and can be switched between at any time.

## desktop stack

| component | software |
|---|---|
| window manager | sway |
| status bar | yambar |
| launcher | rofi |
| terminal | foot |
| shell | zsh |
| editors | neovim, micro |
| file managers | superfile, rovr, lf |
| notifications | mako |
| audio | pipewire, wireplumber |
| networking | networkmanager |
| login | greetd, tuigreet |

additional utilities provide screenshots, clipboard management, authentication, display configuration, and more.

## footprint

rstl.sway is built to keep resource usage low without sacrificing essential desktop functionality.

- approximately 200 mib idle desktop memory usage, excluding page cache.
- around 40–64 packages depending on edition.
- complete bootable ISOs below 1 gib.
- squashfs compression with zstd.

actual usage and installation sizes vary by distribution, edition, and kernel.

## updates

update packages and dotfiles with:

```sh
rstl-tune update
```

`rstl` remains available as a compatibility alias.

## ISOs

prebuilt frugal ISOs are published weekly through GitHub Actions, with different desktop configurations, kernels, and CPU optimization tiers.

[**download the latest release →**](https://github.com/arozoid/rstl.sway/releases/latest)

## related projects

- [ratl](https://github.com/arozoid/ratl) — declarative terminal interfaces powered by ratatui.
- [rstl-pick](https://github.com/arozoid/rstl-pick) — TUI application picker.
- [rstl.repo](https://github.com/arozoid/rstl.repo) — package repositories.
- [rstl.linuz](https://github.com/arozoid/rstl.linuz) — custom kernel configuration and builds.

## documentation

for detailed installation instructions, configuration, keybindings, benchmarks, and ISO build information, visit the [rstl.sway documentation](https://arozoid.github.io/rstl/).

---

**rstl.sway** · [arozoid](https://github.com/arozoid)
