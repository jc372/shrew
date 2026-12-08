"""Check per-app network, Wi-Fi, heat slowdowns, game logs and the game launcher with made-up input."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src/code'))
import games
import sample

assert sample.app_sockets('''\
ESTAB 0 0 10.0.0.2:50000 192.0.2.1:443 users:(("app",pid=42,fd=3)) bbr bytes_sent:100 bytes_acked:101 bytes_received:900 segs_out:4
ESTAB 0 0 10.0.0.2:50001 192.0.2.1:443 users:(("app",pid=42,fd=4)) bbr bytes_received:5
ESTAB 0 0 127.0.0.1:50002 127.0.0.1:5432 users:(("app",pid=42,fd=5)) bbr bytes_sent:7
ESTAB 0 0 10.0.0.2:50003 192.0.2.1:443 bbr bytes_sent:7
''') == {42: {'10.0.0.2:50000>192.0.2.1:443': 1000, '10.0.0.2:50001>192.0.2.1:443': 5}}

link = sample.wifi_link('freq: 5580.0\n\tsignal: -46 dBm\n\trx bitrate: 720.6 MBit/s 80MHz\n\ttx bitrate: 1080.6 MBit/s 80MHz HE-MCS 10')
assert link == {'signal': -46, 'band': '5', 'width': 80, 'receive': 720.6, 'send': 1080.6}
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

    # 99 smooth frames and one 100 ms hitch, in MangoHud's format.
    os.environ['XDG_CACHE_HOME'] = folder
    assert games.latest()['game'] is None
    logs = games.folder()
    logs.mkdir(parents=True)
    rows = [f'{10 if index == 50 else 100},1,0,0,0,0,0,0,0,0,0,0,0,0,0,{index * 10_000_000}' for index in range(100)]
    (logs / 'Duck.exe_2026-12-08_10-00-00.csv').write_text(
        'os,cpu,gpu,ram,kernel,driver,cpuscheduler\nx,x,x,x,x,x,x\n'
        'fps,frametime,cpu_load,cpu_power,gpu_load,cpu_temp,gpu_temp,gpu_core_clock,gpu_mem_clock,gpu_vram_used,'
        'gpu_power,ram_used,swap_used,process_rss,cpu_mhz,elapsed\n' + '\n'.join(rows) + '\n100,1')
    (logs / 'Duck.exe_2026-12-08_10-00-00_summary.csv').write_text('0.1% Min FPS\n1\n')
    game = games.latest()['game']
    assert game['name'] == 'Duck' and game['active'] and round(game['worst']) == 100 and round(game['low']) == 10
    assert round(game['average'], 1) == round(100_000 / (99 * 10 + 100), 1)

    # The launcher wraps the game with MangoHud when it's there, and starts it regardless.
    tools = root / 'tools'
    tools.mkdir()
    environment = {**os.environ, 'MANGOHUD_CONFIG': 'no_display', 'PATH': f'{tools}:/usr/bin:/bin'}
    command = ['sh', sys.argv[1], '--game', 'sh', '-c', 'echo "$1|$WRAPPED|$MANGOHUD_CONFIG"', 'sh', 'two words']
    (tools / 'mangohud').write_text('#!/bin/sh\nWRAPPED=yes exec "$@"\n')
    (tools / 'mangohud').chmod(0o755)
    output = subprocess.check_output(command, env=environment, text=True).strip()
    assert output == f'two words|yes|read_cfg,no_display,autostart_log=1,log_interval=0,output_folder={logs}', output
    environment['XDG_CACHE_HOME'] = '/dev/null'  # the log folder can't be made
    assert subprocess.check_output(command, env=environment, text=True).strip() == 'two words||no_display'
print('Per-app network, Wi-Fi, heat slowdowns, game logs and the game launcher verified.')
