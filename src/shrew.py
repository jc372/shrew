#!/usr/bin/env python3
"""Host the shared Shrew QML dashboard in a standalone Qt application."""
import argparse
import ctypes
import gc
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
from time import monotonic

if __name__ == '__main__':
    # Huge pages round Qt's many small heaps up by over 100 MB. This has to run before Qt loads.
    PR_SET_THP_DISABLE = 41
    try:
        ctypes.CDLL(None).prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0)
    except (AttributeError, OSError):
        pass

from PySide6.QtCore import QEvent, QObject, QProcess, QProcessEnvironment, QSettings, QTimer, QUrl, Qt, Slot, ClassInfo
from PySide6.QtDBus import QDBusConnection, QDBusMessage
from PySide6.QtGui import QFont, QFontDatabase, QGuiApplication, QIcon
from PySide6.QtQml import QQmlApplicationEngine

BACKEND = Path(__file__).resolve().parent
APP_ID = 'io.github.jc372.shrew'
BUS_PATH = '/io/github/jc372/shrew'
try:
    from version import VERSION
except ModuleNotFoundError:
    VERSION = 'development'


# Everything the window remembers between launches.
OPTIONS = (
    'startPage', 'lastPage', 'processView', 'coreView', 'sensorView', 'hiddenSensors', 'refreshMs', 'batteryRefreshMs',
    'aioEnabled', 'pumpSensorId',
    'theme', 'wallpaper', 'wallpaperPicture', 'outfit', 'motion', 'sortKey', 'descending', 'heatmapMetric', 'batteryHours',
    'pingTarget', 'pingCount',
)
REST_AFTER_MS = 4000
POWER_CHECK_MS = 2000  # how soon a plugged-in charger brings back the normal sampling interval


def battery_discharging():
    """Whether the laptop runs on its battery: the same rule as the collectors' onBattery, from one sysfs file."""
    for supply in sorted(Path('/sys/class/power_supply').glob('*')):
        try:
            if (supply / 'type').read_text().strip() != 'Battery' or (supply / 'scope').exists() and \
                    (supply / 'scope').read_text().strip() == 'Device':
                continue
            return (supply / 'status').read_text().strip() == 'Discharging'
        except OSError:
            continue
    return None
CPU_BUDGET = 0.06  # of one core, for the window. Collectors follow the refresh setting, so they don't count.


def router():
    """The default gateway's IPv4 address, or ''."""
    try:
        for line in Path('/proc/net/route').read_text().splitlines()[1:]:
            cells = line.split()
            if cells[1] == '00000000' and cells[2] != '00000000':
                return '.'.join(str(byte) for byte in reversed(bytes.fromhex(cells[2])))
    except (OSError, ValueError, IndexError):
        pass
    return ''


def ping_reply(line):
    """(number, milliseconds) for a reply, (number, None) for a lost packet, or None for other output."""
    number = re.search(r'icmp_seq=(\d+)', line)
    if not number:
        return None
    spent = re.search(r'time=([\d.]+) ms', line)
    if spent:
        return int(number[1]), float(spent[1])
    return (int(number[1]), None) if re.search(r'no answer yet|Unreachable|exceeded|prohibited', line) else None


