"""Launch the actual dashboard and wait for host data and a disk-map result."""
from pathlib import Path
import os
import sys
import tempfile
import time

from PySide6.QtCore import QSettings
from PySide6.QtGui import QGuiApplication
from PySide6.QtTest import QTest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
from shrew import Dashboard, create_window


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
        app = QGuiApplication([])
        settings = QSettings('jc372', 'Shrew Standalone')
        settings.setValue('startPage', '"processes"')
        settings.setValue('processView', '"list"')
        settings.setValue('refreshMs', '5000')
        settings.sync()
        engine, window = create_window(app)
        dashboard = Dashboard(engine, window)
        try:
            wait_until(lambda: window.property('memoryPercent') > 0 and 'system' not in dashboard.jobs)
            assert window.isVisible()
            assert not window.property('sampleFailed')
            assert window.property('page') == window.property('processesPage')
            assert not window.property('processHeatmap')
            assert dashboard.live_timer.interval() == 5000

            dashboard.call('setOption', 'refreshMs', 1000)
            assert dashboard.live_timer.interval() == 1000
            assert settings.value('refreshMs') == '1000'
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
            print('Shrew rendered and verified saved options, live memory, pause/resume, and disk scan data.')
        finally:
            dashboard.close()
            window.close()


if __name__ == '__main__':
    main()
