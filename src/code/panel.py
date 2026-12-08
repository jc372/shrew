"""One reading for the tray widget. Runs briefly and exits, so nothing stays in memory."""

import json

import history
import sample

if __name__ == "__main__":
    data = sample.sample(False, True, True)
    tracked = history.observe(data)
    hidden = history.hidden_sensors()
    memory = data["mem"]
    total = memory.get("MemTotal", 0)
    print(json.dumps({
        "cpu": tracked.get("cpu"),
        "memory": 100 * (1 - memory["MemAvailable"] / total) if total and "MemAvailable" in memory else None,
        "gpus": data["gpus"], "onBattery": bool(data["batteryNow"].get("onBattery")),
        "alerts": [row for row in data["temperatureAlerts"] if row["name"] not in hidden],
        "temperatures": [row for row in data["temperatures"] if row["name"] not in hidden],
    }, separators=(",", ":")))