class Dashboard(QObject):
    def __init__(self, engine, window):
        super().__init__()
        self.engine = engine
        self.window = window
        self.js_window = engine.newQObject(window)
        self.settings = QSettings('jc372', 'Shrew Standalone')
        self.jobs = {}
        for key in OPTIONS:
            saved = self.settings.value(key)
            if saved is not None:
                try:
                    value = json.loads(saved)
                except (TypeError, ValueError):
                    continue
                self.js_window.setProperty(key, self.js_value(value))

        size = self.settings.value('windowSize')
        if size:
            try:
                width, height = json.loads(size)
                screen = window.screen().availableGeometry()
                window.resize(min(width, screen.width()), min(height, screen.height()))
            except (TypeError, ValueError):
                pass
        if self.settings.value('windowMaximized') == 'true':
            self.window.showMaximized()
        else:
            self.window.show()
        self.window.optionChanged.connect(self.save_option)
        self.window.scanDirectory.connect(self.scan)
        self.window.pageChanged.connect(self.page_changed)
        self.window.pausedChanged.connect(self.pause_changed)
        self.window.batteryHoursChanged.connect(self.battery)

        self.live_timer = QTimer(window)
        self.live_timer.setInterval(window.property('sampleMs'))
        self.live_timer.timeout.connect(self.sample)
        self.live_timer.start()
        self.window.sampleMsChanged.connect(self.set_interval)
        # Samples slow down on battery, so the charger is noticed here rather than at the next slow sample.
        self.discharging = battery_discharging()
        self.power_timer = QTimer(window, interval=POWER_CHECK_MS)
        self.power_timer.timeout.connect(self.check_power)
        if self.discharging is not None:
            self.power_timer.start()
        self.sensor_timer = QTimer(window)
        self.sensor_timer.setInterval(15000)
        self.sensor_timer.timeout.connect(self.sensors)
        self.sensor_timer.start()
        self.size_timer = QTimer(window, singleShot=True, interval=800)
        self.size_timer.timeout.connect(self.save_size)
        for signal in (window.widthChanged, window.heightChanged, window.visibilityChanged):
            signal.connect(self.size_timer.start)

        # Wayland doesn't tell apps they're minimized, only that they're no longer exposed.
        self.rest_timer = QTimer(window, singleShot=True, interval=REST_AFTER_MS)
        self.rest_timer.timeout.connect(self.rest)
        window.installEventFilter(self)
        self.ping = None
        window.startPing.connect(self.start_ping)
        window.stopPing.connect(self.stop_ping)
        self.loads = []
        self.cpu_times = None
        self.pulse_timer = QTimer(window, interval=1000)
        self.pulse_timer.timeout.connect(self.pulse)
        self.pulse_timer.start()
        self.cpu_used = None
        self.stopped_checks = 0
        self.budget_timer = QTimer(window, interval=5000)
        self.budget_timer.timeout.connect(self.keep_budget)
        self.budget_timer.start()
        self.refresh_dashboard()

    def eventFilter(self, watched, event):
        if event.type() == QEvent.Type.Expose:
            if not watched.isExposed():
                self.rest_timer.start()
            else:
                self.rest_timer.stop()
                if watched.property('resting'):
                    self.wake()
        return False

    def rest(self):
        """Out of sight: drop the pages, scenes and caches, and only keep the charts' history going."""
        self.window.setProperty('resting', True)
        self.window.setProperty('cpuNow', -1)  # don't come back in an old mood
        self.window.setProperty('sustainedCpu', 0)
        self.live_timer.setInterval(max(5000, self.window.property('sampleMs')))
        QTimer.singleShot(500, self.trim)

    def trim(self):
        if not self.window.property('resting'):
            return
        self.window.releaseResources()
        self.engine.collectGarbage()
        self.engine.trimComponentCache()
        gc.collect()
        try:
            ctypes.CDLL(None).malloc_trim(0)
        except (AttributeError, OSError):
            pass

    def wake(self):
        self.window.setProperty('resting', False)
        self.set_interval()
        self.refresh_dashboard()

    def pulse(self):
        """Read the CPU load that drives the animation, apart from the refresh setting."""
        if not self.window.isVisible() or self.window.property('resting') or self.window.property('paused'):
            self.cpu_times = None
            self.loads.clear()
            return
        with open('/proc/stat') as stat:
            ticks = [int(value) for value in stat.readline().split()[1:9]]
        times = sum(ticks), ticks[3] + ticks[4]  # all, idle
        if self.cpu_times and times[0] > self.cpu_times[0]:
            idle = (times[1] - self.cpu_times[1]) / (times[0] - self.cpu_times[0])
            self.feel(100 * min(1, max(0, 1 - idle)))
        self.cpu_times = times

    def feel(self, load):
        self.loads = [*self.loads[-5:], load]
        self.window.setProperty('cpuNow', sum(self.loads[-3:]) / len(self.loads[-3:]))
        self.window.setProperty('sustainedCpu', sum(self.loads) / 6 if len(self.loads) == 6 else 0)

    def keep_budget(self):
        """Slow the animation down when the window uses too much CPU, and speed it up again when there's room."""
        used = sum(os.times()[:2])
        now = monotonic()
        strain = self.window.property('strain')
        if strain == 4:  # stopped: try again after a minute
            self.stopped_checks += 1
            if self.stopped_checks >= 12:
                self.window.setProperty('strain', 3)
        elif self.cpu_used and self.window.property('moving'):
            self.stopped_checks = 0
            share = (used - self.cpu_used[0]) / (now - self.cpu_used[1])
            if share > CPU_BUDGET:
                self.window.setProperty('strain', min(4, strain + 1))
            elif share < CPU_BUDGET / 2 and strain:
                self.window.setProperty('strain', strain - 1)
        self.cpu_used = used, now

    def save_size(self):
        state = self.window.windowState()
        if state == Qt.WindowState.WindowNoState:
            self.save_option('windowSize', [self.window.width(), self.window.height()])
        if state in (Qt.WindowState.WindowNoState, Qt.WindowState.WindowMaximized):
            self.save_option('windowMaximized', state == Qt.WindowState.WindowMaximized)

    def js_value(self, data):
        # QML var properties and methods expect JavaScript arrays and objects.
        return self.engine.evaluate(f'({json.dumps(data, ensure_ascii=True)})')

    def call(self, method, *args):
        return self.js_window.property(method).callWithInstance(
            self.js_window, [self.js_value(value) for value in args]
        )

    def set(self, name, value):
        self.js_window.setProperty(name, self.js_value(value))

    def save_option(self, name, value):
        if hasattr(value, 'toVariant'):
            value = value.toVariant()
        text = json.dumps(value)
        if self.settings.value(name) != text:
            self.settings.setValue(name, text)
            self.settings.sync()  # now, not at exit: a freeze shouldn't lose a preference

    def run(self, key, args, receive, *, failure=None, disk=False):
        if key in self.jobs:
            return
        process = QProcess(self.window)
        self.jobs[key] = process
        script = 'diskmap.py' if disk else 'sample.py'
        command = [sys.executable, '-S', str(BACKEND / 'code' / script)]

        def done(exit_code, _status):
            result = bytes(process.readAllStandardOutput())
            self.jobs.pop(key, None)
            process.deleteLater()
            try:
                data = json.loads(result)
            except (ValueError, UnicodeError):
                if failure:
                    failure()
                return
            if exit_code == 0 or disk:
                receive(data)
            elif failure:
                failure()

        def failed(error):
            if error == QProcess.ProcessError.FailedToStart:
                self.jobs.pop(key, None)
                process.deleteLater()
                if failure:
                    failure()

        process.errorOccurred.connect(failed)
        process.finished.connect(done)
        process.start('timeout', ['-k', '2s', '12s', *command, *args])

    def sample(self):
        if not self.window.isVisible() or self.window.property('paused'):
            return
        args = ['--graphics', '--track']
        resting = self.window.property('resting')
        if not resting and self.window.property('needsDetails'):
            args.append('--details')
        if not resting and self.window.property('page') == self.window.property('networkPage'):
            args.append('--apps')
        if not resting and self.window.property('page') in (self.window.property('overviewPage'), self.window.property('networkPage')):
            args.append('--wifi')
        # Listing every process is the most expensive reading, so only the page that shows them asks.
        if not resting and self.window.property('page') == self.window.property('processesPage'):
            args.append('--process-gpu')
        # The power page ranks apps, so it lists processes too, with GPU time but not network connections.
        elif not resting and self.window.property('page') == self.window.property('powerPage'):
            args.append('--power')
        else:
            args.append('--quick')

        def receive(data):
            if self.window.isVisible() and not self.window.property('paused'):
                result = self.call('acceptSample', data)
                if result.isError():
                    raise RuntimeError(result.toString())
                self.set('sampleFailed', False)

        self.run('live', args, receive, failure=lambda: self.set('sampleFailed', True))

    def open(self, token=''):
        if token:
            # Lets the compositor raise (and un-minimize) this window for the click that asked.
            os.environ['XDG_ACTIVATION_TOKEN'] = token
        if self.window.windowState() == Qt.WindowState.WindowMinimized:
            self.window.showNormal()
        self.window.raise_()
        self.window.requestActivate()

    def refresh_dashboard(self):
        self.run('system', ['--system'], lambda data: self.set('system', data))
        self.page_changed()
        self.sensors()

    def battery(self):
        hours = self.window.property('batteryHours')

        def receive(data):
            self.set('batteryStats', data)
            if hours != self.window.property('batteryHours'):
                self.battery()

        self.run('battery', ['--battery', str(hours)], receive)

    def sensors(self):
        if self.window.isVisible() and not self.window.property('paused') and not self.window.property('resting'):
            self.fans()
            self.battery()

    def fans(self):
        def receive(data):
            if not self.window.property('paused'):
                self.set('fans', data)

        self.run('fans', ['--fans'], receive, failure=lambda: receive([]))

    def stop_ping(self):
        process, self.ping = self.ping, None
        self.window.setProperty('pingRunning', False)
        if process:
            process.kill()
            process.waitForFinished(300)
            process.deleteLater()

    def start_ping(self):
        """A short run the user asked for, one packet a second. Never repeats by itself: servers block endless pings."""
        self.stop_ping()
        self.call('clearPings')
        target = self.window.property('pingTarget')
        if target == 'off':
            return
        host = router() if target == 'router' else {'cloudflare': '1.1.1.1', 'google': '8.8.8.8'}.get(target)
        if not host:
            self.set('pingProblem', 'offline')
            return
        count = self.window.property('pingCount')
        count = count if count in (10, 30, 60) else 10
        process = self.ping = QProcess(self.window)
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert('LC_ALL', 'C')
        process.setProcessEnvironment(environment)
        seen = set()

        def receive():
            while self.ping is process and process.canReadLine():
                reply = ping_reply(bytes(process.readLine()).decode(errors='replace'))
                if reply:
                    seen.add(reply[0])
                    self.call('acceptPing', *reply)

        def ended(code, _status):
            if self.ping is not process:
                return
            receive()
            if code > 1 and not seen:
                self.set('pingProblem', 'offline')
            elif code <= 1:
                for number in sorted(set(range(1, count + 1)) - seen):  # ping doesn't report a lost last packet
                    self.call('acceptPing', number, None)
            self.ping = None
            self.window.setProperty('pingRunning', False)
            process.deleteLater()

        def failed(error):
            if self.ping is process and error == QProcess.ProcessError.FailedToStart:
                self.set('pingProblem', 'missing')
                self.stop_ping()

        process.readyReadStandardOutput.connect(receive)
        process.finished.connect(ended)
        process.errorOccurred.connect(failed)
        self.window.setProperty('pingRunning', True)
        process.start('ping', ['-n', '-O', '-i', '1', '-W', '2', '-c', str(count), host])

    def set_interval(self):
        # Hidden, it samples every 5 s at most often, as rest() set.
        resting = self.window.property('resting')
        self.live_timer.setInterval(max(5000 if resting else 0, self.window.property('sampleMs')))

    def check_power(self):
        discharging = battery_discharging()
        if discharging != self.discharging:
            self.discharging = discharging
            self.sample()  # its battery reading switches the interval

    def page_changed(self):
        self.sample()
        if self.window.property('page') == self.window.property('aioPage') and not self.window.property('paused'):
            self.fans()
        if self.window.property('page') == self.window.property('storagePage'):
            self.run('smart', ['--smart'], lambda data: self.set('smart', data))
            self.run('drive-log', ['--drive-log'], lambda data: self.set('driveLog', data))

    def pause_changed(self):
        self.call('resetBaseline')
        if self.window.property('paused'):
            self.stop_ping()
        self.sample()
        self.sensors()

    def close(self):
        self.stop_ping()
        self.live_timer.stop()
        self.sensor_timer.stop()
        self.budget_timer.stop()
        self.pulse_timer.stop()
        self.rest_timer.stop()
        if self.size_timer.isActive():
            self.size_timer.stop()
            self.save_size()
        for process in tuple(self.jobs.values()):
            if process.state() != QProcess.ProcessState.NotRunning:
                process.terminate()
                if not process.waitForFinished(300):
                    process.kill()
                    process.waitForFinished(300)

    def scan(self, path):
        self.run('scan', [path], lambda data: self.call('showDiskResult', data), disk=True,
                 failure=lambda: self.call('showDiskResult', {'error': 'The folder scan did not finish.'}))


