# Shrew
![Shrew dashboard showing example CPU, memory, graphics, disk, network, and temperature readings](docs/shrew-overview.png)

Shrew is a standalone Linux system monitor. It brings live CPU, memory, GPU,
storage, network, and sensor readings into one window. Browse running
processes, inspect hardware details, or open the disk map to see which folders
use space.

Shrew started as a dashboard in [Widgets](https://github.com/jc372/widgets).
The standalone app has its own launcher, settings, and package. Widgets still
ships its Plasma widget and GNOME extension.

## Downloads

See the [download and install table](https://github.com/jc372/shrew/blob/release/0.1.1/README.md#downloads)
for the Shrew 0.1.1 Arch, Debian, Fedora, and portable packages, their checksums,
and the separate x86-64 Flatpak preview.

## Run and install from source

You need Python 3.11 or newer, PySide6 with Qt Quick Controls and SVG support,
and GNU coreutils. Use the Qt Wayland plugin on Wayland. On Fedora, the Qt
packages are `python3-pyside6` and `qt6-qtwayland`. UPower and UDisks provide
extra battery and storage readings where available.

Run from a checkout with `python3 src/shrew.py`, or build and install it for
your user:

```sh
cmake -S . -B build -DBUILD_TESTING=OFF
cmake --install build --prefix ~/.local
~/.local/bin/shrew
```

You can also extract `shrew-0.1.0.tar.gz` and run its `bin/shrew` directly. Keep
the `bin/` and `share/` directories together. The archive uses the same
system dependencies as the installed app.

## Build and test

```sh
cmake -S . -B build -DBUILD_TESTING=ON
ctest --test-dir build --output-on-failure
cpack --config build/CPackConfig.cmake -B dist
```

The tests launch the real dashboard offscreen, check live readings, and run
desktop-entry and AppStream validation when those tools are installed.

The package includes a desktop entry, icon, and AppStream metadata. Live
host process and hardware readings still need validation under a sandbox
before submitting Shrew to a Flatpak store.

## License

MIT. See [LICENSE](LICENSE).
