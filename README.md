# Shrew
![Shrew dashboard showing example CPU, memory, graphics, disk, network, and temperature readings](docs/shrew-overview.png)

Shrew is a standalone Linux system monitor. It brings live CPU, memory, GPU,
storage, network, and sensor readings into one window. Browse running
processes, inspect hardware details, or open the disk map to see which folders
use space.

Shrew started as a dashboard in [Widgets](https://github.com/jc372/widgets).
The standalone app has its own launcher, settings, and package. Widgets still
ships its Plasma widget and GNOME extension.

## Run and install

You need Python 3.11 or newer, PySide6 6.11 or newer with Qt Quick Controls
and SVG support, and GNU coreutils. Use the Qt Wayland plugin on Wayland. On
Fedora, the Qt packages are `python3-pyside6` and `qt6-qtwayland`. Shrew
uses `busctl` to read extra battery and drive-health data when UPower and
UDisks are available. Hardware readings vary with the hardware, drivers, and
the files readable by your user.

Download `shrew-0.1.1.tar.gz` from [GitHub Releases](https://github.com/jc372/shrew/releases)
and run it as your regular user.

```sh
tar -xzf shrew-0.1.1.tar.gz
./shrew-0.1.1/bin/shrew
```

Keep the extracted `bin/` and `share/` directories together. The archive
ships the app and uses the Python and Qt dependencies installed on your system.

Run from a checkout with `python3 src/shrew.py`, or use CMake to install it
with a desktop launcher for your user.

```sh
cmake -S . -B build -DBUILD_TESTING=OFF
cmake --install build --prefix ~/.local
~/.local/bin/shrew
```

## Build and test

```sh
cmake -S . -B build -DBUILD_TESTING=ON
ctest --test-dir build --output-on-failure
cpack --config build/CPackConfig.cmake -B dist
```

The tests launch the real dashboard offscreen, check live readings, and run
desktop-entry and AppStream validation when those tools are installed.

If PySide6 is installed in a virtual environment, pass its Python executable
as `-DPython3_EXECUTABLE=/path/to/venv/bin/python` when configuring tests.

## License

MIT. See [LICENSE](LICENSE).
