"""Launch the actual dashboard and wait for host data and a disk-map result."""
from pathlib import Path
import os
import sys
import tempfile
import time

from PySide6.QtCore import QMetaObject, QObject, QSettings
from PySide6.QtGui import QGuiApplication
from PySide6.QtTest import QTest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
import shrew
from shrew import Dashboard, create_window, ping_reply


def wait_until(condition):
    deadline = time.monotonic() + 9
    while time.monotonic() < deadline:
        if condition():
            return
        QTest.qWait(50)
    raise AssertionError('Timed out waiting for dashboard data')


def main():
    with tempfile.TemporaryDirectory() as test_dir:
        os.environ['XDG_CONFIG_HOME'] = test_dir
        os.environ['SHREW_STATE_DIR'] = test_dir + '/state'
        app = QGuiApplication([])
        settings = QSettings('jc372', 'Shrew Standalone')
        settings.setValue('startPage', '"processes"')
        settings.setValue('refreshMs', '5000')
        settings.setValue('batteryRefreshMs', '7000')
        settings.sync()
        engine, window = create_window(app)
        dashboard = Dashboard(engine, window)
        try:
            wait_until(lambda: window.property('memoryPercent') > 0 and 'system' not in dashboard.jobs)
            assert window.isVisible()
            assert not window.property('sampleFailed')
            assert window.property('page') == window.property('processesPage')
            assert not window.property('processHeatmap')
            # Try the heatmap without saving it, then make it the favorite.
            window.setProperty('processHeatmap', True)
            assert settings.value('processView') is None
            QMetaObject.invokeMethod(window.findChild(QObject, 'favoriteView'), 'click')
            assert settings.value('processView') == '"heatmap"'
            cores = len(dashboard.js_window.property('coreNames').toVariant())
            assert dashboard.call('wholeCpu', 100).toNumber() == 100 / cores
            # On battery the interval has its own setting, whatever this computer runs on now.
            on_battery = window.property('batteryPowered')
            assert dashboard.live_timer.interval() == (7000 if on_battery else 5000)
            # It follows the power source both ways. Paused, so no real sample replaces the made-up readings.
            window.setProperty('paused', True)
            for discharging in (not on_battery, on_battery):
                window.setProperty('snapshot', {'batteryNow': {'percentage': 50, 'onBattery': discharging}})
                assert dashboard.live_timer.interval() == (7000 if discharging else 5000)
            # A charger plugged in or pulled out asks for a sample at once, not at the next slow one.
            shrew.battery_discharging = lambda: not dashboard.discharging
            dashboard.check_power()
            window.setProperty('paused', False)
            QTest.qWait(10)

            active = 'batteryRefreshMs' if on_battery else 'refreshMs'
            dashboard.call('setOption', active, 1000)
            assert dashboard.live_timer.interval() == 1000
            assert settings.value(active) == '1000'
            assert settings.value('refreshMs' if on_battery else 'batteryRefreshMs') == ('5000' if on_battery else '7000')
            window.setProperty('paused', True)
            assert dashboard.js_window.property('previous').isNull()
            window.setProperty('paused', False)
            wait_until(lambda: not dashboard.js_window.property('previous').isNull())

            fixture = Path(test_dir) / 'folder'
            fixture.mkdir()
            (fixture / 'example.txt').write_text('Example data\n')
            results = []
            dashboard.run('scan', [str(fixture)], results.append, disk=True)
            wait_until(lambda: bool(results))
            assert results[0]['path'] == str(fixture), results[0]
            # Use duplicate labels and an unreadable channel to exercise persistent selection.
            window.setProperty('paused', True)
            dashboard.set('fans', [
                {'id': 'a', 'name': 'test · Pump', 'channel': 'fan1', 'value': 0},
                {'id': 'b', 'name': 'test · Pump', 'channel': 'fan7', 'value': 2818},
                {'id': 'c', 'name': 'test · Other', 'channel': 'fan3', 'value': None},
            ])
            dashboard.call('setOption', 'aioEnabled', True)
            dashboard.call('setOption', 'pumpSensorId', 'b')
            dashboard.call('setOption', 'startPage', 'aio')
            window.setProperty('page', window.property('aioPage'))
            picker = window.findChild(QObject, 'pumpSensorPicker')
            assert picker.property('currentIndex') == 2
            assert dashboard.js_window.property('pumpSensor').toVariant()['value'] == 2818
            dashboard.set('fans', [])
            assert dashboard.js_window.property('pumpSensor').isNull()
            assert settings.value('pumpSensorId') == '"b"'

            for key, value in (('sortKey', 'disk'), ('descending', False), ('heatmapMetric', 'rss'), ('batteryHours', 6)):
                window.setProperty(key, value)
            window.setProperty('page', window.property('storagePage'))
            dashboard.call('setOption', 'startPage', 'last')
            window.setProperty('page', window.property('aioPage'))
            assert 'today' in dashboard.js_window.property('history').toVariant()

            # Moving animations: still on battery by default, moving on a charger or when set to on, and off really
            # stops the clock.
            window.setProperty('paused', False)
            assert window.property('motion') == 'battery'
            for discharging in (True, False):
                window.setProperty('snapshot', {'batteryNow': {'percentage': 50, 'onBattery': discharging}})
                assert window.property('moving') == (not discharging)
            window.setProperty('snapshot', {'batteryNow': {'percentage': 50, 'onBattery': True}})
            dashboard.call('setOption', 'motion', 'on')
            assert window.property('moving')
            dashboard.call('setOption', 'motion', 'off')
            clock = window.property('sceneClock')
            QTest.qWait(300)
            assert not window.property('moving') and window.property('sceneClock') == clock

            # The shrew has its own CPU reading: the 5-second refresh here doesn't hold it up.
            dashboard.pulse_timer.stop()
            dashboard.cpu_times, dashboard.loads = None, []
            window.setProperty('paused', False)
            window.setProperty('cpuNow', -1)
            dashboard.pulse()
            QTest.qWait(200)
            dashboard.pulse()
            assert 0 <= window.property('cpuNow') <= 100

            # A busy CPU has to last six seconds to start the rage. These readings are fake.
            window.setProperty('paused', True)
            dashboard.loads = []
            for load, raging in (([95] * 5, False), ([10] * 6, False), ([95, 90] * 3, True), ([70] * 6, True), ([20] * 6, False)):
                for value in load:
                    dashboard.feel(value)
                assert window.property('raging') == raging, load

            # Out of sight, the shrew forgets its mood.
            for value in [95] * 6:
                dashboard.feel(value)
            assert window.property('raging')
            dashboard.rest()
            assert not window.property('raging') and window.property('cpuNow') == -1
            window.setProperty('resting', False)

            # Ping parsing and a late reply, without sending anything.
            assert window.property('pingTarget') == 'off' and dashboard.ping is None
            assert ping_reply('64 bytes from 1.1.1.1: icmp_seq=7 ttl=57 time=12.5 ms') == (7, 12.5)
            assert ping_reply('no answer yet for icmp_seq=8') == (8, None)
            assert ping_reply('From 10.0.0.2 icmp_seq=9 Destination Host Unreachable') == (9, None)
            assert ping_reply('PING 1.1.1.1 (1.1.1.1) 56(84) bytes of data.') is None
            for key, spent in ((1, 10), (2, None), (3, 14), (2, 900)):
                dashboard.call('acceptPing', key, spent)
            assert dashboard.js_window.property('pingTimes').toVariant() == [10, 900, 14]

            # A run is capped, and nothing pings until asked.
            tool = Path(test_dir) / 'ping'
            tool.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$0.log"\necho "64 bytes from x: icmp_seq=1 ttl=1 time=5 ms"\n')
            tool.chmod(0o755)
            path, os.environ['PATH'] = os.environ['PATH'], f'{test_dir}:{os.environ["PATH"]}'
            dashboard.call('setOption', 'pingTarget', 'cloudflare')
            assert dashboard.ping is None and window.property('pingCount') == 10
            dashboard.call('setOption', 'pingCount', 30)
            dashboard.call('startPing')
            assert window.property('pingRunning')
            wait_until(lambda: not window.property('pingRunning'))
            os.environ['PATH'] = path
            assert Path(test_dir, 'ping.log').read_text() == '-n -O -i 1 -W 2 -c 30 1.1.1.1\n'
            pings = dashboard.js_window.property('pings').toVariant()
            assert len(pings) == 30 and [ping['ms'] for ping in pings[:2]] == [5, None]

            # Two processes of one app are added together; connections opened since the last sample count from zero.
            first = {'networkApps': [{'pid': 1, 'name': 'web', 'sockets': {'a': 100}}, {'pid': 2, 'name': 'web', 'sockets': {'b': 0}}]}
            second = {'networkApps': [{'pid': 1, 'name': 'web', 'sockets': {'a': 300, 'c': 50}}, {'pid': 2, 'name': 'web', 'sockets': {'b': 50}}]}
            dashboard.call('noteApps', second, first, 2)
            assert dashboard.js_window.property('networkApps').toVariant() == [{'name': 'web', 'rate': 150, 'connections': 3}]

            # Heat slowdowns show at once and stay readable for ten seconds.
            for moment, active, spent, expected in ((100, [], 0, []), (102, ['GPU'], 0, ['GPU']), (104, [], 1000, ['CPU']),
                                                    (110, [], 1000, ['CPU']), (120, [], 1000, [])):
                now = {'time': moment, 'slowdown': {'active': active, 'cpuMs': spent}}
                dashboard.call('noteSlowdown', now, before if moment > 100 else None)
                before = now
                assert dashboard.js_window.property('slowed').toVariant() == expected, moment

            # Out of sight, the open page is dropped; coming back rebuilds it with the same choice.
            dashboard.rest()
            QTest.qWait(700)
            assert window.findChild(QObject, 'pumpSensorPicker') is None
            dashboard.wake()
            assert window.findChild(QObject, 'pumpSensorPicker') is not None

            restored_engine, restored_window = create_window(app)
            restored = Dashboard(restored_engine, restored_window)
            try:
                assert restored_window.property('page') == restored_window.property('aioPage')
                assert restored_window.property('pumpSensorId') == 'b'
                assert restored_window.property('motion') == 'off'
                assert restored_window.property('pingCount') == 30 and restored.ping is None  # remembered, not restarted
                assert [restored_window.property(key) for key in ('sortKey', 'descending', 'heatmapMetric', 'batteryHours')] \
                    == ['disk', False, 'rss', 6]
            finally:
                restored.close()
                restored_window.close()

            print('Shrew rendered and verified saved options, live memory, pause/resume, and disk scan data.')
        finally:
            dashboard.close()
            window.close()


if __name__ == '__main__':
    main()
