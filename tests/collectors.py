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
with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    policy = root / 'devices/system/cpu/cpufreq/policy4'
    (policy / 'stats').mkdir(parents=True)
    (policy / 'related_cpus').write_text('4 5\n')
    (policy / 'scaling_cur_freq').write_text('1200000\n')
    (policy / 'stats/time_in_state').write_text('600000 300\n1200000 50\n')
    for cpu, times in ((4, (100, 900)), (5, (50, 0))):
        for index, value in enumerate(times):
            state = root / f'devices/system/cpu/cpu{cpu}/cpuidle/state{index}'
            state.mkdir(parents=True)
            (state / 'time').write_text(f'{value}\n')
    for name, table in (('ddr', '*  547000000:  0  0  4000\n  2736000000:  0  0  250\n'),
                        ('ddr-qos', '*  1:  0  0  10\n  100:  0  0  5\n'),
                        ('3d00000.gpu', '*  310000000:  0  0  10\n')):
        devfreq = root / 'class/devfreq' / name
        devfreq.mkdir(parents=True)
        (devfreq / 'trans_stat').write_text('     From  :   To\n' + table + 'Total transition : 3\n')
        (devfreq / 'cur_freq').write_text('547000000\n')
    light = root / 'class/backlight/panel'
    light.mkdir(parents=True)
    (light / 'actual_brightness').write_text('512\n')
    (light / 'max_brightness').write_text('2048\n')
    sample.SYS = root
    parts = sample.power_parts()
    assert parts['clusters'] == [{'name': 'policy4', 'cpus': [4, 5], 'residency': [[600.0, 3000], [1200.0, 500]],
                                  'clock': 1200.0, 'idle': 1050}], parts['clusters']
    # Vote counts and the GPU's own clock are left out; the GPU page has the GPU.
    assert parts['buses'] == [{'name': 'ddr', 'label': 'Memory', 'residency': [[547.0, 4000], [2736.0, 250]], 'clock': 547.0}]
    assert parts['backlight'] == 25
    sample.SYS = Path(folder) / 'missing'
    assert sample.power_parts() == {'clusters': [], 'buses': [], 'backlight': None}
print('Per-app network, Wi-Fi, heat slowdowns and power parts verified.')
