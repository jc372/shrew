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

from PySide6.QtCore import QProcess, QSettings, QTimer, QUrl, Qt
from PySide6.QtGui import QFont, QFontDatabase, QGuiApplication, QIcon
from PySide6.QtQml import QQmlApplicationEngine

BACKEND = Path(__file__).resolve().parent
APP_ID = 'io.github.jc372.shrew'
try:
    from version import VERSION
except ModuleNotFoundError:
    VERSION = 'development'


class Dashboard:
    def __init__(self, engine, window):
        self.engine = engine
        self.window = window
        self.js_window = engine.newQObject(window)
        self.settings = QSettings('jc372', 'Shrew Standalone')
        self.jobs = {}
        for key in ('startPage', 'processView', 'coreView', 'sensorView', 'hiddenSensors', 'refreshMs', 'aioEnabled', 'pumpSensorId',
                    'theme', 'wallpaper', 'wallpaperPicture', 'outfit', 'motion'):
            saved = self.settings.value(key)
            if saved is not None:
                try:
                    value = json.loads(saved)
                except (TypeError, ValueError):
                    continue
                self.js_window.setProperty(key, self.js_value(value))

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
        self.run('system', ['--system'], lambda data: self.set('system', data))
        self.page_changed()
        self.sensors()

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
        if not self.window.isVisible() or self.window.property('paused'):
            return
        args = ['--graphics']
        if self.window.property('needsDetails'):
            args.append('--details')

        def receive(data):
            if self.window.isVisible() and not self.window.property('paused'):
                result = self.call('acceptSample', data)
                if result.isError():
                    raise RuntimeError(result.toString())
                self.set('sampleFailed', False)

        self.run('live', args, receive, failure=lambda: self.set('sampleFailed', True))

    def battery(self):
        hours = self.window.property('batteryHours')

        def receive(data):
            self.set('batteryStats', data)
            if hours != self.window.property('batteryHours'):
                self.battery()

        self.run('battery', ['--battery', str(hours)], receive)

    def sensors(self):
        if not self.window.property('paused'):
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


def main():
    parser = argparse.ArgumentParser(description='Shrew system monitor for Linux')
    parser.add_argument('--version', action='version', version=f'Shrew {VERSION}')
    parser.parse_args()
    try:
        Path('/proc/self/comm').write_text('shrew')  # process lists show this instead of "python"
    except OSError:
        pass
    app = QGuiApplication(sys.argv[:1])
    engine, window = create_window(app)
    dashboard = Dashboard(engine, window)
    try:
        return app.exec()
    finally:
        dashboard.close()


if __name__ == '__main__':
    raise SystemExit(main())
