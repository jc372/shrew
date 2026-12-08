#!/usr/bin/env python3
"""Host the shared Shrew QML dashboard in a standalone Qt application."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
from time import monotonic

from PySide6.QtCore import QObject, QProcess, QSettings, QTimer, QUrl, Qt, Slot, ClassInfo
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


class Dashboard:
    def __init__(self, engine, window, *, visible=True):
        self.engine = engine
        self.window = window
        self.js_window = engine.newQObject(window)
        self.settings = QSettings('jc372', 'Shrew Standalone')
        self.jobs = {}
        self.panel_reading = {}
        self.panel_counters = None
        self.panel_requested = float('-inf')
        self.panel_sampled = float('-inf')
        for key in ('startPage', 'processView', 'coreView', 'sensorView', 'hiddenSensors', 'refreshMs', 'aioEnabled', 'pumpSensorId',
                    'theme', 'wallpaper', 'wallpaperPicture', 'outfit', 'motion'):
            saved = self.settings.value(key)
            if saved is not None:
                try:
                    value = json.loads(saved)
                except (TypeError, ValueError):
                    continue
                self.js_window.setProperty(key, self.js_value(value))

        if visible:
            self.window.show()
        self.window.optionChanged.connect(self.save_option)
        self.window.scanDirectory.connect(self.scan)
        self.window.pageChanged.connect(self.page_changed)
        self.window.pausedChanged.connect(self.pause_changed)
        self.window.batteryHoursChanged.connect(self.battery)

        self.live_timer = QTimer(window)
        self.live_timer.setInterval(window.property('refreshMs'))
        self.live_timer.timeout.connect(self.sample)
        self.live_timer.start()
        self.window.refreshMsChanged.connect(self.set_interval)
        self.sensor_timer = QTimer(window)
        self.sensor_timer.setInterval(15000)
        self.sensor_timer.timeout.connect(self.sensors)
        self.sensor_timer.start()
        if visible:
            self.refresh_dashboard()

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
        self.settings.setValue(name, json.dumps(value))

    def run(self, key, args, receive, *, failure=None, disk=False):
        if key in self.jobs:
            return
        process = QProcess(self.window)
        self.jobs[key] = process
        script = 'diskmap.py' if disk else 'sample.py'
        command = [sys.executable, str(BACKEND / 'code' / script)]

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
        live = self.window.isVisible() and not self.window.property('paused')
        if not live and (monotonic() - self.panel_requested > 15 or monotonic() - self.panel_sampled < 3):
            return
        args = ['--graphics']
        if not live:
            args.append('--quick')
        elif self.window.property('needsDetails'):
            args.append('--details')

        def receive(data):
            self.update_panel(data)
            if live and self.window.isVisible() and not self.window.property('paused'):
                result = self.call('acceptSample', data)
                if result.isError():
                    raise RuntimeError(result.toString())
                self.set('sampleFailed', False)

        def failed():
            self.panel_sampled = monotonic()
            self.panel_reading['stale'] = True
            if live:
                self.set('sampleFailed', True)

        self.run('live', args, receive, failure=failed)

    def update_panel(self, data):
        counters = data['cpu']['cpu']
        previous = self.panel_counters
        cpu = None
        if previous and counters[0] > previous[0] and counters[1] >= previous[1]:
            cpu = max(0, 100 * (1 - (counters[1] - previous[1]) / (counters[0] - previous[0])))
        self.panel_counters = counters
        memory = data['mem']
        total = memory.get('MemTotal', 0)
        self.panel_reading = {
            'cpu': cpu,
            'memory': 100 * (1 - memory['MemAvailable'] / total) if total and 'MemAvailable' in memory else None,
            'gpus': data['gpus'],
            'alerts': data['temperatureAlerts'],
            'temperatures': data['temperatures'],
        }
        self.panel_sampled = monotonic()

    def panel(self):
        self.panel_requested = monotonic()
        if not self.window.isVisible() or self.window.property('paused'):
            self.sample()
        hidden = self.window.property('hiddenSensors')
        if hasattr(hidden, 'toVariant'):
            hidden = hidden.toVariant()
        reading = dict(self.panel_reading)
        for key in ('alerts', 'temperatures'):
            reading[key] = [sensor for sensor in reading.get(key, []) if sensor['name'] not in (hidden or [])]
        return json.dumps(reading)

    def open(self):
        if not self.window.isVisible():
            self.call('resetBaseline')
            self.window.show()
            self.refresh_dashboard()
        elif self.window.windowState() == Qt.WindowState.WindowMinimized:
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
        if self.window.isVisible() and not self.window.property('paused'):
            self.fans()
            self.battery()

    def fans(self):
        def receive(data):
            if not self.window.property('paused'):
                self.set('fans', data)

        self.run('fans', ['--fans'], receive, failure=lambda: receive([]))

    def set_interval(self):
        self.live_timer.setInterval(self.window.property('refreshMs'))

    def page_changed(self):
        self.sample()
        if self.window.property('page') == self.window.property('aioPage') and not self.window.property('paused'):
            self.fans()
        if self.window.property('page') == self.window.property('storagePage'):
            self.run('smart', ['--smart'], lambda data: self.set('smart', data))

    def pause_changed(self):
        self.call('resetBaseline')
        self.sample()
        self.sensors()

    def close(self):
        self.live_timer.stop()
        self.sensor_timer.stop()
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

    @Slot()
    def Open(self):
        self.dashboard.open()

    @Slot(result=str)
    def Panel(self):
        return self.dashboard.panel()


def existing_instance(bus, method):
    message = QDBusMessage.createMethodCall(APP_ID, BUS_PATH, APP_ID, method)
    return bus.call(message, timeout=2000).type() == QDBusMessage.MessageType.ReplyMessage


def main():
    parser = argparse.ArgumentParser(description='Shrew system monitor for Linux')
    parser.add_argument('--version', action='version', version=f'Shrew {VERSION}')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--start-panel', action='store_true', help=argparse.SUPPRESS)
    mode.add_argument('--open-panel', action='store_true', help=argparse.SUPPRESS)
    mode.add_argument('--background', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    try:
        Path('/proc/self/comm').write_text('shrew')  # process lists show this instead of "python"
    except OSError:
        pass
    app = QGuiApplication(sys.argv[:1])
    bus = QDBusConnection.sessionBus()
    if args.start_panel or args.open_panel:
        if existing_instance(bus, 'Panel' if args.start_panel else 'Open'):
            return 0
        child_args = [__file__, '--background'] if args.start_panel else [__file__]
        started, _ = QProcess.startDetached(sys.executable, child_args)
        return 0 if started else 1

    registered = bus.isConnected() and bus.registerService(APP_ID)
    if bus.isConnected() and not registered:
        return 0 if existing_instance(bus, 'Panel' if args.background else 'Open') else 1
    if args.background and not registered:
        return 1

    engine, window = create_window(app)
    dashboard = Dashboard(engine, window, visible=not args.background)
    if registered:
        service = SessionService(dashboard)
        if not bus.registerObject(BUS_PATH, service, QDBusConnection.RegisterOption.ExportAllSlots):
            raise RuntimeError(bus.lastError().message())
        app.setQuitOnLastWindowClosed(False)
        if args.background:
            dashboard.panel()
        idle_timer = QTimer()
        idle_timer.setInterval(1000)

        def quit_if_idle():
            if not window.isVisible() and monotonic() - dashboard.panel_requested > 15:
                app.quit()

        idle_timer.timeout.connect(quit_if_idle)
        idle_timer.start()
    try:
        return app.exec()
    finally:
        dashboard.close()


if __name__ == '__main__':
    raise SystemExit(main())