def gnome_setting(key):
    try:
        text = subprocess.check_output(
            ['gsettings', 'get', 'org.gnome.desktop.interface', key],
            text=True, stderr=subprocess.DEVNULL, timeout=2,
        )
        return ' '.join(shlex.split(text))
    except (FileNotFoundError, subprocess.SubprocessError, ValueError):
        return ''


def create_window(app):
    app.setApplicationName('Shrew')
    app.setApplicationVersion(VERSION)
    app.setDesktopFileName(APP_ID)
    icon = BACKEND / f'{APP_ID}.svg'
    if not icon.exists():
        icon = BACKEND.parent / 'data' / icon.name
    app.setWindowIcon(QIcon(str(icon)))

    if 'gnome' in os.getenv('XDG_CURRENT_DESKTOP', '').lower():
        font = re.fullmatch(r'(.+) (\d+)', gnome_setting('font-name'))
        if font:
            app.setFont(QFont(font[1], int(font[2])))
        scheme = gnome_setting('color-scheme')
        if scheme in ('prefer-dark', 'prefer-light'):
            app.styleHints().setColorScheme(
                Qt.ColorScheme.Dark if scheme == 'prefer-dark' else Qt.ColorScheme.Light
            )

    for font_file in sorted((BACKEND / 'fonts').glob('*.ttf')):
        QFontDatabase.addApplicationFont(str(font_file))

    engine = QQmlApplicationEngine()
    engine.load(QUrl.fromLocalFile(str(BACKEND / 'ui/MonitorWindow.qml')))
    if not engine.rootObjects():
        raise RuntimeError('Unable to load the Shrew dashboard')
    window = engine.rootObjects()[0]
    screen = app.primaryScreen().availableGeometry()
    window.resize(min(window.width(), screen.width()), min(window.height(), screen.height()))
    return engine, window


