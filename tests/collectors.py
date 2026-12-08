"""Check per-app network, Wi-Fi and heat slowdowns with made-up input."""
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src/code'))
import sample

assert sample.app_sockets('''\
ESTAB 0 0 10.0.0.2:50000 192.0.2.1:443 users:(("app",pid=42,fd=3)) bbr bytes_sent:100 bytes_acked:101 bytes_received:900 segs_out:4
ESTAB 0 0 10.0.0.2:50001 192.0.2.1:443 users:(("app",pid=42,fd=4)) bbr bytes_received:5
ESTAB 0 0 127.0.0.1:50002 127.0.0.1:5432 users:(("app",pid=42,fd=5)) bbr bytes_sent:7
ESTAB 0 0 10.0.0.2:50003 192.0.2.1:443 bbr bytes_sent:7
''') == {42: {'10.0.0.2:50000>192.0.2.1:443': 1000, '10.0.0.2:50001>192.0.2.1:443': 5}}

link = sample.wifi_link('\tSSID: Caf\\xc3\\xa9 signal: -1\n\tfreq: 5580.0\n\tsignal: -46 dBm\n\trx bitrate: 720.6 MBit/s 80MHz\n\ttx bitrate: 1080.6 MBit/s 80MHz HE-MCS 10')
assert link == {'ssid': 'Café signal: -1', 'signal': -46, 'band': '5', 'channel': 116, 'width': 80, 'receive': 720.6, 'send': 1080.6}
assert sample.wifi_link('Not connected.') is None

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    for index, (kind, state) in enumerate((('cpufreq-cpu0', 3), ('devfreq-3d00000.gpu', 0), ('Fan', 5), ('intel_powerclamp', -1))):
        device = root / f'class/thermal/cooling_device{index}'
        device.mkdir(parents=True)
        (device / 'type').write_text(kind)
        (device / 'cur_state').write_text(str(state))
    sample.SYS = root
    assert sample.slowdowns([]) == {'active': ['CPU'], 'available': True, 'cpuMs': None}
    assert sample.slowdowns([{'heatSlowdown': True, 'heatSlowdownHard': False}])['active'] == ['CPU', 'GPU']
print('Per-app network, Wi-Fi and heat slowdowns verified.')
