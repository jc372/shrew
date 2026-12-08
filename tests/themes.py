"""Check every theme: readable text, visible series, installed fonts, and a page render without QML warnings."""
from pathlib import Path
import os
import sys
import tempfile

from PySide6.QtCore import qInstallMessageHandler
from PySide6.QtGui import QColor, QFontDatabase, QGuiApplication
from PySide6.QtTest import QTest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))
from shrew import Dashboard, create_window


def luminance(color):
    def linear(value):
        return value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
    return 0.2126 * linear(color.redF()) + 0.7152 * linear(color.greenF()) + 0.0722 * linear(color.blueF())


def contrast(first, second):
    high, low = sorted((luminance(first), luminance(second)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def main():
    problems = []
    qInstallMessageHandler(lambda _kind, _context, text: problems.append(text) if '.qml:' in text else None)
    with tempfile.TemporaryDirectory() as test_dir:
        os.environ['XDG_CONFIG_HOME'] = test_dir
        os.environ['SHREW_STATE_DIR'] = test_dir + '/state'
        app = QGuiApplication([])
        engine, window = create_window(app)
        dashboard = Dashboard(engine, window)
        try:
            QTest.qWait(2500)
            seen = []
            while (theme := window.property('look').toVariant())['key'] not in seen:
                key = theme['key']
                seen.append(key)
                if theme['font'] and theme['font'] not in QFontDatabase.families():
                    problems.append(f'{key}: font {theme["font"]} is missing')
                surface, ink = window.property('surface'), window.property('ink')
                heat = window.property('heatColors')
                heat = heat.toVariant() if hasattr(heat, 'toVariant') else heat
                checks = [('ink', ink, surface, 4.5), ('ink on window', ink, window.property('color'), 4.5),
                          ('muted', window.property('muted'), surface, 4.5),
                          ('menu selection', surface, window.property('accent'), 4.5)]
                checks += [(f'heat tile {index}', ink, color, 4.5) for index, color in enumerate(heat)]
                checks += [(name, window.property(name), surface, 3) for name in ('accent', 'mint', 'blue', 'amber', 'violet')]
                checks += [(name, window.property(name), surface, 4.5) for name in ('heatGreen', 'heatYellow', 'heatRed')]
                # At its reddest, the rage wash shows through a 66% scrim behind headings.
                window_color, red = window.property('color'), window.property('rageColor')
                wash = QColor.fromRgbF(*(a * 0.66 + (b * 0.74 + a * 0.26) * 0.34 for a, b in zip(
                    window_color.getRgbF()[:3], red.getRgbF()[:3])))
                checks.append(('ink on rage', ink, wash, 4.5))
                checks.append(('muted on rage', window.property('muted'), wash, 4.5))
                for name, front, back, minimum in checks:
                    if contrast(front, back) < minimum:
                        problems.append(f'{key}: {name} contrast {contrast(front, back):.2f} is below {minimum}')
                for page in range(window.property('customizePage') + 1):
                    window.setProperty('page', page)
                    QTest.qWait(30)
                dashboard.call('cycleTheme')
            assert len(seen) == 7, seen
            assert dashboard.settings.value('theme') == '"burrow"'
            assert not problems, '\n'.join(problems)
            print(f'Verified {len(seen)} themes on every page: {", ".join(seen)}.')
        finally:
            dashboard.close()
            window.close()


if __name__ == '__main__':
    main()
