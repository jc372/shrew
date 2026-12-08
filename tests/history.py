"""Check stall detection, records and the saved history with made-up samples."""
import os
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src/code'))
import history


def sample(time, disk, cpu=(1000, 500)):
    return {'time': time, 'cpu': {'cpu': list(cpu)}, 'net': {}, 'disks': {'sda': disk}, 'physicalDisks': ['sda'],
            'temperatures': [{'name': 'CPU', 'value': 50 + time}]}


# Bytes read and written, busy ms, reads, read ms, writes, write ms, requests waiting.
with tempfile.TemporaryDirectory() as folder:
    os.environ['SHREW_STATE_DIR'] = folder
    os.environ['XDG_CONFIG_HOME'] = folder
    history.observe(sample(0, [0, 0, 0, 10, 10, 0, 0, 0]))
    normal = history.observe(sample(2, [0, 0, 0, 110, 60, 0, 0, 1], (1200, 600)))
    assert normal['cpu'] == 50 and not normal['events']
    stuck = history.observe(sample(5, [0, 0, 0, 110, 60, 0, 0, 1], (1400, 800)))
    assert len(stuck['events']) == 1 and stuck['events'][0]['wait'] == 3
    assert stuck['today']['temperature']['value'] == 55 and stuck['best']['cpu']['value'] == 50
    slow = history.observe(sample(8, [0, 0, 0, 111, 6060, 0, 0, 0], (1600, 1000)))
    assert len(slow['events']) == 1 and slow['events'][0]['wait'] == 6  # same stall, longer wait
    assert history.load(Path(folder) / 'history.json')['events'][0]['wait'] == 6
    Path(folder, 'live.json').write_text('broken')
    assert history.observe(sample(10, [0, 0, 0, 111, 6060, 0, 0, 0]))['events']  # reloaded from disk
print('Stalls, records and saved history verified.')