@ClassInfo(**{'D-Bus Interface': APP_ID})
class SessionService(QObject):
    def __init__(self, dashboard):
        super().__init__()
        self.dashboard = dashboard

    @Slot(str)
    def Open(self, token):
        self.dashboard.open(token)


def open_existing(bus, token):
    message = QDBusMessage.createMethodCall(APP_ID, BUS_PATH, APP_ID, 'Open')
    message.setArguments([token])
    return bus.call(message, timeout=2000).type() == QDBusMessage.MessageType.ReplyMessage


def main():
    parser = argparse.ArgumentParser(description='Shrew system monitor for Linux')
    parser.add_argument('--version', action='version', version=f'Shrew {VERSION}')
    parser.parse_args()
    try:
        Path('/proc/self/comm').write_text('shrew')  # process lists show this instead of "python"
    except OSError:
        pass
    token = os.environ.get('XDG_ACTIVATION_TOKEN', '')  # Qt clears it at startup
    app = QGuiApplication(sys.argv[:1])
    bus = QDBusConnection.sessionBus()
    registered = bus.isConnected() and bus.registerService(APP_ID)
    if bus.isConnected() and not registered:
        return 0 if open_existing(bus, token) else 1

    engine, window = create_window(app)
    dashboard = Dashboard(engine, window)
    if registered:
        service = SessionService(dashboard)
        if not bus.registerObject(BUS_PATH, service, QDBusConnection.RegisterOption.ExportAllSlots):
            raise RuntimeError(bus.lastError().message())
    try:
        return app.exec()
    finally:
        dashboard.close()


if __name__ == '__main__':
    raise SystemExit(main())
